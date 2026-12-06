# R77 recovery notes (learned the hard way)

## Key layout for boot modes

The R77 has **no side volume rocker**. The keypad keys are reused for
volume/BROM combos:

| Function | Key |
| :--- | :--- |
| Volume down (BROM combo) | **Green Call** key |
| Volume up (BROM combo) | **Red End / Power** key |
| Power on/off | **Red End / Power** key |
| Left soft / Menu | top-left key above the call key |
| Right soft / Back | top-right key above the end key |

Reported by R77 owners:

- Holding **green Call + red End** while plugging USB is the "volume up +
  volume down" combo; on this phone it tends to **power the phone on**, not
  enter BROM.
- The mtkclient/BROM combo that works on the R77 is **both top soft keys**
  (left Menu + right Back, the two keys above the call/end keys), held while
  plugging USB.
- Force power off: hold **red End/Power** for 15-20 s.
- Recovery/fastboot: try `adb reboot bootloader` first. If Android is broken,
  try red End/Power + left/right soft keys; the exact combo varies by LK build.

## What went wrong in the first mainline test

1. A no-op DTBO was flashed to `dtbo_a` to stop the stock overlay from being
   applied to the mainline DTB.
2. `fastboot boot out/boot-doov-r77-usb.img` sent a 27 MB v2 image; the phone
   re-enumerated as MTK preloader/ACM and never produced a console.
3. Because `dtbo_a` was no-op, the stock Android/DumberOS boot also lost its
   panel overlay and the phone appeared dead (vibrate, no image).

Recovery: restore the stock `dtbo_a.bin`, then Android boots again.
`boot_a` was **not** flashed during that test.

## Safe test order from now on

- Keep the stock `dtbo_a` in place for the first RAM-boot attempts.
- Try, in order:
  1. v2 image with a flat DTB in the `dtb` field (stock dtbo untouched).
  2. v2 image with a DTBO-wrapped DTB (stock dtbo untouched).
  3. v0 image with `Image.gz + DTB` appended to the kernel (AGM M7 style).
- If a RAM boot fails, the phone should reboot to Android because no partition
  was written. If it does not, force off and power on.
- Only after a RAM boot reaches a USB console should we
  - flash a no-op/board DTBO, and
  - flash `boot_a`.
- Always keep `boot_b` stock.

## Restore stock partitions

From fastboot:

```bash
fastboot flash dtbo_a backup/r77afterclean/dtbo_a.bin
fastboot flash boot_a backup/r77afterclean/boot_a.bin
fastboot --set-active=a
fastboot reboot
```

From mtkclient/BROM (if fastboot is unavailable):

```bash
python mtk.py w dtbo_a backup/r77afterclean/dtbo_a.bin
python mtk.py w boot_a backup/r77afterclean/boot_a.bin
python mtk.py reset
```

Never write `preloader`, `lk`, `seccfg`, `nvram`, `nvdata`, `persist`,
`proinfo`, or `protect1/2`.

## ADB authorization

After a restore the host ADB key may be gone. On the phone, unlock and tap
**Allow USB debugging** (and "Always allow"). `adb devices` must say
`device`, not `unauthorized`.

## mtkclient access

`/dev/bus/usb/*` is normally root-only on this host. Either:

- add a udev rule for `0e8d` devices with `MODE="0666"`, or
- run mtkclient as root, or
- use its serial backend if the device exposes a CDC-ACM BROM port:
  `python mtk.py --serialport /dev/ttyACM0 ...` (the port is in `uucp`).
