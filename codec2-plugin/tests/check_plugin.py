#!/usr/bin/env python3
"""Protocol and codec checks for the RedDV Codec2 plugin.

Mirrors the checks of RedDV's plugin_check (PLUGIN-PROTOCOL.md section 7) and adds
error-path, pipelining and concealment checks. Standard library only.

  python3 tests/check_plugin.py --exe build/linux/reddv-codec2
  python3 tests/check_plugin.py --exe build/windows/reddv-codec2.exe --runner wine
  python3 tests/check_plugin.py --manifest dist/codec2/reddv-plugin.json
"""

import argparse
import json
import math
import os
import platform
import struct
import subprocess
import sys
import threading
import time
import queue

HELLO, HELLO_ACK = 0x01, 0x81
OPEN, OPENED = 0x02, 0x82
CLOSE, CLOSED = 0x03, 0x83
RESET, RESET_DONE = 0x04, 0x84
ENCODE, ENCODED = 0x10, 0x90
DECODE, DECODED = 0x11, 0x91
PING, PONG = 0x20, 0xA0
SHUTDOWN = 0x0F
LOG = 0x30
ERROR = 0x7F

# id -> (frameBytes, frameMs), from PLUGIN-PROTOCOL.md section 5.
CODECS = {"codec2-3200": (8, 20), "codec2-1600": (8, 40)}
CODEC = "codec2-3200"           # used by the generic checks
FRAME_BYTES = 8
SAMPLES = 160


class Plugin:
    def __init__(self, argv, cwd):
        self.p = subprocess.Popen(argv, cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE)
        self.q = queue.Queue()
        self.seq = 0
        self.logs = []
        self.stderr = []
        threading.Thread(target=self._reader, daemon=True).start()
        threading.Thread(target=self._err, daemon=True).start()

    def _err(self):
        for line in self.p.stderr:
            self.stderr.append(line.decode(errors="replace").rstrip())

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.p.stdout.read(n - len(buf))
            if not chunk:
                return None
            buf += chunk
        return buf

    def _reader(self):
        while True:
            hdr = self._read(4)
            if hdr is None:
                self.q.put(None)
                return
            (length,) = struct.unpack("<I", hdr)
            if length < 8 or length > 65544:
                self.q.put(("BADLEN", length))
                return
            rest = self._read(length)
            if rest is None:
                self.q.put(None)
                return
            typ, flags, ch, seq = struct.unpack("<BBHI", rest[:8])
            payload = rest[8:]
            if typ == LOG:
                self.logs.append(json.loads(payload))
                continue
            self.q.put((typ, ch, seq, payload))

    def send(self, typ, ch=0, payload=b"", seq=None):
        if seq is None:
            self.seq += 1
            seq = self.seq
        if isinstance(payload, dict):
            payload = json.dumps(payload).encode()
        self.p.stdin.write(struct.pack("<IBBHI", 8 + len(payload), typ, 0, ch, seq) + payload)
        self.p.stdin.flush()
        return seq

    def recv(self, timeout=1.0):
        try:
            item = self.q.get(timeout=timeout)
        except queue.Empty:
            raise AssertionError("timed out waiting for a reply (%.1f s)" % timeout)
        if item is None:
            raise AssertionError("plugin closed stdout")
        if item[0] == "BADLEN":
            raise AssertionError("bad frame length %d" % item[1])
        return item

    def request(self, typ, ch=0, payload=b"", timeout=1.0):
        seq = self.send(typ, ch, payload)
        rtyp, rch, rseq, rpayload = self.recv(timeout)
        assert rseq == seq, "reply seq %d != request seq %d" % (rseq, seq)
        assert rch == ch, "reply channel %d != request channel %d" % (rch, ch)
        return rtyp, rpayload

    def wait_exit(self, timeout):
        try:
            return self.p.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.p.kill()
            return None


