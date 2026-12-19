"""Host side of the request channel (CONTRACT.md §13).

The guest emits ``{"t":"request","id":N,"what":...,"tag":...,"args":{...}}``
(on serial and in the mailbox ring) and then polls the mailbox's
``host_ack`` field (offset 44) until it reads N. The runner, while watching
the run, picks request records up from either transport (whichever delivers
first; the other copy is a duplicate), acts on them, writes N to
mailbox+44 with IPC ``WRITE_MEM <addr> 4 <value>`` (Amiberry put_long:
big-endian, as the guest reads it), and keeps a ``host`` record

    {"t":"host","id":N,"what":"...","tag":"...","acked":true|false,"result":{...}}

that is merged into the entry's records right after the request.

Requests are only honoured once the mailbox address is known (the ack goes
there); until then they wait in ``pending`` and the watcher scans for the
mailbox at once. Unknown ``what`` values are never acknowledged (a host
record with ``acked: false`` says why), and neither is anything the host
could not do (unsupported IPC command, a failed screenshot, no audio
capture in this launch): the guest then reports the dependent case
``untestable``.

The old v1 ``capture`` records (best effort, no ack) are served too:
``screen`` takes a screenshot, ``audio_start``/``audio_stop`` set audio marks.

The IPC object only needs ``request(line) -> reply`` (emulator.IPC), so the
logic is unit-tested with a fake.
"""
from __future__ import annotations

import hashlib
import os
import re
import struct
import time

ACK_OFFSET = 44
KNOWN = ("screenshot", "audio_mark", "key", "mouse", "joy", "cd32pad", "wait", "pacing", "bench_longer",
         "bench_more")

NO_JOY = ("Amiberry IPC SEND_JOYSTICK unavailable (older binary without joystick/CD32 pad injection)")

JOY_MODE_DEFAULT = 0
JOY_MODE_MOUSE = 2
JOY_MODE_JOYSTICK = 3
JOY_MODE_GAMEPAD = 4
JOY_MODE_CD32 = 7

_DIR_BITS = {"l": 1, "r": 2, "u": 4, "d": 8}


def _parse_joy_dirs(dirs):
    """Parse guest direction spec (subset of 'udlr' or 0..15) into Amiberry
    SEND_JOYSTICK bitmask (1=left, 2=right, 4=up, 8=down)."""
    if dirs is None or dirs == "":
        return 0, None
    if isinstance(dirs, int) and not isinstance(dirs, bool):
        if not 0 <= dirs <= 15:
            return 0, f"joystick directions {dirs!r} out of range 0..15"
        mask = dirs
    elif isinstance(dirs, str):
        mask = 0
        for ch in dirs.lower():
            bit = _DIR_BITS.get(ch)
            if bit is None:
                return 0, f"unknown joystick direction {ch!r} in {dirs!r}"
            mask |= bit
    else:
        return 0, f"invalid joystick directions {dirs!r}"
    if (mask & 3) == 3 or (mask & 12) == 12:
        return 0, f"opposite joystick directions are not allowed ({dirs!r})"
    return mask, None


def _cd32_to_ipc_buttons(mask):
    """Map guest CD32 serial-read bit order (0=blue, 1=red, 2=yellow, 3=green,
    4=forward, 5=reverse, 6=play) to Amiberry SEND_JOYSTICK bit order
    (0=red, 1=blue, 2=green, 3=yellow, 4=reverse, 5=forward, 6=play)."""
    return (((mask & 0x01) << 1) | ((mask & 0x02) >> 1)
            | ((mask & 0x04) << 1) | ((mask & 0x08) >> 1)
            | ((mask & 0x10) << 1) | ((mask & 0x20) >> 1)
            | (mask & 0x40))


def _safe_tag(tag):
    t = re.sub(r"[^A-Za-z0-9_.-]+", "_", str(tag or ""))[:40].strip("._")
    return t or "x"


def png_size(path):
    """(width, height) from a PNG's IHDR, or None."""
    try:
        with open(path, "rb") as fh:
            head = fh.read(24)
    except OSError:
        return None
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        return None
    return struct.unpack(">II", head[16:24])


def _sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _int(v, default=0):
    try:
        return int(v)
    except (TypeError, ValueError):
        return default


