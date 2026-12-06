#!/usr/bin/env python3
"""Decode the DOOV R77 persistent in-RAM kernel log / bring-up markers.

Usage: dump-ramlog.py <memlog.bin> [--tail N] [--all]

Layout (see kernel/doov_memcon.c):
  0x47a00000  entry marker  0xd00f1234 (written by the very first C code)
  0x47a01000  console header: magic "MCN1", len, size, stage, data[]
  0x47a3f000  unary stage counters ("DOOV" words)
  0x47a3f100  last initcall pointer (+ inverted copy)
  0x47a3f200  heartbeat: magic "OHDB", seq, ktime_ns, wdt ping count
  0x47a3f300  panic marker: magic "PAN1", ktime_ns
"""
import struct
import sys

BASE = 0x47A00000
CONSOLE = 0x1000
HB = 0x3F200
PANIC = 0x3F300
STAGE = 0x3F000


def u32(d, off):
    if off + 4 > len(d):
        return None
    return struct.unpack_from("<I", d, off)[0]


def u64(d, off):
    if off + 8 > len(d):
        return None
    return struct.unpack_from("<Q", d, off)[0]


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    path = sys.argv[1]
    tail = None
    if "--tail" in sys.argv:
        tail = int(sys.argv[sys.argv.index("--tail") + 1])
    data = open(path, "rb").read()

    if "--all" not in sys.argv:
        pass

    print(f"file {path} ({len(data)} bytes)")

    entry = u32(data, 0)
    print(f"entry marker @+0x0: {entry:#010x}"
          + ("  (kernel entered)" if entry == 0xD00F1234 else "  (missing)"))

    magic = u32(data, CONSOLE)
    ln = u32(data, CONSOLE + 4)
    size = u32(data, CONSOLE + 8)
    stage = u32(data, CONSOLE + 12)
    print(f"console magic @+0x1000: {magic:#010x}"
          + ("  (MCN1)" if magic == 0x314E434D else "  (bad)"))
    if magic == 0x314E434D and ln is not None:
        ln = min(ln, len(data) - CONSOLE - 16)
        text = data[CONSOLE + 16:CONSOLE + 16 + ln].decode("latin1")
        print(f"console len {ln} stage {stage}")
        print("--- log ---")
        if tail:
            print(text[-tail:])
        else:
            print(text)
        print("--- end log ---")

    # unary stage counters
    words = [u32(data, STAGE + i * 4) for i in range(32)]
    stages = 0
    while stages < 32 and words[stages] == 0x444F4F56:
        stages += 1
    print(f"stage counters: {stages}")

    p = u32(data, STAGE + 0x100)
    pi = u32(data, STAGE + 0x104)
    if p is not None:
        print(f"last initcall ptr: {p:#010x}"
              + ("" if pi is None or p ^ pi == 0xFFFFFFFF else " (inverted copy bad)"))

    hb_magic = u32(data, HB)
    hb_seq = u32(data, HB + 4)
    hb_ns = u64(data, HB + 8)
    hb_ping = u32(data, HB + 0x10)
    print(f"heartbeat: magic={hb_magic:#010x} seq={hb_seq} "
          f"ktime_ns={hb_ns} wdt_pings={hb_ping}")
    if hb_ns:
        print(f"heartbeat time: {hb_ns / 1e9:.3f} s")

    pan_magic = u32(data, PANIC)
    pan_ns = u64(data, PANIC + 8)
    print(f"panic marker: magic={pan_magic:#010x} ktime_ns={pan_ns}"
          + ("  (KERNEL PANICKED)" if pan_magic == 0x314E4150 else ""))
    if pan_magic == 0x314E4150 and pan_ns:
        print(f"panic time: {pan_ns / 1e9:.3f} s")

    return 0


if __name__ == "__main__":
    sys.exit(main())
