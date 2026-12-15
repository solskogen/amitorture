"""Regression tests for host runner, analysis, amislot, and tooling review fixes."""
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOLS_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "tools")
if TOOLS_DIR not in sys.path:
    sys.path.insert(0, TOOLS_DIR)

import amislot  # noqa: E402
from amitorture import (  # noqa: E402
    amiberry_cfg,
    audio,
    baseline,
    bench,
    cdimage,
    compare,
    decode,
    emulator,
    hostreq,
    isolation,
    mailbox,
    matrix,
    media,
    narrow,
    problems,
    records,
    report,
    romid,
    runner,
    xfail,
)


def _fp(cases_list, status="pass"):
    out = {}
    for c in cases_list:
        mod = c.get("mod", "cpu")
        key = f"{mod}.{c['case']}"
        out[key] = {"mod": mod, "case": c["case"], "st": c["st"],
                    "fp": json.dumps(c, sort_keys=True), "rec": c, "timing": {}}
    return {"status": status, "cases": out, "perf": {}, "modules": {}}


class BenchJobsAndPlans(unittest.TestCase):
    def test_c1_bench_jobs_auto_forces_single_job(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        opts = runner.Options(binary="/bin/true", kickstarts=d, workdir=d,
                              matrix="bench", jobs="auto", verbose=False)
        opts.jobs = 4
        opts.jobs_auto = True
        seen_jobs = []

        class FakeCtx:
            def __init__(self, o, outdir, run_id):
                seen_jobs.append(o.jobs)
                self.environment = {"run_id": run_id}
                self.results = outdir

            def run_entries(self, ents):
                return [{"id": e["id"], "status": "skip", "reason": "test", "options": e["options"]}
                        for e in ents]

            def close(self):
                return {"ok": True, "changes": []}

        with mock.patch.object(runner, "Context", FakeCtx), \
                mock.patch.object(runner, "resolve_pin", return_value=None):
            runner.run(opts)
        self.assertEqual(opts.jobs, 1)
        self.assertEqual(seen_jobs, [1])

    def test_h17_bench_frozen_plans_persist_on_round_3_and_rechecks(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        seen_plans = []

        class FakeCtx:
            def run_entries(self, ents):
                out = []
                for e in ents:
                    seen_plans.append((e["id"], e.get("bench_launch", 1), e.get("bench_plan")))
                    k = e.get("bench_launch", 1)
                    # round 1..3 slower than baseline so recheck round 4 also triggers
                    val = 120 if k < 4 else 100
                    out.append({"id": e["id"], "status": "pass", "duration_s": 1,
                                "bench": {"pacing": "warp", "blocks": [
                                    {"blk": "add_l", "id": 1, "tier": "micro", "unit": "insn", "per": 1,
                                     "metric": "ns_per_unit", "basis": "host", "st": "ok", "n": 4096,
                                     "value": val, "confirmed": True}]}})
                return out

        opts = types.SimpleNamespace(launches=3, verbose=False)
        base = [{"entry": "bench-a", "disk": None, "pacing": "warp", "blocks": [
            {"blk": "add_l", "id": 1, "tier": "micro", "unit": "insn", "per": 1,
             "metric": "ns_per_unit", "basis": "host", "st": "ok", "n": 4096,
             "value": 100, "confirmed": True, "launch_spread_pct": 0.5}]}]
        ents = [{"id": "bench-a"}]
        runner.run_bench_rounds(opts, FakeCtx(), ents, os.path.join(d, "plans"), base)
        self.assertIsNone(seen_plans[0][2])
        plan_path = seen_plans[1][2]
        self.assertIsNotNone(plan_path)
        self.assertTrue(os.path.isfile(plan_path))
        # rounds 2, 3, and recheck round 4 must ALL receive the frozen plan
        self.assertEqual([p[1] for p in seen_plans], [1, 2, 3, 4])
        self.assertEqual([p[2] for p in seen_plans[1:]], [plan_path, plan_path, plan_path])

    def test_deferred_outdir_not_created_on_validation_error(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        out = os.path.join(d, "should-not-exist")
        opts = runner.Options(binary="/bin/true", kickstarts=d, workdir=d,
                              matrix="smoke", launches=0, out=out, verbose=False)
        with self.assertRaises(emulator.RunnerError):
            runner.run(opts)
        self.assertFalse(os.path.exists(out))

    def test_modules_all_with_plan_on(self):
        opts = runner.Options(binary="/bin/true", kickstarts="/tmp", workdir="/tmp",
                              matrix="smoke", plan=True, params={"modules": "all"}, verbose=False)
        ents = runner.select_entries(opts)
        self.assertTrue(ents)
        self.assertIsNotNone(opts.plan_info)


class NarrowingUniqueIds(unittest.TestCase):
    def test_c2_multi_module_parallel_narrow_ids_unique(self):
        entry = dict(matrix.find("a4000-68040nommu-fast-jit"))
        items = [
            {"kind": "case_fail", "entry": entry["id"], "mod": "cpu_basic", "case": "addx",
             "case_key": "cpu_basic.addx"},
            {"kind": "case_fail", "entry": entry["id"], "mod": "fpu", "case": "fadd",
             "case_key": "fpu.fadd"},
        ]
        groups = narrow.groups_from(items, [{"id": entry["id"]}])
        self.assertEqual(len(groups), 2)
        launched = []

        def launch(e, binary=None):
            launched.append(e["id"])
            mod = "cpu_basic" if "cpu_basic" in e["id"] else "fpu"
            case = "addx" if mod == "cpu_basic" else "fadd"
            return _fp([{"mod": mod, "case": case, "st": "fail"}], status="fail")

        narrow.run(groups, launch, lambda x: entry, {"cpu_basic": 2, "fpu": 9}.get,
                   budget_s=1e9, reruns=2, log=lambda m: None, jobs=2)
        self.assertEqual(len(launched), len(set(launched)), f"duplicate narrowed IDs: {launched}")
        self.assertTrue(any("~cpu_basic~rerun=1" in x for x in launched))
        self.assertTrue(any("~fpu~rerun=1" in x for x in launched))
        self.assertTrue(any("~cpu_basic~jit=off" in x for x in launched))
        self.assertTrue(any("~fpu~jit=off" in x for x in launched))


class ProcessCleanup(unittest.TestCase):
    def test_h16_stop_after_natural_exit_cleans_up_live_and_log(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        log_path = os.path.join(d, "emu.log")
        emulator.INTERRUPT.clear()
        proc = emulator.Process(sys.executable, ["-c", "print('hello')"], os.environ.copy(), log_path)
        proc.proc.wait(timeout=5)
        self.assertIn(proc.proc, emulator._live)
        method = proc.stop()
        self.assertEqual(method, "already exited")
        self.assertNotIn(proc.proc, emulator._live)
        self.assertTrue(proc.log.closed)
        self.assertFalse(proc.reader.is_alive())

    def test_h16_init_closes_log_on_interrupt(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        log_path = os.path.join(d, "emu.log")
        emulator.INTERRUPT.set()
        try:
            with self.assertRaises(emulator.Interrupted):
                emulator.Process(sys.executable, ["-c", "pass"], os.environ.copy(), log_path)
        finally:
            emulator.INTERRUPT.clear()
        self.assertTrue(os.path.isfile(log_path))

    def test_h16_interrupt_skips_already_exited_proc(self):
        fake = mock.Mock()
        fake.poll.return_value = 0
        fake.pid = 99999999
        emulator._live.add(fake)
        try:
            with mock.patch("os.killpg") as killpg:
                emulator.interrupt()
            killpg.assert_not_called()
        finally:
            emulator._live.discard(fake)
            emulator.INTERRUPT.clear()


class ScsiMediaIsolation(unittest.TestCase):
    def test_h18_scsi_entries_have_board_roms_and_no_home_fallback(self):
        std = {e["id"]: e for e in matrix.expand("standard")}
        for eid, opt in (("a2000-scsi-a2091", "a2091_rom_file"), ("a4000-scsi-a4091", "a4091_rom_file")):
            e = std[eid]
            self.assertTrue(e.get("board_roms"))
            self.assertEqual(e["board_roms"][0]["option"], opt)
            # every ID must exist in romdb.json
            for rid in e["board_roms"][0]["ids"]:
                self.assertIsNotNone(romid.by_id(rid), f"romdb missing id {rid}")
        # media.find_board_rom must NEVER scan ~/Amiberry/ROMs when no rom_dirs/romset given
        self.assertIsNone(media.find_board_rom("a2091"))
        self.assertIsNone(media.find_board_rom("a4091"))
        # _run_disk skips cleanly when board ROM is missing from --kickstarts
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        opts = runner.Options(binary="/bin/true", kickstarts=d, workdir=d, verbose=False)
        fake_kick = {"id": 14, "name": "KS 3.1", "category": "kickstart"}
        kick_path = os.path.join(d, "ks.rom")
        with open(kick_path, "wb") as fh:
            fh.write(b"\x00" * 16)
        rs = romid.RomSet([{"status": "ok", "file": "ks.rom", "path": kick_path,
                            "crc32": "00000000", "sha1": "0" * 40, "rom": fake_kick}])
        ctx = {"romset": rs, "media": os.path.join(d, "m"), "tmp": d, "results": d,
               "lock": __import__("threading").Lock(), "seq": [0]}
        res = runner._run_disk(opts, ctx, std["a2000-scsi-a2091"])
        self.assertEqual(res["status"], "skip")
        self.assertIn("no board ROM", res["reason"])


class ReliabilityFixes(unittest.TestCase):
    def test_h19_transport_corrupt_recovered_is_low_severity(self):
        items = [{"id": "F001", "kind": "transport_corrupt_recovered", "entry": "e1", "severity": "low",
                  "why": "recovered"}]
        res = [{"id": "e1", "status": "pass"}]
        probs = problems.group(items, res)
        self.assertEqual(len(probs), 1)
        self.assertEqual(probs[0]["severity"], "low")
        self.assertEqual(report.verdict(res, True, probs), "PASS")

    def test_h19_baseline_diff_catches_100pct_crash_regression(self):
        v = [{"case": "a", "st": "pass"}]
        entry = {"id": "e1", "options": {"cpu_model": "68000"}}
        base = baseline.build({"e1": {"entry": entry, "statuses": ["pass", "pass", "crash"],
                                      "runs": [_fp(v), _fp(v), _fp([], "crash")], "meta": {}}}, {"name": "b"})
        diff = baseline.diff(base, {"e1": {"entry": entry, "statuses": ["crash"],
                                           "runs": [_fp([], "crash")], "meta": {}}})
        self.assertEqual(diff["regressions"], 1)
        self.assertEqual([f["kind"] for f in diff["findings"]], ["entry_status"])

    def test_h19_hostreq_multi_boot_attaches_to_each_boot(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)

        class FakeIPC:
            def request(self, line, timeout=15):
                return "OK"

        rq = hostreq.Requests(FakeIPC(), d)
        req0 = {"v": 1, "seq": 2, "t": "request", "id": 1, "what": "wait", "tag": "b0", "args": {}}
        req1 = {"v": 1, "seq": 2, "t": "request", "id": 1, "what": "wait", "tag": "b1", "args": {}}
        rq.offer(req0, "serial")
        rq.service(0x1000)
        rq.new_boot()
        rq.offer(req1, "serial")
        rq.service(0x1000)
        self.assertEqual([h["req_boot"] for h in rq.host], [0, 1])

        sp = records.StreamParser("serial")
        for b_req in (req0, req1):
            sp.feed(records.encode({"v": 1, "seq": 0, "t": "hello", "build": "b", "mode": 0, "seed": 1,
                                    "exec": "0", "cpu": "68000", "fpu": "none", "mmu": 0, "probe": {}}))
            sp.feed(records.encode({"v": 1, "seq": 1, "t": "mod", "mod": "m", "ev": "begin"}))
            sp.feed(records.encode(b_req))
            sp.feed(records.encode({"v": 1, "seq": 3, "t": "done", "pass": 0, "fail": 0, "skip": 0,
                                    "untestable": 0, "aborted": 0, "records": 4}))
        sp.close()
        merged = records.merge({"serial": sp.records})
        hostreq.attach(merged, rq.host)
        attached = [(m["boot"], m["rec"]["tag"]) for m in merged.records if m.get("host")]
        self.assertEqual(attached, [(0, "b0"), (1, "b1")])

    def test_h19_launch_once_closes_run_when_process_fails(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        opts = runner.Options(binary="/nonexistent/amiberry-binary", kickstarts=d, workdir=d, verbose=False)
        entry = {"id": "e1", "options": {}}
        run = runner.EntryRun(opts, entry, d, "raw/e1/")
        with self.assertRaises(OSError):
            runner._launch_once(opts, entry, run, [], {}, d, d, 23540, {"warp": {"effective": False, "boot": False}})
        self.assertTrue(run.mbox_log.closed)


class AmislotAndIsolationFixes(unittest.TestCase):
    def test_h20_wait_gone_tracks_arbitrary_binary_name(self):
        p = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(0.3)"])
        try:
            self.assertFalse(amislot.Slot.wait_gone(p.pid, timeout=0.05))
            p.wait(timeout=5)
            self.assertTrue(amislot.Slot.wait_gone(p.pid, timeout=2.0))
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()

    def test_h20_registered_scans_all_slot_files(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        with open(os.path.join(d, "emu-slot-5"), "w", encoding="utf-8") as fh:
            fh.write("holder 12345 test\nemu 67890\n")
        emus, holders = amislot._registered(d, 2)
        self.assertIn(67890, emus)
        self.assertIn(12345, holders)

    def test_h20_non_linux_proc_missing_safe(self):
        with mock.patch("os.listdir", side_effect=FileNotFoundError):
            self.assertEqual(amislot._amiberry_procs(), {})
            self.assertEqual(isolation.user_amiberries(), {})

    def test_watched_paths_includes_xdg_cache_state_runtime(self):
        paths = [p for p, _, _ in isolation.watched_paths({
            "HOME": "/h", "XDG_CACHE_HOME": "/ca", "XDG_STATE_HOME": "/st", "XDG_RUNTIME_DIR": "/rt"})]
        self.assertIn("/ca/amiberry", paths)
        self.assertIn("/st/amiberry", paths)
        self.assertIn("/rt/amiberry.sock", paths)


class MailboxFixes(unittest.TestCase):
    def test_m23_invalid_version_and_ring_size_rejected(self):
        class Reader:
            def __init__(self, vals):
                self.vals = vals

            def read_longs(self, addrs):
                return self.vals[:len(addrs)]

        # bad version
        bad_ver = list(mailbox.MAGIC_LONGS) + [2, 1, 1, 0, 4096, 0, 0]
        self.assertIsNone(mailbox.read_header(Reader(bad_ver), 0x1000))
        # zero ring size (would cause ZeroDivisionError)
        zero_ring = list(mailbox.MAGIC_LONGS) + [1, 1, 1, 0, 0, 0, 0]
        self.assertIsNone(mailbox.read_header(Reader(zero_ring), 0x1000))

    def test_m23_mid_read_reinit_discards_torn_bytes(self):
        line1 = records.encode({"v": 1, "seq": 0, "t": "log", "msg": "old boot"})
        h1 = mailbox.Header(0x1000, [1, 1, 1, len(line1), 256, 0, 0])
        h2 = mailbox.Header(0x1000, [1, 1, 1, 0, 256, 0, 0])  # re-init mid-read: total dropped
        headers = iter([h1, h2])

        class DummyReader:
            def read_longs(self, addrs):
                return [0] * len(addrs)

        f = mailbox.RingFollower(DummyReader(), 0x1000)
        with mock.patch.object(mailbox, "read_header", side_effect=lambda r, a: next(headers)):
            res = f.poll()
        self.assertEqual(res["data"], b"")
        self.assertTrue(res["reset"])
        self.assertEqual(f.pos, 0)


class CompareAndBenchFixes(unittest.TestCase):
    def test_m24_compare_multi_kset_and_all_incomparable(self):
        summ_a = {"bench": [{"entry": "e", "disk": None, "blocks": [
            {"blk": "dhrystone", "id": 7, "kset": "k000", "st": "ok", "value": 100.0,
             "metric": "ns_per_unit", "basis": "host", "unit": "run"},
            {"blk": "dhrystone", "id": 7, "kset": "k020", "st": "ok", "value": 50.0,
             "metric": "ns_per_unit", "basis": "host", "unit": "run"},
        ]}]}
        summ_b = {"bench": [{"entry": "e", "disk": None, "blocks": [
            {"blk": "dhrystone", "id": 7, "kset": "k000", "st": "ok", "value": 100.0,
             "metric": "ns_per_unit", "basis": "host", "unit": "run"},
            {"blk": "dhrystone", "id": 7, "kset": "k020", "st": "ok", "value": 75.0,
             "metric": "ns_per_unit", "basis": "host", "unit": "run"},
        ]}]}
        rows = compare.analyse([{"label": "A", "values": compare.collect(summ_a)},
                                {"label": "B", "values": compare.collect(summ_b)}], ["A", "B"], 1.0)
        self.assertEqual(len(rows), 2)
        by_kset = {r["kset"]: r for r in rows}
        self.assertEqual(by_kset["k000"]["verdict"], "same")
        self.assertEqual(by_kset["k020"]["verdict"], "slower")
        self.assertEqual(compare.exit_status([{"verdict": "incomparable"}]), (1, "NOTHING COMPARED"))

    def test_m24_tier_means_handles_minus_100pct_and_judge_single_spread(self):
        rows = [{"entry": "e", "disk": None, "tier": "micro", "verdict": "faster",
                 "change_pct": -100.0, "a": 1000.0, "b": 0.0001}]
        means = bench.tier_means(rows)
        self.assertEqual(len(means), 1)
        # without a/b values, -100.0% must not raise ValueError
        rows2 = [{"entry": "e", "disk": None, "tier": "micro", "verdict": "faster", "change_pct": -100.0}]
        self.assertEqual(bench.tier_means(rows2), [])
        # single-sided known spread acts as noise allowance while still noting unknown side
        v, why, note = bench.judge(5.0, (1.0, 3.0), spreads=(10.0, None), confirmed=True)
        self.assertEqual(v, "noisy")
        self.assertIn("launch spread unknown on B", note)


class MiscellaneousM25AndLowFixes(unittest.TestCase):
    def test_m25_imported_capture_ignores_xfail(self):
        reg = {"cpu.divu": {"ref": "BUG", "why": "known in amiberry", "configs": "*"}}
        self.assertIsNone(xfail.match(reg, "cpu.divu", "imported", {}))
        self.assertIsNotNone(xfail.match(reg, "cpu.divu", "a500-68000-ce", {}))
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        cap = os.path.join(d, "hw.txt")
        lines = [
            records.encode({"v": 1, "seq": 0, "t": "hello", "build": "b", "mode": 0, "seed": 1,
                            "exec": "40.68", "cpu": "68000", "fpu": "none", "mmu": 0,
                            "probe": {"cpu": "68000", "fpu": "none", "chipset": "OCS", "kick": "34.5"}}),
            records.encode({"v": 1, "seq": 1, "t": "mod", "mod": "timing", "ev": "begin"}),
            records.encode({"v": 1, "seq": 2, "t": "case", "mod": "timing", "case": "cia_eclock_ratio",
                            "st": "fail", "expect": 1, "got": 2, "why": "hw diff"}),
            records.encode({"v": 1, "seq": 3, "t": "mod", "mod": "timing", "ev": "end",
                            "pass": 0, "fail": 1, "skip": 0}),
            records.encode({"v": 1, "seq": 4, "t": "done", "pass": 0, "fail": 1, "skip": 0,
                            "untestable": 0, "aborted": 0, "records": 5}),
        ]
        with open(cap, "wb") as fh:
            fh.write(b"".join(lines))
        summ = report.import_files([cap], os.path.join(d, "out"), "hw")
        self.assertEqual(summ["xfail"], [])
        self.assertEqual(summ["fixed"], [])

    def test_m25_cdimage_bounds(self):
        # nested debox stream with huge mid must return (None, None), not OOM
        huge_mid = struct.pack(">I", 0xFFFFFFFF) + b"\x00" * 16
        hdr = b"\x00\x00\x00\x00" + struct.pack(">HII", 0x4001, 16, len(huge_mid)) + huge_mid
        self.assertEqual(cdimage.debox_unpack(hdr), (None, None))
        # out-of-bounds reloc raises CdError
        adf = bytearray(1536 + 512)
        adf[1024:1028] = b"AMTP"
        struct.pack_into(">10I", adf, 1028, 2, 16, 0, 1, 0, 1, 0, 16, 0, 0)
        struct.pack_into(">I", adf, 1536 + 16, 0x100)  # reloc offset outside 16-byte image
        with self.assertRaises(cdimage.CdError):
            cdimage.read_adf_payload(bytes(adf))

    def test_m25_audio_missing_file_and_non_int_rid(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        cap = audio.Capture(os.path.join(d, "missing.raw"), d, settle=0)
        cap.mark("start", "t", 1)
        res = cap.mark("stop", "t", 2)
        self.assertIn("empty segment", res["analysis"]["error"])

        class FakeIPC:
            def request(self, line, timeout=15):
                return "OK"

        rq = hostreq.Requests(FakeIPC(), d)
        rq.offer({"v": 1, "seq": 1, "t": "request", "id": "not-an-int", "what": "unknown_op", "tag": "x"}, "serial")
        made = rq.service(0x1000)
        self.assertEqual(len(made), 1)
        self.assertFalse(made[0]["result"]["refused"])

    def test_m25_amiberry_cfg_duplicate_hardfile2(self):
        txt = "cpu_model=68020\nhardfile2=rw,AMT0:/a.hdf,0,0,0,512,-128,,ide0\nhardfile2=rw,CC0:/b.img,0,0,0,512,0,,pcmcia\n"
        parsed = amiberry_cfg.parse(txt)
        self.assertEqual(len(parsed["hardfile2"]), 2)
        self.assertEqual(amiberry_cfg.differences(parsed, amiberry_cfg.parse(txt)), [])
        dropped = amiberry_cfg.parse("cpu_model=68020\nhardfile2=rw,AMT0:/a.hdf,0,0,0,512,-128,,ide0\n")
        diffs = amiberry_cfg.differences(parsed, dropped)
        self.assertEqual([x["option"] for x in diffs], ["hardfile2"])

    def test_low_records_prefer_v_opener_and_decode_aborted_fail(self):
        rec = records.encode({"v": 1, "seq": 0, "t": "log", "msg": "ok"}).rstrip(b"\n")
        parsed = records.parse_line(b"boot {debug} " + rec, "serial", 0)
        self.assertIsNotNone(parsed)
        self.assertTrue(parsed.crc_ok)
        self.assertEqual(parsed.obj["msg"], "ok")

        data = b"".join([
            records.encode({"v": 1, "seq": 0, "t": "hello", "build": "b", "mode": 0, "seed": 1,
                            "exec": "0", "cpu": "68000", "fpu": "none", "mmu": 0, "probe": {}}),
            records.encode({"v": 1, "seq": 1, "t": "done", "pass": 0, "fail": 2, "skip": 0,
                            "untestable": 0, "aborted": 1, "records": 2}),
        ])
        _, probs = decode.decode(data)
        self.assertTrue(any("done.aborted=1" in p for p in probs))
        self.assertTrue(any("done says 2 failed" in p for p in probs))

    def test_low_xfail_only_verdict_clarified(self):
        v = report.verdict([{"id": "e1", "status": "fail"}], True, [])
        self.assertTrue(v.startswith("PROBLEMS"))
        self.assertIn("known/xfail", v)


if __name__ == "__main__":
    unittest.main()
