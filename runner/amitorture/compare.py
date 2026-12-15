"""compare: the bench disk on two Amiberry binaries, A/B (docs/BENCH.md).

Runs the same entries (normally matrix bench) on binary A and binary B,
`repeat` times, one launch at a time, alternating which binary goes first
(A B, B A, A B, ...) so a slow drift of the host (thermal, another process)
does not favour either. Optionally pins the runner and every emulator to a
CPU set. Each launch is a normal `run` (its own results dir, REPORT.md and
summary.json); every launch after the first gets --bench-baseline of the
first one, so all of them do the same work (the same counts). compare then
reads summary.json["bench"] and, per entry and block, compares B with A on
the block's value, lower is better: host ns per unit (micro, kernel tiers)
or host CPU seconds per emulated second (frame, thread tiers).

Verdict per block, with `threshold` percent:
  slower / faster  the medians differ by more than the threshold and the
                   two sets of repeats do not overlap (B's best is worse
                   than A's worst, or B's worst better than A's best);
  borderline       the medians differ by more than the threshold but the
                   repeats overlap: rerun with more repeats;
  same             within the threshold;
  incomparable     a median is not a positive value.
With fewer than 3 repeats a single outlier decides: compare warns.
Writes COMPARE.md and compare.json (binaries with sha256, disk sha256, host
and CPU frequency policy, load, affinity, every command). Exit status 1 if
any block is slower or incomplete, or a launch failed (non-zero exit or a
verdict other than PASS): a broken launch must not read as "no regression".
"""
from __future__ import annotations

import hashlib
import json
import os
import statistics
import subprocess
import sys
import time

from . import bench
from . import cases as casemod
from . import envinfo

RUN_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def parse_cpus(spec):
    """'2-5,8' -> {2, 3, 4, 5, 8}"""
    out = set()
    for part in str(spec).split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            lo, hi = part.split("-", 1)
            out.update(range(int(lo), int(hi) + 1))
        else:
            out.add(int(part))
    if not out:
        raise ValueError(f"empty CPU set {spec!r}")
    return out


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def metric(block):
    """(value, higher_is_better, unit) of a timed bench block, or None."""
    if block.get("st") not in ("ok", "unconfirmed") or block.get("value") is None \
            or block.get("blk") in bench.SAMPLED:
        return None
    if block.get("metric") == "cpu_per_emu_s":
        return block["value"], False, "host CPU/emu s"
    return block["value"], False, f"{'host' if block.get('basis') == 'host' else 'guest'} ns/{block.get('unit')}"


def collect(summary):
    """{(entry, disk, blk, id, kset): (value, higher_is_better, unit)} from summary.json."""
    out = {}
    for e in summary.get("bench") or []:
        for b in e.get("blocks") or []:
            m = metric(b)
            if m is not None:
                out[(e["entry"], e.get("disk"), *bench.block_key(b))] = m
    return out


def verdict(a, b, higher, threshold):
    """a, b: the repeats of A and B. Returns (verdict, change_pct), where
    change_pct = (median(b) / median(a) - 1) * 100 (for lower-is-better
    metrics, change_pct > 0 means B is slower, matching bench.py)."""
    ma, mb = statistics.median(a), statistics.median(b)
    if ma <= 0 or mb <= 0:
        return "incomparable", None
    change = (mb / ma - 1) * 100
    if abs(change) <= threshold:
        return "same", change
    if higher:
        worse, better = change < 0 and max(b) < min(a), change > 0 and min(b) > max(a)
    else:
        worse, better = change > 0 and min(b) > max(a), change < 0 and max(b) < min(a)
    if worse:
        return "slower", change
    if better:
        return "faster", change
    return "borderline", change


def analyse(runs, labels, threshold):
    """runs: [{"label", "values": {key: (v, higher, unit)}}]. Returns rows."""
    series = {}
    for r in runs:
        for key, (v, higher, unit) in r["values"].items():
            if len(key) == 3:
                entry, disk, blk = key
                key = (entry, disk, blk, None, None)
            s = series.setdefault(key, {"higher": higher, "unit": unit, labels[0]: [], labels[1]: []})
            s[r["label"]].append(v)
    rows = []
    for (entry, disk, blk, bid, kset), s in sorted(
            series.items(), key=lambda kv: (kv[0][0], str(kv[0][1]), kv[0][2], str(kv[0][3]), str(kv[0][4]))):
        a, b = s[labels[0]], s[labels[1]]
        row = {"entry": entry, "disk": disk, "blk": blk, "unit": s["unit"], "higher_is_better": s["higher"],
               "a": a, "b": b}
        if bid is not None:
            row["id"] = bid
        if kset is not None:
            row["kset"] = kset
        if not a or not b:
            row.update(verdict="incomplete", change_pct=None)
        else:
            v, change = verdict(a, b, s["higher"], threshold)
            row.update(verdict=v, change_pct=None if change is None else round(change, 2),
                       median_a=statistics.median(a), median_b=statistics.median(b))
        rows.append(row)
    return rows