class Requests:
    """Collects request records, acts on them, acks them, keeps host records.

    ipc         emulator.IPC (or a fake with .request(line))
    rawdir      where screenshots/audio segments go (raw/<entry>/<disk>/)
    rel         the same, relative to the results dir (for the paths in results)
    options     the entry's Amiberry options (joyport mapping for mouse)
    pacing      warp state (0/1) the disk's modules run at: a ``pacing``
                request sets it (ending a warped boot) before it is acked
    audio       audio.Capture or None (no capture in this launch)
    frame_hz    50 (PAL) / 60 (NTSC): screenshot {"frames": n} waits n frames
    bench       bench.Host or None: answers bench_longer / bench_more (refused without one)
    """

    def __init__(self, ipc, rawdir, rel="", options=None, audio=None, frame_hz=50, clock=time.monotonic,
                 sleep=time.sleep, t0=None, log=None, pacing=0, floppy_after=None, module_warp=None, bench=None):
        self.ipc, self.rawdir, self.rel = ipc, rawdir, rel
        self.bench = bench
        self.pacing = 1 if pacing else 0
        # pacing.py: the modules that run warped when the guest asks per module
        # (flag modpace); every other module gets the disk's pacing
        self.module_warp = frozenset(module_warp or ())
        self.module_pacing = {}    # module -> warp state it was acked with
        self.floppy_after = floppy_after   # floppy_speed to set at the pacing request (runner.turbo_load)
        self.pacing_done = False
        self.options = options or {}
        self.audio = audio
        self.frame_hz = frame_hz or 50
        self.clock, self.sleep = clock, sleep
        self.t0 = clock() if t0 is None else t0
        self.log = log
        self.seen = set()          # (t, seq, id) of requests taken in the current boot (either transport)
        self.boot = 0              # current boot epoch (incremented by new_boot())
        self.pending = []          # [(obj, source, t_seen, req_boot)]
        self.host = []             # host records, in the order they were made
        self.stats = {"requests": 0, "acked": 0, "not_acked": 0, "captures": 0, "duplicates": 0}
        self._joy_dirs = {}        # port -> last injected direction mask
        self._joy_buttons = {}     # port -> last injected IPC button mask
        self._joy_saved_mode = {}  # port -> original joyport mode before switching to djoy/cd32
        self._joy_mode_verified = set()

    # -- intake ------------------------------------------------------------
    def offer(self, obj, source="?"):
        """A parsed, CRC-valid record from a transport. Takes request and
        capture records, ignores everything else. Returns True when new."""
        t = obj.get("t")
        if t not in ("request", "capture"):
            return False
        key = (t, obj.get("seq"), obj.get("id"))
        if key in self.seen:
            self.stats["duplicates"] += 1
            return False
        self.seen.add(key)
        self.pending.append((obj, source, self.clock(), self.boot))
        return True

    def new_boot(self):
        """The guest rebooted (seq restarted): ids and seqs start again."""
        self.seen.clear()
        self.boot += 1
        self._joy_dirs.clear()
        self._joy_buttons.clear()
        self._joy_saved_mode.clear()
        self._joy_mode_verified.clear()

    def waiting(self):
        return bool(self.pending)

    # -- service -----------------------------------------------------------
    def service(self, mbox_addr):
        """Acts on the pending requests. Requests (not captures) wait while
        the mailbox is unknown. Returns the host records made."""
        made, keep = [], []
        for obj, source, t_seen, req_boot in self.pending:
            if obj.get("t") == "request" and mbox_addr is None:
                keep.append((obj, source, t_seen, req_boot))
                continue
            h = self._handle(obj, source, t_seen, mbox_addr, req_boot)
            self.host.append(h)
            made.append(h)
        self.pending = keep
        return made

    def _now(self):
        return round(self.clock() - self.t0, 3)

    def _handle(self, obj, source, t_seen, mbox_addr, req_boot=None):
        is_req = obj.get("t") == "request"
        what = obj.get("what") if is_req else {"screen": "screenshot", "audio_start": "audio_mark",
                                                 "audio_stop": "audio_mark"}.get(obj.get("what"), obj.get("what"))
        args = obj.get("args") if isinstance(obj.get("args"), dict) else {}
        if not is_req and obj.get("what") in ("audio_start", "audio_stop"):
            args = {"edge": obj["what"][6:]}
        rid = obj.get("id") if is_req else None
        tag = obj.get("tag") or ""
        t_start = self.clock()
        acked, result, ipc_trouble = False, {}, False
        if is_req:
            self.stats["requests"] += 1
        else:
            self.stats["captures"] += 1
        try:
            fn = getattr(self, f"_do_{what}", None) if what in KNOWN else None
            if fn is None:
                ok, result = False, {"error": f"unknown request {what!r}: never acknowledged (CONTRACT §13)"}
            else:
                ok, result = fn(obj, args, rid, tag)
        except OSError as e:     # IPC trouble: no ack, the guest times out
            ok, result, ipc_trouble = False, {"error": f"{type(e).__name__}: {e}"}, True
        if ok and is_req:
            reply = self._ack(mbox_addr, rid)
            acked = reply == "OK"
            if not acked:
                result["ack_error"] = reply
        elif is_req and result.pop("decline", False) and rid is not None:
            # a deliberate "no" (bench_longer/bench_more): answered, not a failure
            rid_i = _int(rid, None)
            reply = self._ack(mbox_addr, rid_i | 0x80000000) if rid_i is not None else f"ERROR\tbad request id {rid!r}"
            acked = reply == "OK"
            result["declined"] = True
            if not acked:
                result["ack_error"] = reply
        elif is_req and not ipc_trouble and rid is not None:
            # cannot serve it (unknown request, no joystick injection, ...):
            # refuse, so the guest stops waiting at once (CONTRACT §13)
            rid_i = _int(rid, None)
            if rid_i is not None:
                reply = self._ack(mbox_addr, rid_i | 0x80000000)
                result["refused"] = reply == "OK"
            else:
                result["refused"] = False
        elif not is_req:
            acked = None          # a capture record wants no ack
        if is_req:
            self.stats["acked" if acked else "not_acked"] += 1
        h = {"t": "host", "id": rid, "what": what, "tag": tag, "acked": acked, "result": result,
             "req_seq": obj.get("seq"), "req_t": obj.get("t"),
             "req_boot": self.boot if req_boot is None else req_boot, "source": source,
             "t_seen": round(t_seen - self.t0, 3), "t_done": self._now(),
             "latency_s": round(self.clock() - t_start, 3)}
        if not is_req:
            h["capture_what"] = obj.get("what")
        quiet = what in ("bench_longer", "bench_more") and acked and not result.get("error")
        if self.log and not quiet:     # the bench asks hundreds of these per entry
            self.log(f"host request {rid} {what} {tag!r}: {'acked' if acked else ('done' if acked is None else 'NOT acked')}"
                     + (f" ({result.get('error')})" if result.get("error") else ""))
        return h

    def _ack(self, mbox_addr, rid):
        try:
            return self.ipc.request(f"WRITE_MEM\t{mbox_addr + ACK_OFFSET:#x}\t4\t{int(rid) & 0xffffffff:#x}")
        except (OSError, TypeError, ValueError) as e:
            return f"ERROR\t{type(e).__name__}: {e}"

    # -- actions: each returns (ok, result) -----------------------------------
    def _do_wait(self, obj, args, rid, tag):
        return True, {}

    def _do_bench_longer(self, obj, args, rid, tag):
        """Ack: the guest doubles its count once more (the run was shorter
        than the host wants); refused: the count stands (docs/BENCH.md)."""
        if self.bench is None:
            return False, {"error": "no bench host in this launch"}
        ack, info = self.bench.decide("bench_longer", args)
        return ack, dict(info, decline=not ack) if "error" not in info else info

    def _do_bench_more(self, obj, args, rid, tag):
        """Ack: one more repetition (the two fastest disagree); refused: done."""
        if self.bench is None:
            return False, {"error": "no bench host in this launch"}
        ack, info = self.bench.decide("bench_more", args)
        return ack, dict(info, decline=not ack) if "error" not in info else info

    def _do_pacing(self, obj, args, rid, tag):
        """End of the (possibly warped) boot (tag "boot"), or the start of a
        module (tag = its name, flag modpace): set the warp state it runs
        with and verify it before the ack lets it start."""
        module = tag if tag and tag != "boot" else None
        warp = (1 if module in self.module_warp else self.pacing) if module else self.pacing
        want = f"OK\t{warp}"
        before = self.ipc.request("GET_WARP")
        switched = before != want
        if switched:
            reply = self.ipc.request(f"SET_WARP\t{warp}")
            if not reply.startswith("OK"):
                return False, {"error": f"IPC SET_WARP {warp}: {reply}"}
        after = self.ipc.request("GET_WARP")
        if after != want:
            return False, {"error": f"warp state after SET_WARP: expected {want!r}, got {after!r}"}
        result = {"warp": warp, "was": before.split("\t")[-1], "switched": switched}
        if module:
            self.module_pacing[module] = warp
            result["module"] = module
        if self.floppy_after is not None:
            # the payload loaded at turbo speed; the modules get real drive speed
            reply = self.ipc.request(f"SET_FLOPPY_SPEED\t{self.floppy_after}")
            if not reply.startswith("OK"):
                return False, {"error": f"IPC SET_FLOPPY_SPEED {self.floppy_after}: {reply}"}
            deadline = self.clock() + 5.0
            while True:
                got = self.ipc.request("GET_FLOPPY_SPEED")
                if got.startswith(f"OK\t{self.floppy_after}\t") or got == f"OK\t{self.floppy_after}":
                    break
                if self.clock() > deadline:
                    return False, {"error": f"floppy speed after SET_FLOPPY_SPEED {self.floppy_after}: {got!r}"}
                self.sleep(0.02)
            result["floppy_speed"] = self.floppy_after
            self.floppy_after = None
        self.pacing_done = True
        return True, result

    def _do_screenshot(self, obj, args, rid, tag):
        frames = max(0, min(_int(args.get("frames")), 50 * 60))
        if frames:
            self.sleep(frames / self.frame_hz)
        name = f"shot-{rid}-{_safe_tag(tag)}.png" if rid is not None else f"shot-c{obj.get('seq')}-{_safe_tag(tag)}.png"
        path = os.path.join(self.rawdir, name)
        reply = self.ipc.request(f"SCREENSHOT\t{path}", timeout=30)
        if not reply.startswith("OK"):
            return False, {"error": f"IPC SCREENSHOT: {reply}"}
        if not os.path.isfile(path):
            return False, {"error": f"IPC SCREENSHOT said {reply!r} but {path} does not exist"}
        res = {"path": self.rel + name, "sha256": _sha256(path), "size": os.path.getsize(path)}
        wh = png_size(path)
        if wh:
            res["width"], res["height"] = wh
        if frames:
            res["waited_frames"] = frames
        return True, res

    def _do_audio_mark(self, obj, args, rid, tag):
        if self.audio is None:
            return False, {"error": "no audio capture in this launch (SDL disk audio driver off: see --audio)"}
        edge = args.get("edge")
        if edge not in ("start", "stop"):
            return False, {"error": f"audio_mark edge {edge!r}: must be start or stop"}
        return True, self.audio.mark(edge, tag, rid, args)

    def _do_key(self, obj, args, rid, tag):
        code = _int(args.get("code"), -1)
        if not 0 <= code <= 0x7f:
            return False, {"error": f"key code {args.get('code')!r} is not an Amiga raw key code 0..0x7f"}
        up = 1 if _int(args.get("up")) else 0
        reply = self.ipc.request(f"SEND_KEY\t{code}\t{0 if up else 1}")
        if not reply.startswith("OK"):
            return False, {"error": f"IPC SEND_KEY: {reply}"}
        return True, {"injected": {"key": code, "up": up}, "ipc": f"SEND_KEY {code} {0 if up else 1}"}

    def _get_joyport_mode(self, port):
        reply = self.ipc.request(f"GET_JOYPORT_MODE\t{port}")
        if not reply.startswith("OK"):
            return None, reply
        parts = reply.split("\t")
        if len(parts) < 2:
            return None, reply
        return _int(parts[1], None), reply

    def _set_joyport_mode(self, port, mode):
        reply = self.ipc.request(f"SET_JOYPORT_MODE\t{port}\t{mode}")
        if not reply.startswith("OK"):
            return False, f"IPC SET_JOYPORT_MODE {port} {mode}: {reply}"
        deadline = self.clock() + 2.0
        while True:
            cur, got = self._get_joyport_mode(port)
            if cur is None or cur == mode:
                return True, None
            if self.clock() > deadline:
                return False, f"joyport {port} mode after SET_JOYPORT_MODE {mode}: {got!r}"
            self.sleep(0.01)

    def _ensure_joy_mode(self, port, allowed_modes, target_mode):
        cur, _ = self._get_joyport_mode(port)
        if cur is None or cur in allowed_modes:
            return True, False, None
        self._joy_saved_mode.setdefault(port, cur)
        ok, err = self._set_joyport_mode(port, target_mode)
        if not ok:
            if self._joy_saved_mode.get(port) == cur:
                del self._joy_saved_mode[port]
            return False, False, err
        return True, True, None

    def _restore_joyport(self, port):
        if port not in self._joy_saved_mode:
            return True, None
        saved = self._joy_saved_mode[port]
        try:
            self.ipc.request(f"SEND_JOYSTICK\t{port}\t0\t0")
        except OSError:
            pass
        ok, err = self._set_joyport_mode(port, saved)
        if ok:
            del self._joy_saved_mode[port]
            self._joy_mode_verified.discard(port)
            self._joy_dirs[port] = 0
            self._joy_buttons[port] = 0
        return ok, err

    def restore_joyports(self):
        """Release any injected joystick state and restore switched joyport modes."""
        for port in list(self._joy_saved_mode):
            try:
                self._restore_joyport(port)
            except OSError:
                pass

    def _do_mouse(self, obj, args, rid, tag):
        port = _int(args.get("port"), 0)
        # SEND_MOUSE moves mouse device 0 (setmousestate(0, ...)); it reaches
        # the guest only on the joyport that has the mouse attached.
        jp = self.options.get(f"joyport{port}", "mouse" if port == 0 else "none")
        if jp != "mouse":
            return False, {"error": f"mouse on port {port}: joyport{port}={jp} in this config; SEND_MOUSE drives "
                                    "the host mouse device, attached only where joyportN=mouse"}
        restored = False
        if port in self._joy_saved_mode:
            ok, err = self._restore_joyport(port)
            if not ok:
                return False, {"error": err}
            restored = True
        dx, dy, b = _int(args.get("dx")), _int(args.get("dy")), _int(args.get("buttons"))
        reply = self.ipc.request(f"SEND_MOUSE\t{dx}\t{dy}\t{b}")
        if not reply.startswith("OK"):
            return False, {"error": f"IPC SEND_MOUSE: {reply}"}
        res = {"injected": {"dx": dx, "dy": dy, "buttons": b, "port": port}}
        if restored:
            res["mode_restored"] = True
        return True, res

    def _do_joy(self, obj, args, rid, tag):
        port = _int(args.get("port"), 1)
        if not 0 <= port <= 3:
            return False, {"error": f"joystick port {args.get('port')!r} must be 0..3"}
        dirs_mask, err = _parse_joy_dirs(args.get("dirs", ""))
        if err:
            return False, {"error": err}
        if "fire" in args and args["fire"] is not None:
            fire = _int(args.get("fire"), -1)
            if not 0 <= fire <= 3:
                return False, {"error": f"joystick fire {args.get('fire')!r} must be 0..3"}
            buttons = fire
        else:
            buttons = self._joy_buttons.get(port, 0)
        switched = False
        if port not in self._joy_mode_verified:
            allowed = (JOY_MODE_JOYSTICK, JOY_MODE_GAMEPAD, JOY_MODE_CD32) if port < 2 else (
                JOY_MODE_JOYSTICK, JOY_MODE_GAMEPAD)
            ok, switched, merr = self._ensure_joy_mode(port, allowed, JOY_MODE_JOYSTICK)
            if not ok:
                return False, {"error": merr}
        reply = self.ipc.request(f"SEND_JOYSTICK\t{port}\t{dirs_mask}\t{buttons}")
        if not reply.startswith("OK"):
            if switched:
                self._restore_joyport(port)
            return False, {"error": f"IPC SEND_JOYSTICK: {reply}"}
        self._joy_mode_verified.add(port)
        self._joy_dirs[port] = dirs_mask
        self._joy_buttons[port] = buttons
        res = {"injected": {"port": port, "dirs": dirs_mask, "fire": buttons},
               "ipc": f"SEND_JOYSTICK {port} {dirs_mask} {buttons}"}
        if switched:
            res["mode_switched"] = JOY_MODE_JOYSTICK
        if args.get("restore") and port in self._joy_saved_mode:
            ok, rerr = self._restore_joyport(port)
            if not ok:
                return False, {"error": rerr}
            res["mode_restored"] = True
        return True, res

    def _do_cd32pad(self, obj, args, rid, tag):
        port = _int(args.get("port"), 1)
        if port not in (0, 1):
            return False, {"error": f"CD32 pad port {args.get('port')!r} must be 0 or 1"}
        mode = self.options.get(f"joyport{port}mode", "")
        if mode != "cd32joy":
            return False, {"error": f"no CD32 pad on port {port} (joyport{port}mode={mode or 'default'})"}
        buttons = _int(args.get("buttons"), -1)
        if not 0 <= buttons <= 0x7f:
            return False, {"error": f"CD32 buttons {args.get('buttons')!r} must be 0..0x7f"}
        if "dirs" in args and args["dirs"] is not None:
            dirs_mask, err = _parse_joy_dirs(args.get("dirs"))
            if err:
                return False, {"error": err}
        else:
            dirs_mask = self._joy_dirs.get(port, 0)
        if port not in self._joy_mode_verified:
            ok, _, merr = self._ensure_joy_mode(port, (JOY_MODE_CD32,), JOY_MODE_CD32)
            if not ok:
                return False, {"error": merr}
        ipc_buttons = _cd32_to_ipc_buttons(buttons)
        reply = self.ipc.request(f"SEND_JOYSTICK\t{port}\t{dirs_mask}\t{ipc_buttons}")
        if reply.startswith("OK"):
            self._joy_mode_verified.add(port)
            self._joy_dirs[port] = dirs_mask
            self._joy_buttons[port] = ipc_buttons
            return True, {"injected": {"port": port, "dirs": dirs_mask, "buttons": buttons,
                                       "ipc_buttons": ipc_buttons},
                          "ipc": f"SEND_JOYSTICK {port} {dirs_mask} {ipc_buttons}"}
        # Fallback for older Amiberry binaries without SEND_JOYSTICK: vouch for
        # all-released on a configured cd32joy port when no directions are held.
        if buttons == 0 and dirs_mask == 0:
            return True, {"injected": None, "buttons": 0, "port": port,
                          "note": f"joyport{port}={self.options.get(f'joyport{port}')} mode cd32joy, "
                                  f"no SEND_JOYSTICK ({reply}): every button reads released"}
        return False, {"error": f"IPC SEND_JOYSTICK: {reply}"}

    # -- results -------------------------------------------------------------
    def summary(self):
        by_what = {}
        for h in self.host:
            w = by_what.setdefault(h["what"] or "?", {"n": 0, "acked": 0})
            w["n"] += 1
            w["acked"] += 1 if h["acked"] else 0
        return dict(self.stats, by_what=by_what, unserved=len(self.pending))


