#!/usr/bin/env python3
"""Open the R77 CDC-ACM console and run a few bring-up commands.

Usage: acm-probe.py [/dev/ttyACM0] [seconds]

Prints everything it sees, with markers around each command, so the output
can be replayed after the phone possibly reboots.
"""
import os
import select
import sys
import termios
import time

DEV = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"
DRAIN = float(sys.argv[2]) if len(sys.argv) > 2 else 2.0

CMDS = [
    "uname -a",
    "cat /proc/version",
    "cat /proc/cmdline; echo",
    "cat /proc/device-tree/model; echo",
    "cat /proc/interrupts",
    "dmesg | tail -40",
    "ls -l /dev | head -40",
    "cat /sys/class/graphics/fb0/virtual_size 2>/dev/null; echo",
    "cat /sys/class/graphics/fb0/stride 2>/dev/null; echo",
    "cat /proc/uptime; echo",
]


def main():
    try:
        fd = os.open(DEV, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    except OSError as e:
        print(f"OPEN_FAIL {e}")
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
            r, _, _ = select.select([fd], [], [], 0.2)
            if r:
                try:
                    out += os.read(fd, 65536)
                except BlockingIOError:
                    pass
        return out.decode("latin1", "replace")

    print("OPEN_OK", DEV)
    os.write(fd, b"\r")
    print("=== boot output ===")
    print(rd(DRAIN))

    for cmd in CMDS:
        os.write(fd, (cmd + "\r").encode())
        time.sleep(0.6)
        print(f"=== {cmd} ===")
        print(rd(1.4))

    os.close(fd)
    return 0


if __name__ == "__main__":
    sys.exit(main())
