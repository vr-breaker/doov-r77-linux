# Bring-up roadmap (execution detail)

This is the order in which the port should be attempted. Do not skip gate 2:
a boot that produces no console is indistinguishable from a brick until USB
serial works.

## Gate 0 — verify the backup

```bash
cd dumps && sha256sum -c SHA256SUMS
```

The images themselves stay in `backup/r77afterclean` and
`backup/preloader1backup`.

## Gate 1 — build the kernel and DTB

Source: clean mainline **Linux 7.4-rc5** (`../linux-7.4-rc5`), plus the MT6765
dtsi/header pieces and the PMIC_AP clock patch in `kernel/`. Base config:
`kernel/doov-r77-7.4_defconfig`.

```bash
./scripts/build-kernel-7.4.sh      # builds Image.gz + DTB from mainline 7.4
```

Checks:

```bash
dtc -I dtb -O dts out/linux/arch/arm64/boot/dts/mediatek/mt6762-doov-r77.dtb >/dev/null
grep -E 'CONFIG_(MEDIA_CAMERA_SUPPORT|VIDEO_HI846|MTK_CAMSV|MTK_IMGSENSOR|MTK_CAMERA_ISP|MTK_CCU)' out/linux/.config
# must all be "is not set"
```

## Gate 2 — USB console only

Build a debug initramfs (`scripts/mk-initramfs-debug.sh`) with:

- busybox static (`/bin/sh`, `mount`, `cat`, `dmesg`, `ls`, `ip`);
- `init` mounts proc/sys/dev, creates the USB gadget (ACM + ECM), prints a
  banner, and runs a shell on `ttyGS0` and `tty0`;
- optional `ramoops`/pstore for post-mortem logs.

Package:

```bash
./scripts/mk-bootimg.sh
# -> out/boot-doov-r77.img
```

Test in this order:

1. `adb reboot bootloader`
2. `fastboot boot out/boot-doov-r77.img` — RAM boot, nothing written.
   - If LK supports it, you will see `Linux version 7.3.6...` on USB ACM.
   - If it returns `unknown command`/`not supported`, go to step 3.
3. `fastboot flash boot_a out/boot-doov-r77.img` then `fastboot reboot`.
   - Keep `boot_b` stock and untouched.
   - To recover: `fastboot --set-active=b` or reflash `boot_a.bin` from backup.

Expected early log (UART0 and/or USB ACM):

```
Booting Linux on physical CPU 0x0000000000 ...
Linux version 7.3.6 ... (aarch64-linux-gnu-gcc ...)
Machine model: DOOV R77 (no camera)
...
mtk-pmic-wrap 1000d000.pwrap: ...
mtk-sd 11230000.mmc: ...
```

If there is no output at all, check:

- `earlycon` address `0x11002000` (UART0) and baud 921600;
- boot image `--base`/`--kernel_offset`/`--dtb_offset` vs the stock image;
- the DTB is actually appended in the boot image (`unpack_bootimg --boot_img`);
- the kernel is `Image.gz`, not an uncompressed Image (LK expects gzip here).

## Gate 3 — storage

Start read-only:

```bash
# in the USB shell
cat /proc/partitions
ls /sys/class/mmc_host
```

Targets:

- `mmc0` = eMMC (32 GB), `mmc1` = microSD.
- First mount the existing `userdata` read-only if possible; do not write until
  the partition table and encryption state are understood.
- Preferred rootfs: microSD (FAT/ext4) or a file-backed image on `userdata`.
  Reformatting `userdata` wipes DumberOS; only do it after a verified backup.

## Gate 4 — display

Two strategies, in order:

1. **LK handoff** (default): the stock LK already initialized the R61318 panel
   and left the splash on screen. The mainline panel driver must not assert
   reset or send init commands; it should only set the DSI mode and start
   scanning. The rabbit R1 driver's `lk_handoff` logic is the template.
2. **Full init**: extract the stock LCM init sequence from the 4.19 kernel
   (the `l283_r61318` driver), convert it to a `drm_panel` init table, and add
   proper reset/bias sequencing (GPIO45 reset, GPIO172/173 bias).

Backlight: `pwm-backlight` on `&pwm1` (disp PWM). If the PWM clock is not
available at probe, use `regulator_ignore_unused`/`clk_ignore_unused` during
bring-up and fix the clock parents later.

Acceptance: console or logo visible; backlight changes with
`/sys/class/backlight/*/brightness`; no flicker/blank after 10 minutes.

## Gate 5 — input

- Keypad: `&keypad { keypad,num-rows = <5>; keypad,num-columns = <9>;
  linux,keymap = <...>; }` with the decoded table in `06-input.md`.
- Touch: `edt-ft5x06` node on I2C0 `0x38`; verify `getevent -pl` shows
  `ABS_MT_POSITION_X/Y` 0..480/0..640.
- PMIC keys: MT6357 `keys` node; volume-down GPIO7.
- Acceptance: every key produces the expected code; touch tracks all 5 points;
  no stuck key after suspend.

## Gate 6 — rootfs and UI

- `pmos/device-doov-r77` is a draft device package; build with `pmbootstrap`
  (install from postmarketOS/pmbootstrap, `pmbootstrap init` -> device
  `doov-r77`, kernel `mainline`).
- Session: Sway + pixman (no mainline PowerVR DRM yet), 480×640 output,
  on-screen keyboard hidden by default.
- Reuse the Cat shell/T9 only after the input layer is stable.
- No camera packages, no camera services.

## Gate 7 — power/audio/sensors

- Add HL7005 charger driver (from the MT6739 tree) at I2C6 `0x6a`.
- MT6357 gauge + simple-battery profile.
- AW87391: start with the `aw8738`/`aw87390` driver, compare register writes
  with the ACF blob, add a UCM profile.
- gsensor/ALS on I2C1; vibrator on MT6357 VIBR.
- Suspend: MT6765 SPM sleep driver; validate wake on power/keypad/RTC.

## Gate 8 — connectivity (stretch)

- Wi-Fi/BT MT6631: haretic gen4m staging + stock firmware from `vendor`.
- Modem: haretic CCCI staging; AGM M7's data-only MT6739 modem + ModemManager
  plugin as the reference. Calls/SMS are not assumed.
- GPU: vendor PowerVR RGX DDK, only after display/memory stability.

## Rollback table

| Symptom | Recovery |
| :--- | :--- |
| No USB, no display after `boot_a` flash | `fastboot --set-active=b`; if needed reflash stock `boot_a.bin` |
| Boot loop / orange state | hold power, enter fastboot, restore `boot_a`/`vbmeta_a` |
| `dtbo` overlay conflict | flash a no-op DTBO image to `dtbo_a`; stock copy is in backup |
| Bad kernel config | rebuild; no partition change needed |
| Suspected preloader damage | stop; do not flash. Use the verified preloader backup only with mtkclient/BROM guidance |