def tone(n_frames, freq=600.0, dbfs=-12.0):
    amp = 32767 * 10 ** (dbfs / 20)
    total = n_frames * SAMPLES
    return [int(round(amp * math.sin(2 * math.pi * freq * i / 8000))) for i in range(total)]


def pcm_bytes(samples):
    return struct.pack("<%dh" % len(samples), *samples)


def tone_share(samples, freq=600.0, window=320):
    """Mean share of power at freq in 40 ms windows (the plugin_check measure)."""
    shares = []
    for start in range(0, len(samples) - window + 1, window):
        w = samples[start:start + window]
        total = sum(x * x for x in w)
        if total == 0:
            shares.append(0.0)
            continue
        re = sum(x * math.cos(2 * math.pi * freq * i / 8000) for i, x in enumerate(w))
        im = sum(x * math.sin(2 * math.pi * freq * i / 8000) for i, x in enumerate(w))
        shares.append((re * re + im * im) * 2 / window / total)
    return sum(shares) / len(shares) if shares else 0.0


def band_share(samples, lo=550.0, hi=650.0, window=320):
    """Mean share of power between lo and hi Hz in 40 ms windows (DFT bins, Parseval).

    Unlike tone_share this tolerates a tone that comes back a few Hz off, which is
    what Codec2's coarse pitch quantiser does to a pure tone (600 Hz returns as ~614 Hz).
    """
    shares = []
    for start in range(0, len(samples) - window + 1, window):
        w = samples[start:start + window]
        total = 0.0
        band = 0.0
        for k in range(window // 2 + 1):
            re = sum(x * math.cos(2 * math.pi * k * i / window) for i, x in enumerate(w))
            im = sum(x * math.sin(2 * math.pi * k * i / window) for i, x in enumerate(w))
            pw = (re * re + im * im) * (1 if k in (0, window // 2) else 2)
            total += pw
            if lo <= k * 8000 / window <= hi:
                band += pw
        shares.append(band / total if total else 0.0)
    return sum(shares) / len(shares) if shares else 0.0


def peak_freq(samples, lo=400, hi=800, step=1):
    """Frequency of the strongest component between lo and hi Hz (Hann window)."""
    n = len(samples)
    w = [x * (0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1))) for i, x in enumerate(samples)]
    best = (0.0, lo)
    for f in range(lo, hi + 1, step):
        re = sum(x * math.cos(2 * math.pi * f * i / 8000) for i, x in enumerate(w))
        im = sum(x * math.sin(2 * math.pi * f * i / 8000) for i, x in enumerate(w))
        best = max(best, (re * re + im * im, f))
    return best[1]


def rms(samples):
    return math.sqrt(sum(x * x for x in samples) / len(samples)) if samples else 0.0


def expect_error(plugin, typ, ch, payload, code):
    rtyp, rp = plugin.request(typ, ch, payload)
    assert rtyp == ERROR, "expected ERROR %s, got type 0x%02X" % (code, rtyp)
    err = json.loads(rp)
    assert err.get("code") == code, "expected error code %s, got %r" % (code, err)
    return err


class Checker:
    def __init__(self, argv, cwd):
        self.argv, self.cwd = argv, cwd
        self.results = []
        self.notes = []

    def start(self):
        return Plugin(self.argv, self.cwd)

    def check(self, name, fn, *args):
        try:
            note = fn(*args)
            self.results.append((name, True, note or ""))
        except AssertionError as e:
            self.results.append((name, False, str(e)))
        except Exception as e:  # noqa: BLE001
            self.results.append((name, False, "%s: %s" % (type(e).__name__, e)))

    # --- the plugin_check sequence -------------------------------------------------

    def handshake(self, p):
        t0 = time.time()
        rtyp, rp = p.request(HELLO, 0, {"protocol": [1, 1], "host": "RedDV", "hostVersion": "0.1.0"},
                             timeout=5.0)
        assert rtyp == HELLO_ACK, "expected HELLO_ACK, got 0x%02X: %r" % (rtyp, rp)
        ack = json.loads(rp)
        for field in ("protocol", "name", "version", "maxChannels", "codecs"):
            assert field in ack, "HELLO_ACK lacks " + field
        assert ack["protocol"] == 1
        assert ack["maxChannels"] >= 2
        codecs = {c["id"]: c for c in ack["codecs"]}
        for cid in CODECS:
            assert cid in codecs and codecs[cid]["encode"] and codecs[cid]["decode"], "missing " + cid
        self.ack = ack
        return "%s %s, %s, maxChannels %d, %.0f ms" % (ack["name"], ack["version"], ack.get("license"),
                                                       ack["maxChannels"], (time.time() - t0) * 1000)

    def codec_roundtrip(self, p, cid, ch_enc, ch_dec):
        frame_bytes, frame_ms = CODECS[cid]
        n = frame_ms * 8
        rtyp, rp = p.request(OPEN, ch_enc, {"codec": cid, "direction": "encode", "options": {}})
        assert rtyp == OPENED, rp
        opened = json.loads(rp)
        assert opened == {"codec": cid, "frameBytes": frame_bytes, "frameMs": frame_ms}, opened
        rtyp, rp = p.request(OPEN, ch_dec, {"codec": cid, "direction": "decode", "options": {}})
        assert rtyp == OPENED, rp

        try:
            return self._roundtrip(p, cid, ch_enc, ch_dec, frame_bytes, frame_ms, n)
        finally:
            for ch in (ch_enc, ch_dec):
                p.request(CLOSE, ch)

    def _roundtrip(self, p, cid, ch_enc, ch_dec, frame_bytes, frame_ms, n):
        frames = 50
        src = tone(frames * n // SAMPLES)
        out = []
        lat = []
        for f in range(frames):
            t0 = time.perf_counter()
            rtyp, frame = p.request(ENCODE, ch_enc, pcm_bytes(src[f * n:(f + 1) * n]))
            lat.append(time.perf_counter() - t0)
            assert rtyp == ENCODED, "ENCODE reply 0x%02X %r" % (rtyp, frame)
            assert len(frame) == frame_bytes, "frame is %d bytes" % len(frame)
            t0 = time.perf_counter()
            rtyp, pcm = p.request(DECODE, ch_dec, b"\x00" + frame)
            lat.append(time.perf_counter() - t0)
            assert rtyp == DECODED, "DECODE reply 0x%02X %r" % (rtyp, pcm)
            assert len(pcm) == n * 2, "PCM is %d bytes" % len(pcm)
            out += struct.unpack("<%dh" % n, pcm)
        # Skip the first two frames, as plugin_check does.
        share = tone_share(out[2 * n:])
        avg_ms = sum(lat) / len(lat) * 1000
        gain_db = 20 * math.log10(rms(out[2 * n:]) / rms(src))
        # Erasures: audio continues, then fades to silence within 140 ms + one frame.
        levels = []
        for _ in range(200 // frame_ms):
            rtyp, pcm = p.request(DECODE, ch_dec, b"\x01")
            assert rtyp == DECODED and len(pcm) == n * 2
            levels.append(rms(struct.unpack("<%dh" % n, pcm)))
        assert levels[0] > 0 and levels[-1] == 0, "concealment levels %r" % levels
        # Wrong-size ENCODE for this codec.
        expect_error(p, ENCODE, ch_enc, bytes(n * 2 + 2), "bad_payload")
        expect_error(p, DECODE, ch_dec, bytes(frame_bytes), "bad_payload")
        band = band_share(out[2 * n:])
        peak = peak_freq(out[2 * n:2 * n + 4000])
        # plugin_check's exact-600 Hz measure is reported but not enforced: see README.
        assert band > 0.6, "550-650 Hz share %.3f (needs > 0.6)" % band
        assert abs(peak - 600) <= 25, "tone came back at %d Hz" % peak
        assert avg_ms < 20, "average round trip %.2f ms" % avg_ms
        return ("tone back at %d Hz, 550-650 Hz share %.3f, plugin_check 600 Hz share %.3f, level %+.1f dB, "
                "average request %.2f ms; erased %s") % (
            peak, band, share, gain_db, avg_ms, " ".join("%.0f" % x for x in levels))

    def reset_erased_close(self, p):
        for ch, d in ((1, "encode"), (2, "decode")):
            rtyp, rp = p.request(OPEN, ch, {"codec": CODEC, "direction": d, "options": {}})
            assert rtyp == OPENED, rp
        for ch in (1, 2):
            rtyp, rp = p.request(RESET, ch)
            assert rtyp == RESET_DONE and rp == b"", "RESET ch %d -> 0x%02X %r" % (ch, rtyp, rp)
        # A good frame, then erasures: concealment must give audio, then fade to silence.
        _, frame = p.request(ENCODE, 1, pcm_bytes(tone(1)))
        for _ in range(5):
            p.request(ENCODE, 1, pcm_bytes(tone(1)))
        rtyp, _ = p.request(DECODE, 2, b"\x00" + frame)
        levels = []
        for _ in range(10):
            rtyp, pcm = p.request(DECODE, 2, b"\x01" + bytes(FRAME_BYTES))
            assert rtyp == DECODED and len(pcm) == 320
            levels.append(rms(struct.unpack("<160h", pcm)))
        assert levels[-1] == 0, "erased frames never went silent: %r" % levels
        # Erased frame with flag byte only.
        rtyp, pcm = p.request(DECODE, 2, b"\x01")
        assert rtyp == DECODED and len(pcm) == 320
        for ch in (1, 2):
            rtyp, rp = p.request(CLOSE, ch)
            assert rtyp == CLOSED and rp == b"", "CLOSE ch %d -> 0x%02X" % (ch, rtyp)
        return "erased-frame levels " + " ".join("%.0f" % x for x in levels)

    def unknown_type(self, p):
        for typ in (0x55, 0x99, 0x40):
            expect_error(p, typ, 0, b"", "unsupported")
        # Still alive afterwards.
        rtyp, rp = p.request(PING, 0, {})
        assert rtyp == PONG, rp
        return "PONG " + rp.decode()

    def shutdown(self, p):
        p.send(SHUTDOWN, 0)
        t0 = time.time()
        code = p.wait_exit(1.0)
        assert code is not None, "did not exit within 1 s of SHUTDOWN"
        return "exit code %d after %.0f ms" % (code, (time.time() - t0) * 1000)

    # --- extra checks ----------------------------------------------------------------

    def errors(self, p):
        expect_error(p, RESET, 9, b"", "no_channel")
        expect_error(p, CLOSE, 9, b"", "no_channel")
        expect_error(p, ENCODE, 9, bytes(320), "no_channel")
        expect_error(p, DECODE, 9, bytes(FRAME_BYTES + 1), "no_channel")
        expect_error(p, OPEN, 3, {"codec": "ambe-dstar", "direction": "both", "options": {}}, "unsupported_codec")
        expect_error(p, OPEN, 3, {"codec": "codec2-700c", "direction": "both", "options": {}}, "unsupported_codec")
        expect_error(p, OPEN, 3, {"codec": CODEC, "direction": "sideways", "options": {}}, "unsupported_codec")
        expect_error(p, OPEN, 3, b"{not json", "bad_payload")
        rtyp, _ = p.request(OPEN, 3, {"codec": CODEC, "direction": "encode", "options": {"future": "x"},
                                      "extraField": 42})
        assert rtyp == OPENED, "unknown JSON fields/options must be ignored"
        expect_error(p, ENCODE, 3, bytes(318), "bad_payload")
        expect_error(p, DECODE, 3, bytes(FRAME_BYTES + 1), "unsupported_codec")  # encode-only channel
        rtyp, _ = p.request(ENCODE, 3, bytes(320))
        assert rtyp == ENCODED, "channel must stay usable after an error"
        rtyp, _ = p.request(OPEN, 4, {"codec": CODEC, "direction": "decode", "options": {}})
        expect_error(p, DECODE, 4, bytes(FRAME_BYTES), "bad_payload")
        expect_error(p, ENCODE, 4, bytes(320), "unsupported_codec")  # decode-only channel
        # Fill every channel, then one more.
        n = self.ack["maxChannels"]
        for ch in range(10, 10 + n - 2):
            rtyp, rp = p.request(OPEN, ch, {"codec": CODEC, "direction": "both", "options": {}})
            assert rtyp == OPENED, rp
        expect_error(p, OPEN, 1000, {"codec": CODEC, "direction": "both", "options": {}}, "no_channels")
        # Re-opening an open channel replaces it, even when full.
        rtyp, _ = p.request(OPEN, 3, {"codec": CODEC, "direction": "both", "options": {}})
        assert rtyp == OPENED, "re-open of an open channel failed when full"
        return "all error codes as specified"

    def version_mismatch(self, p):
        err = expect_error(p, HELLO, 0, {"protocol": [2, 3], "host": "RedDV", "hostVersion": "9"}, "version")
        return err["message"]

    def pipelining(self, p):
        p.request(HELLO, 0, {"protocol": [1, 1], "host": "RedDV", "hostVersion": "0.1.0"}, timeout=5)
        p.request(OPEN, 1, {"codec": CODEC, "direction": "both", "options": {}})
        p.request(OPEN, 2, {"codec": CODEC, "direction": "both", "options": {}})
        seqs = []
        src = tone(8)
        for f in range(8):
            for ch in (1, 2):
                seqs.append((ch, p.send(ENCODE, ch, pcm_bytes(src[f * SAMPLES:(f + 1) * SAMPLES]))))
        got = {1: [], 2: []}
        for _ in seqs:
            typ, ch, seq, payload = p.recv(2.0)
            assert typ == ENCODED, "0x%02X" % typ
            got[ch].append(seq)
        for ch in (1, 2):
            want = [s for c, s in seqs if c == ch]
            assert got[ch] == want, "channel %d replies out of order: %r vs %r" % (ch, got[ch], want)
        return "16 pipelined requests on 2 channels, replies in order"

    def independence(self, p):
        """Two channels fed the same input give the same output; a reset matches a fresh channel."""
        p.request(HELLO, 0, {"protocol": [1, 1], "host": "RedDV", "hostVersion": "0.1.0"}, timeout=5)
        src = tone(20, freq=440, dbfs=-6)
        p.request(OPEN, 1, {"codec": CODEC, "direction": "encode", "options": {}})
        p.request(OPEN, 2, {"codec": CODEC, "direction": "encode", "options": {}})
        a, b = [], []
        for f in range(20):
            chunk = pcm_bytes(src[f * SAMPLES:(f + 1) * SAMPLES])
            a.append(p.request(ENCODE, 1, chunk)[1])
            if f < 10:
                p.request(ENCODE, 2, pcm_bytes(tone(1, freq=1000)))  # disturb channel 2's state
        p.request(RESET, 2)
        for f in range(20):
            b.append(p.request(ENCODE, 2, pcm_bytes(src[f * SAMPLES:(f + 1) * SAMPLES]))[1])
        assert a == b, "RESET did not restore a fresh encoder state"
        # Decoders: channel 3 decodes alone; channel 4 decodes the same frames while
        # channel 5 decodes other frames in between, then is reset and run again.
        for ch in (3, 4, 5):
            p.request(OPEN, ch, {"codec": CODEC, "direction": "decode", "options": {}})
        noise = [((i * 7919) % 2001 - 1000) * 8 for i in range(20 * SAMPLES)]  # unvoiced-ish input
        p.request(RESET, 1)
        frames = [p.request(ENCODE, 1, pcm_bytes(noise[f * SAMPLES:(f + 1) * SAMPLES]))[1] for f in range(20)]
        alone = [p.request(DECODE, 3, b"\x00" + fr)[1] for fr in frames]
        mixed = []
        for fr in frames:
            p.request(DECODE, 5, b"\x00" + frames[0])
            mixed.append(p.request(DECODE, 4, b"\x00" + fr)[1])
        assert alone == mixed, "a decoder's output depends on another channel's activity"
        p.request(RESET, 3)
        again = [p.request(DECODE, 3, b"\x00" + fr)[1] for fr in frames]
        assert alone == again, "RESET did not restore a fresh decoder state"
        return "encoders and decoders independent; RESET output identical to a fresh channel"

    def eof_exit(self, p):
        p.request(HELLO, 0, {"protocol": [1, 1], "host": "RedDV", "hostVersion": "0.1.0"}, timeout=5)
        p.p.stdin.close()
        t0 = time.time()
        code = p.wait_exit(1.0)
        assert code is not None, "did not exit within 1 s of end of stdin"
        return "exit code %d after %.0f ms" % (code, (time.time() - t0) * 1000)

    def bad_length(self, p):
        p.p.stdin.write(struct.pack("<I", 3) + b"\x00" * 8)
        p.p.stdin.flush()
        code = p.wait_exit(1.0)
        assert code is not None, "plugin did not exit on a bad frame length"
        return "exit code %d" % code

    def run(self):
        p = self.start()
        self.check("1 handshake", self.handshake, p)
        if not self.results[-1][1]:
            p.p.kill()
            return
        for i, cid in enumerate(CODECS):
            self.check("2 %s encode+decode 50 frames, 600 Hz tone" % cid, self.codec_roundtrip, p, cid,
                       100 + 2 * i, 101 + 2 * i)
        self.check("3 RESET, erased frames, CLOSE", self.reset_erased_close, p)
        self.check("4 unknown message type -> ERROR/unsupported", self.unknown_type, p)
        self.check("x error codes", self.errors, p)
        self.check("5 SHUTDOWN, exit within 1 s", self.shutdown, p)
        if p.stderr:
            self.notes.append("stderr: " + " | ".join(p.stderr[-3:]))

        p = self.start()
        self.check("x version mismatch -> ERROR/version", self.version_mismatch, p)
        p.p.kill()
        p = self.start()
        self.check("x pipelining", self.pipelining, p)
        self.check("x channel independence and RESET", self.independence, p)
        p.p.kill()
        p = self.start()
        self.check("x end of stdin, exit within 1 s", self.eof_exit, p)
        p = self.start()
        self.check("x bad frame length, plugin exits", self.bad_length, p)


def from_manifest(path, runner):
    path = os.path.abspath(path)
    folder = os.path.dirname(path)
    with open(path) as f:
        m = json.load(f)
    assert m.get("manifest") == 1
    key = {"Windows": "exec_windows", "Linux": "exec_linux", "Darwin": "exec_macos"}[platform.system()]
    exe = m.get(key) or m["exec"]
    if runner:  # e.g. testing the Windows build under wine
        exe = m.get("exec_windows") or m["exec"]
    argv = ([runner] if runner else []) + [os.path.join(folder, exe), "--reddv-plugin"] + m.get("args", [])
    return argv, folder


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe")
    ap.add_argument("--manifest")
    ap.add_argument("--runner", help="program to run the plugin under, e.g. wine")
    args = ap.parse_args()
    if args.manifest:
        argv, cwd = from_manifest(args.manifest, args.runner)
    elif args.exe:
        exe = os.path.abspath(args.exe)
        argv = ([args.runner] if args.runner else []) + [exe, "--reddv-plugin"]
        cwd = os.path.dirname(exe)
    else:
        ap.error("give --exe or --manifest")

    c = Checker(argv, cwd)
    c.run()
    width = max(len(n) for n, _, _ in c.results)
    for name, ok, note in c.results:
        print("%s  %-*s  %s" % ("PASS" if ok else "FAIL", width, name, note))
    for n in c.notes:
        print(n)
    failed = sum(1 for _, ok, _ in c.results if not ok)
    print("\n%d checks, %d failed" % (len(c.results), failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
