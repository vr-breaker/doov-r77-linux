#!/usr/bin/env python3
"""Read the DOOV R77 live kernel log over USB EP0 only.

The phone exposes a vendor-specific USB function ("doovlog", idVendor 0x0e8d,
idProduct 0x201d) with no endpoints.  The log ring is fetched with vendor
control transfers, so this works even when the MUSB bulk data path is wedged.

Usage:
    usb-dmesg.py [--tail BYTES] [--out FILE]
    usb-dmesg.py --follow [--tail BYTES]

Examples:
    scripts/usb-dmesg.py --tail 262144 > /tmp/doov-dmesg.txt
    scripts/usb-dmesg.py --follow | tee /tmp/doov-live.log
"""
import argparse
import ctypes
import glob
import os
import struct
import sys
import time

VID = "0e8d"
PID = "201d"
MAGIC = 0x31474C44  # "DLG1"

USBDEVFS_CONTROL = 0xC0185500
USBDEVFS_CLAIMINTERFACE = 0x8004550F

libc = ctypes.CDLL("libc.so.6", use_errno=True)


class CtrlTransfer(ctypes.Structure):
    _fields_ = [
        ("bRequestType", ctypes.c_uint8),
        ("bRequest", ctypes.c_uint8),
        ("wValue", ctypes.c_uint16),
        ("wIndex", ctypes.c_uint16),
        ("wLength", ctypes.c_uint16),
        ("timeout", ctypes.c_uint32),
        ("data", ctypes.POINTER(ctypes.c_uint8)),
    ]


def find_device():
    """Return (sysfs_dir, bus, dev, ifnum) for the doovlog interface."""
    for d in sorted(glob.glob("/sys/bus/usb/devices/*")):
        try:
            with open(os.path.join(d, "idVendor")) as f:
                if f.read().strip().lower() != VID:
                    continue
            with open(os.path.join(d, "idProduct")) as f:
                if f.read().strip().lower() != PID:
                    continue
        except OSError:
            continue

        ifnum = None
        for i in glob.glob(os.path.join(d, "*:*")):
            try:
                with open(os.path.join(i, "bInterfaceClass")) as f:
                    if f.read().strip().lower() != "ff":
                        continue
                with open(os.path.join(i, "bInterfaceNumber")) as f:
                    ifnum = int(f.read().strip(), 16)
                break
            except OSError:
                continue
        if ifnum is None:
            continue

        try:
            with open(os.path.join(d, "busnum")) as f:
                bus = int(f.read())
            with open(os.path.join(d, "devnum")) as f:
                dev = int(f.read())
        except OSError:
            continue
        return d, bus, dev, ifnum
    return None


class LogDevice:
    def __init__(self, bus, dev, ifnum):
        self.path = "/dev/bus/usb/%03d/%03d" % (bus, dev)
        self.ifnum = ifnum
        self.info_cache = None
        self.fd = os.open(self.path, os.O_RDWR)

        claimed = ctypes.c_uint(ifnum)
        r = libc.ioctl(self.fd, USBDEVFS_CLAIMINTERFACE,
                       ctypes.byref(claimed))
        if r < 0:
            err = ctypes.get_errno()
            # EBUSY/ENODATA are harmless: another usbfs consumer owns it.
            if err not in (16, 61):
                sys.stderr.write("claim interface %d: %s\n"
                                 % (ifnum, os.strerror(err)))

    def close(self):
        try:
            os.close(self.fd)
        except OSError:
            pass

    def control(self, rtype, req, value, length, timeout=1000):
        buf = (ctypes.c_uint8 * max(length, 1))()
        ctrl = CtrlTransfer(
            rtype, req, value, self.ifnum, length, timeout,
            ctypes.cast(buf, ctypes.POINTER(ctypes.c_uint8)))
        r = libc.ioctl(self.fd, USBDEVFS_CONTROL, ctypes.byref(ctrl))
        if r < 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err))
        return bytes(buf[:r])

    def info(self):
        data = self.control(0xC1, 0x01, 0, 36)
        if len(data) < 36:
            raise IOError("short INFO reply (%d bytes)" % len(data))
        magic, chunk = struct.unpack_from("<II", data, 0)
        head, tail, base = struct.unpack_from("<QQQ", data, 8)
        ring = struct.unpack_from("<I", data, 32)[0]
        if magic != MAGIC:
            raise IOError("bad INFO magic 0x%08x" % magic)
        return {
            "chunk": chunk or 4096,
            "head": head,
            "tail": tail,
            "base": base,
            "ring": ring,
        }

    def read_chunk(self, index, retries=2):
        last = None
        for _ in range(retries):
            try:
                return self.control(
                    0xC1, 0x02, index & 0xFFFF,
                    min(self.info_cache["chunk"], 4096), timeout=1500)
            except OSError as e:
                last = e
                time.sleep(0.05)
        raise last


