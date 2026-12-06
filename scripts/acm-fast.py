#!/usr/bin/env python3
"""Grab the R77 ACM console for a few seconds and dump the kernel log.

The phone resets ~5-10 s after USB enumeration, so this probe sends the
highest-value commands first and reads them immediately.

Usage: acm-fast.py [/dev/ttyACM0]
"""
import os
import select
import sys
import termios
import time

DEV = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"


def main():
    # udev initially creates the node root:root 0600 and only later moves it
    # to group uucp.  The phone resets quickly, so retry for a short while.
    deadline = time.time() + 4.0
    fd = None
    while time.time() < deadline:
        try:
            fd = os.open(DEV, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
            break
        except FileNotFoundError:
            time.sleep(0.1)
        except PermissionError:
            time.sleep(0.2)
        except OSError as e:
            print(f"OPEN_FAIL {e}")
            return 1
    if fd is None:
        print("OPEN_FAIL permission/timeout")
        return 1

    a = termios.tcgetattr(fd)
    a[0] = 0
    a[1] = 0
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[3] = 0
    a[4] = termios.B115200
    a[5] = termios.B115200
    termios.tcsetattr(fd, termios.TCSANOW, a)

    def rd(t):
        end = time.time() + t
        out = b""
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.1)
            if r:
                try:
                    chunk = os.read(fd, 65536)
                except BlockingIOError:
                    continue
                except OSError as e:
                    print(f"\n[read error: {e}]")
                    break
                out += chunk
        return out.decode("latin1", "replace")

    print("OPEN_OK", DEV, flush=True)
    os.write(fd, b"\r")
    print("=== banner ===", flush=True)
    print(rd(0.4), flush=True)

    for cmd, wait in [
        ("dmesg", 8.0),
        ("cat /proc/interrupts", 1.5),
        ("cat /proc/uptime; echo END", 0.6),
    ]:
        try:
            os.write(fd, (cmd + "\r").encode())
        except OSError as e:
            print(f"[write error on {cmd!r}: {e}]")
            break
        print(f"=== {cmd} ===", flush=True)
        print(rd(wait), flush=True)

    try:
        os.close(fd)
    except OSError:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
