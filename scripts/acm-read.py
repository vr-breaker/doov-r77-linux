#!/usr/bin/env python3
"""Read-only capture of the R77 gadget's self-broadcast diagnostics.

Does not write to the tty, so it works even when the MUSB OUT path wedges.

Usage: acm-read.py [/dev/ttyACM0] [seconds]
"""
import os
import select
import sys
import termios
import time

DEV = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"
SECONDS = float(sys.argv[2]) if len(sys.argv) > 2 else 10.0


def main():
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

    print("READ_OK", DEV, flush=True)
    end = time.time() + SECONDS
    total = 0
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if not r:
            continue
        try:
            chunk = os.read(fd, 65536)
        except BlockingIOError:
            continue
        except OSError as e:
            print(f"\n[read error: {e}]", flush=True)
            break
        if not chunk:
            continue
        total += len(chunk)
        sys.stdout.write(chunk.decode("latin1", "replace"))
        sys.stdout.flush()

    print(f"\n[read {total} bytes]", flush=True)
    try:
        os.close(fd)
    except OSError:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
