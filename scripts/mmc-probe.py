#!/usr/bin/env python3
"""Check eMMC/SD bring-up: /proc/partitions, /dev/mmcblk*, and dmesg."""
import os
import select
import sys
import termios
import time

DEV = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"

CMDS = [
    ("uname -a; echo UN", 1.5),
    ("cat /etc/alpine-release 2>/dev/null; apk --version 2>/dev/null; echo REL", 1.5),
    ("cat /proc/partitions; echo PEND", 2.0),
    ("ls -l /dev/mmcblk* 2>/dev/null; echo LEND", 2.0),
    ("dmesg", 8.0),
    ("cat /proc/uptime; echo UEND", 1.0),
]


def main():
    deadline = time.time() + 5.0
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
        print("OPEN_FAIL timeout")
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
                    out += os.read(fd, 65536)
                except BlockingIOError:
                    pass
                except OSError:
                    break
        return out.decode("latin1", "replace")

    print("OPEN_OK", DEV, flush=True)
    os.write(fd, b"\r")
    time.sleep(0.4)
    print(rd(0.5), flush=True)
    for c, w in CMDS:
        print(f"=== $ {c}", flush=True)
        os.write(fd, (c + "\r").encode())
        print(rd(w), flush=True)
    os.close(fd)
    return 0


if __name__ == "__main__":
    sys.exit(main())