def _fmt(v):
    return "-" if v is None else f"{v:.4g}"


def markdown(manifest, rows):
    la, lb = manifest["labels"]
    counts = {}
    for r in rows:
        counts[r["verdict"]] = counts.get(r["verdict"], 0) + 1
    L = [f"# amitorture compare: {la} vs {lb}", "",
         f"- A `{la}`: `{manifest['binaries'][la]['path']}` (sha256 {manifest['binaries'][la]['sha256'][:16]})",
         f"- B `{lb}`: `{manifest['binaries'][lb]['path']}` (sha256 {manifest['binaries'][lb]['sha256'][:16]})",
         f"- repeats: {manifest['repeat']}, alternating order; threshold {manifest['threshold']}%; "
         f"CPU affinity {manifest['affinity']}",
         f"- host: {casemod.host_desc(manifest['host'])}",
         f"- verdicts: " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())), "",
         "Lower is better (host ns per unit, or host CPU per emulated second). Change > 0: slower (B / A - 1). "
         "**slower**/**faster**: beyond the threshold and the repeats do not "
         "overlap; borderline: beyond the threshold but they overlap (rerun with more repeats).", "",
         f"| entry | block | measure | {la} | {lb} | change | verdict |", "|---|---|---|---|---|---|---|"]
    for r in rows:
        v = r["verdict"]
        v = f"**{v}**" if v in ("slower", "faster") else v
        ch = "-" if r.get("change_pct") is None else f"{r['change_pct']:+.1f}%"
        name = r["entry"] + (f" [{r['disk']}]" if r.get("disk") else "")
        blk = r["blk"] + (f" ({r['kset']})" if r.get("kset") else "")
        L.append(f"| {name} | {blk} | {r['unit']} | {' / '.join(_fmt(x) for x in r['a'])} | "
                 f"{' / '.join(_fmt(x) for x in r['b'])} | {ch} | {v} |")
    L.extend(["", "## Launches", ""])
    for run in manifest["runs"]:
        bad = " **FAILED** (exit %s)" % run.get("returncode") if failed_launches([run]) else ""
        L.append(f"- repeat {run['repeat']} `{run['label']}`{bad}: {run['verdict']}, {run['seconds']:.0f} s, "
                 f"load {run['loadavg_start'][0]:.2f} -> {run['loadavg_end'][0]:.2f}: {run['result']}")
    return "\n".join(L) + "\n"


