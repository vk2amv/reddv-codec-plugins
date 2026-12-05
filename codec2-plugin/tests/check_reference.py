#!/usr/bin/env python3
"""Checks that the plugin, driven over the RedDV protocol, produces exactly what
libcodec2's own reference tools c2enc and c2dec produce, on Codec2's speech samples.

  python3 tests/check_reference.py --exe build/linux/reddv-codec2 --codec2 ../vendor/codec2 \\
      --build build/codec2-linux
  python3 tests/check_reference.py --exe build/windows/reddv-codec2.exe --runner wine \\
      --codec2 ../vendor/codec2 --build build/codec2-windows
"""

import argparse
import os
import struct
import subprocess
import sys
import shutil
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_plugin import (CODECS, DECODE, DECODED, ENCODE, ENCODED, HELLO, OPEN, OPENED,  # noqa: E402
                          SHUTDOWN, Plugin)

C2_HEADER = 7  # c2enc writes a 7-byte .c2 file header
SAMPLES_FILES = ["hts1a.raw", "hts2a.raw", "ve9qrp_10s.raw"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", required=True)
    ap.add_argument("--codec2", required=True, help="codec2 source folder")
    ap.add_argument("--build", required=True, help="codec2 CMake build folder")
    ap.add_argument("--runner")
    args = ap.parse_args()

    # The reference tools come from the same platform's libcodec2 build, since decoder
    # output differs between Linux and Windows maths libraries by a sample value or two.
    tools = os.path.join(args.build, "src")
    ext = ".exe" if os.path.exists(os.path.join(tools, "c2enc.exe")) or "windows" in args.build else ""
    if not all(os.path.exists(os.path.join(tools, t + ext)) for t in ("c2enc", "c2dec")):
        subprocess.run(["cmake", "--build", args.build, "--target", "c2enc", "c2dec", "-j"], check=True,
                       stdout=subprocess.DEVNULL)
    pre = [args.runner] if args.runner else []

    def tool(name):
        return pre + [os.path.join(tools, name + ext)]

    exe = os.path.abspath(args.exe)
    argv = ([args.runner] if args.runner else []) + [exe, "--reddv-plugin"]
    p = Plugin(argv, os.path.dirname(exe))
    p.request(HELLO, 0, {"protocol": [1, 1], "host": "check_reference", "hostVersion": "1"}, timeout=5)

    failed = 0
    tmp = tempfile.mkdtemp()
    ch = 1
    for name in SAMPLES_FILES:
        raw_path = os.path.join(args.codec2, "raw", name)
        if not os.path.exists(raw_path):
            continue
        raw = open(raw_path, "rb").read()
        for cid, (frame_bytes, frame_ms) in CODECS.items():
            mode = cid.split("-")[1]
            n = frame_ms * 8
            nframes = len(raw) // (2 * n)
            pcm_in = raw[:nframes * 2 * n]
            ref_c2 = os.path.join(tmp, "ref.c2")
            ref_raw = os.path.join(tmp, "ref.raw")
            in_path = os.path.join(tmp, "in.raw")
            open(in_path, "wb").write(pcm_in)
            subprocess.run(tool("c2enc") + [mode, in_path, ref_c2], check=True, stderr=subprocess.DEVNULL)
            subprocess.run(tool("c2dec") + [mode, ref_c2, ref_raw], check=True,
                           stderr=subprocess.DEVNULL)
            ref_bits = open(ref_c2, "rb").read()[C2_HEADER:]
            ref_pcm = open(ref_raw, "rb").read()

            enc, dec = ch, ch + 1
            ch += 2
            assert p.request(OPEN, enc, {"codec": cid, "direction": "encode", "options": {}})[0] == OPENED
            assert p.request(OPEN, dec, {"codec": cid, "direction": "decode", "options": {}})[0] == OPENED
            bits = b""
            pcm = b""
            for f in range(nframes):
                t, frame = p.request(ENCODE, enc, pcm_in[f * 2 * n:(f + 1) * 2 * n])
                assert t == ENCODED
                bits += frame
            for f in range(nframes):
                t, out = p.request(DECODE, dec, b"\x00" + ref_bits[f * frame_bytes:(f + 1) * frame_bytes])
                assert t == DECODED
                pcm += out
            ok_bits = bits == ref_bits
            ok_pcm = pcm == ref_pcm
            failed += (not ok_bits) + (not ok_pcm)
            print("%s  %-16s %-12s %4d frames  encode %s c2enc, decode %s c2dec" % (
                "PASS" if ok_bits and ok_pcm else "FAIL", name, cid, nframes,
                "==" if ok_bits else "!=", "==" if ok_pcm else "!="))
    p.send(SHUTDOWN, 0)
    p.wait_exit(1.0)
    shutil.rmtree(tmp, ignore_errors=True)
    print("\nreference comparison: %d mismatches" % failed)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
