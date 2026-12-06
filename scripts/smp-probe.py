#!/usr/bin/env python3
"""Probe big-cluster bring-up: print CPU state, then online CPU4 and capture.

Run on the 4-CPU (maxcpus=4) debug boot.
Usage: smp-probe.py [/dev/ttyACM0]
"""
import os
import select
import sys
import termios
import time

DEV = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"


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
                except OSError as e:
                    out += f"\n[read error {e}]".encode()
                    break
        return out.decode("latin1", "replace")

    def cmd(c, wait):
        print(f"=== $ {c}", flush=True)
        try:
            os.write(fd, (c + "\r").encode())
        except OSError as e:
            print(f"[write error {e}]", flush=True)
            return
        print(rd(wait), flush=True)

    print("OPEN_OK", DEV, flush=True)
    os.write(fd, b"\r")
    time.sleep(0.4)
    print(rd(0.5), flush=True)

    cmd("cat /sys/devices/system/cpu/online; echo ON1", 1.5)
    cmd("dmesg", 7.0)
    for n in (1, 2, 3, 4):
        cmd(f"echo 1 > /sys/devices/system/cpu/cpu{n}/online; echo HP{n}=$?", 4.0)
        cmd("cat /proc/uptime; echo UP", 1.0)
    cmd("cat /sys/devices/system/cpu/online; echo ON2", 2.0)
    cmd("dmesg", 8.0)

    os.close(fd)
    return 0


if __name__ == "__main__":
    sys.exit(main())