def run(a):
    """The `compare` command."""
    from .emulator import RunnerError
    if len(a.amiberry or []) != 2:
        raise RunnerError("compare needs exactly two --amiberry binaries (A, then B)")
    paths = [os.path.abspath(os.path.expanduser(p)) for p in a.amiberry]
    for p in paths:
        if not os.access(p, os.X_OK):
            raise RunnerError(f"not an executable: {p}")
    labels = list(a.label or []) or ["A", "B"]
    if len(labels) != 2 or labels[0] == labels[1]:
        raise RunnerError("--label: give two different names, one per binary")
    if a.repeat < 1:
        raise RunnerError("--repeat must be at least 1")
    if a.repeat < 3:
        print(f"[compare] warning: --repeat {a.repeat}: with fewer than 3 repeats one outlier launch decides "
              f"the verdicts (use --repeat 3 or more)", file=sys.stderr, flush=True)
    if a.pin:
        try:
            os.sched_setaffinity(0, parse_cpus(a.pin))
        except (ValueError, OSError) as e:
            raise RunnerError(f"--pin {a.pin}: {e}")
    from . import adf as adfmod
    adf = a.adf or (adfmod.BENCH_ADF if a.matrix == "bench" else None)
    adf = adf and os.path.abspath(os.path.normpath(adf))
    if adf and not os.path.isfile(adf):
        raise RunnerError(f"no test disk at {adf}: build it (make -C disk bench) or pass --adf")
    workdir = os.path.abspath(a.workdir)
    out = os.path.join(workdir, "compare", time.strftime("%Y%m%d-%H%M%SZ", time.gmtime()))
    os.makedirs(out, exist_ok=True)
    disk_sha = sha256(adf) if adf else None
    manifest = {"labels": labels, "repeat": a.repeat, "threshold": a.threshold, "matrix": a.matrix,
                "config": a.config or [], "set": a.set or [], "adf": adf, "adf_sha256": disk_sha,
                "affinity": sorted(os.sched_getaffinity(0)), "host": envinfo.host_brief(),
                "binaries": {lab: {"path": p, "sha256": sha256(p)} for lab, p in zip(labels, paths)},
                "runs": []}
    by_label = dict(zip(labels, paths))
    runs = []
    first = None        # the first launch's results: its counts for the others

    def save(rows=None):
        doc = dict(manifest, rows=rows)
        with open(os.path.join(out, "compare.json"), "w", encoding="utf-8") as fh:
            json.dump(doc, fh, indent=1)

    for rep in range(1, a.repeat + 1):
        order = labels if rep % 2 else labels[::-1]
        for lab in order:
            if (adf and sha256(adf) != disk_sha) or sha256(by_label[lab]) != manifest["binaries"][lab]["sha256"]:
                raise RunnerError("the test disk or a binary changed during the comparison")
            cmd = [sys.executable, "-m", "amitorture", "run", "--amiberry", by_label[lab],
                   "--matrix", a.matrix, "--workdir", workdir, "--jobs", "1",
                   "--no-narrow", "--no-repro", "--launches", "1", "-q"]
            if first and a.matrix == "bench":
                cmd += ["--bench-baseline", first]
            if adf:
                cmd += ["--adf", adf]
            if a.kickstarts:
                cmd += ["--kickstarts", a.kickstarts]
            if a.pin:
                cmd += ["--pin", a.pin]
            for c in a.config or []:
                cmd += ["--config", c]
            for s in a.set or []:
                cmd += ["--set", s]
            res = os.path.join(out, "runs", f"{rep}-{lab}")
            cmd += ["--out", res]
            log = os.path.join(out, f"{rep}-{lab}.log")
            load0, t0 = os.getloadavg(), time.monotonic()
            if not a.quiet:
                print(f"[compare] repeat {rep}/{a.repeat}: {lab}", flush=True)
            with open(log, "w", encoding="utf-8") as fh:
                rc = subprocess.run(cmd, cwd=RUN_DIR, stdout=fh, stderr=subprocess.STDOUT).returncode
            try:
                with open(os.path.join(res, "summary.json"), encoding="utf-8") as fh:
                    summary = json.load(fh)
            except (OSError, ValueError) as e:
                raise RunnerError(f"no summary.json in {res} ({e}): see {log}")
            values = collect(summary)
            if first is None and summary.get("bench"):
                first = res
            runs.append({"label": lab, "values": values})
            manifest["runs"].append({"repeat": rep, "label": lab, "command": cmd, "returncode": rc, "log": log,
                                     "result": res, "verdict": summary.get("verdict"),
                                     "seconds": round(time.monotonic() - t0, 1), "loadavg_start": load0,
                                     "loadavg_end": os.getloadavg(), "blocks": len(values)})
            save()
    rows = analyse(runs, labels, a.threshold)
    save(rows)
    with open(os.path.join(out, "COMPARE.md"), "w", encoding="utf-8") as fh:
        fh.write(markdown(manifest, rows))
    rc, word = exit_status(rows, manifest["runs"])
    print(f"{word}: {sum(r['verdict'] == 'slower' for r in rows)} slower, "
          f"{sum(r['verdict'] == 'faster' for r in rows)} faster, "
          f"{sum(r['verdict'] == 'borderline' for r in rows)} borderline, "
          f"{sum(r['verdict'] == 'incomplete' for r in rows)} incomplete of {len(rows)} blocks: "
          f"{os.path.join(out, 'COMPARE.md')}")
    return rc


def failed_launches(launches):
    """The launches (manifest "runs") whose run verdict is not PASS, or that
    exited with an error. Exit 1 with a PASS verdict is the launch's own
    bench diff against the first launch (a measurement, judged here)."""
    return [r for r in launches or []
            if r.get("returncode") not in (0, 1) or not str(r.get("verdict") or "").startswith("PASS")]


def exit_status(rows, launches=None):
    """(exit status, word): 1 when a block is slower, when a launch failed,
    or when the comparison measured nothing or not every block on both
    sides (a broken run must not read as "no regression")."""
    if any(r["verdict"] == "slower" for r in rows):
        return 1, "SLOWER"
    if failed_launches(launches):
        return 1, "LAUNCH FAILED"
    if not rows:
        return 1, "NOTHING MEASURED"
    if any(r["verdict"] == "incomplete" for r in rows):
        return 1, "INCOMPLETE"
    if all(r["verdict"] == "incomparable" for r in rows):
        return 1, "NOTHING COMPARED"
    return 0, "OK"