def open_device(retries=30):
    for _ in range(retries):
        found = find_device()
        if found:
            _, bus, dev, ifnum = found
            try:
                d = LogDevice(bus, dev, ifnum)
                info = d.info()
                d.info_cache = info
                sys.stderr.write(
                    "doov: %s if=%d ring=%d head=%d tail=%d chunk=%d\n"
                    % (d.path, ifnum, info["ring"], info["head"],
                       info["tail"], info["chunk"]))
                return d
            except OSError as e:
                sys.stderr.write("doov: open %03d/%03d failed: %s\n"
                                 % (bus, dev, e))
        time.sleep(0.5)
    return None


def fetch(d, start, follow, out):
    pos = max(start, d.info_cache["base"])
    pos &= ~(d.info_cache["chunk"] - 1)
    written = 0

    while True:
        try:
            info = d.info()
        except OSError as e:
            if not follow:
                raise
            sys.stderr.write("doov: device gone (%s), reconnecting\n" % e)
            d.close()
            d = open_device()
            if d is None:
                return written
            info = d.info_cache
            pos = info["tail"] & ~(info["chunk"] - 1)

        d.info_cache = info
        if pos < info["tail"]:
            pos = info["tail"] & ~(info["chunk"] - 1)
        if pos > info["head"]:
            pos = info["head"] & ~(info["chunk"] - 1)

        chunk = info["chunk"]
        fails = 0
        while pos < info["head"]:
            index = (pos - info["base"]) // chunk
            if index < 0 or index > 0xFFFF:
                break
            try:
                data = d.read_chunk(index)
                fails = 0
            except OSError as e:
                fails += 1
                sys.stderr.write("doov: read chunk %d failed: %s (try %d)\n"
                                 % (index, e, fails))
                if fails >= 3:
                    sys.stderr.write("doov: device unresponsive, stopping\n")
                    return written
                if not follow:
                    # Advance past the bad block so one stuck transfer does
                    # not lose the rest of the log.
                    pos += chunk
                    continue
                time.sleep(0.2)
                break
            if not data:
                break
            out.write(data)
            out.flush()
            written += len(data)
            pos += len(data)
            # The MT6765 MUSB EP0 path is happier with a little spacing.
            time.sleep(0.003)

        if not follow:
            break
        time.sleep(0.25)
    return written


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tail", type=int, default=131072,
                    help="bytes of recent log to fetch (default 128 KiB)")
    ap.add_argument("--follow", action="store_true",
                    help="keep streaming new kernel log lines")
    ap.add_argument("--out", help="write to this file instead of stdout")
    args = ap.parse_args()

    d = open_device()
    if d is None:
        sys.stderr.write("doov: device %s:%s not found\n" % (VID, PID))
        return 1

    out = open(args.out, "wb") if args.out else sys.stdout.buffer
    try:
        start = max(d.info_cache["tail"],
                    d.info_cache["head"] - max(args.tail, 0))
        n = fetch(d, start, args.follow, out)
    finally:
        d.close()
        if args.out:
            out.close()
    sys.stderr.write("doov: %d bytes\n" % n)
    return 0


if __name__ == "__main__":
    sys.exit(main())