def attach(merged, host_records):
    """Puts the host records into a records.Merged, each right after the
    request it answers (matched by boot, seq and id), marked ``host: True`` and
    sourced "host". Returns the number attached. Guest record counts
    (done.records, gaps) must skip entries with ``host`` set."""
    if not host_records:
        return 0
    recs = merged.records
    matched = set()
    for h in host_records:
        req_boot = h.get("req_boot")
        idx = None
        fallback = None
        for i, entry in enumerate(recs):
            if entry.get("host"):
                continue
            r = entry["rec"]
            if r.get("t") != h.get("req_t") or r.get("seq") != h.get("req_seq") or r.get("id") != h.get("id"):
                continue
            if req_boot is not None and entry.get("boot") != req_boot:
                continue
            fallback = i
            if id(entry) not in matched:
                idx = i
                break
        if idx is None:
            idx = fallback
        if idx is not None:
            matched.add(id(recs[idx]))
        boot = recs[idx]["boot"] if idx is not None else (
            req_boot if req_boot is not None else (recs[-1]["boot"] if recs else 0))
        item = {"boot": boot, "seq": h.get("req_seq"), "rec": h, "sources": ["host"], "host": True}
        if idx is None:
            recs.append(item)
        else:
            j = idx + 1
            while j < len(recs) and recs[j].get("host"):
                j += 1
            recs.insert(j, item)
    return len(host_records)


def guest_records(merged_records):
    """The merged records without the host's own (for integrity counts)."""
    return [m for m in merged_records if not m.get("host")]
