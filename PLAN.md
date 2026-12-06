# Plan

> Historical plan.  Current status is in [`README.md`](README.md).

Goal: boot mainline Linux and postmarketOS on the **DOOV R77 (no-camera,
MT6762/MT6765)** and reach a usable keypad-first system.

Each phase has an exit criterion. Phases 0-2 are deliberately conservative:
no irreversible change until a USB console is proven.

## Phase 0 — Stock firmware and live-device analysis (DONE)

- Unpack `boot_a.bin` (Android boot image v2, kernel 4.19.191, DTB field is a
  DTBO image with one 103 847-byte MT6765 base DTB).
- Decompile the DTBO (`dtbo_a.bin`) and the base DTB.
- Extract `vendor_a` from `super.bin` (`lpunpack`), inspect `build.prop`,
  init `.rc` files, firmware, modules, touch/keypad/charger/sensor config.
- Read the live kernel config from `/proc/config.gz` and live hardware from
  ADB (`getprop`, `dumpsys display`, `getevent`, `/sys/bus/i2c`, power_supply).
- Verify bootloader state: LK, `unlocked: yes`, `secure: no`, A/B, fastboot.
- Record checksums of every stock partition in a local checksum manifest (not shipped).

Exit criterion: `docs/01-hardware.md`, `docs/02-partitions-and-boot.md`,
`docs/reference/*`, and a local checksum manifest (not shipped) are complete. **Met.**

## Phase 1 — Reproducible scaffold and build (IN PROGRESS)

- Pin the mainline MT6765 source (`haretic/android-kernel-mt6765-rabbitr1`,
  commit `1df8e096533cedc878d24d4ed4f4d5d077004b8d`, Linux 7.3.6) in
  `sources.lock`.
- Add the board DTS `kernel/mt6762-doov-r77.dts`.
- Add `kernel/doov-r77.config` on top of `rabbit_r1_defconfig`, with all camera
  options off.
- Add the DOOV R77 panel driver (first version: LK handoff, no reset/init).
- Compile `Image.gz` + `mt6762-doov-r77.dtb` and verify the DTB with `dtc`.

Exit criterion: `scripts/build-kernel.sh` produces a kernel and DTB from a
clean checkout; `dtc -I dtb -O dts` round-trips; no camera symbols are enabled.

## Phase 2 — First mainline boot, USB console only (BLOCKED at LK handoff)

- Package `Image.gz` + DTB + a small busybox initramfs as an Android boot
  image v2 (`scripts/mk-bootimg.sh`). Base is now mainline **7.4-rc5** (the
  user-provided tree), with the MT6765 dtsi/header pieces from the haretic
  tree applied as a small patch.
- `fastboot boot` is **not implemented** by this LK; even the stock image
  fails. Test by writing `boot_a` with mtkclient/BROM.
- **`__symbols__` is mandatory** in the boot-image DTB: LK applies `dtbo_a`
  to it and panics at `fdt_bootargs` otherwise. Compile with `dtc -@`.
- The stock `dtbo_a` needs 39 labels that mainline lacks; disabled stubs are
  now in the board DTS. The overlay applies cleanly offline.
- Remaining blocker: LK enters a reboot loop before a kernel console. The
  kernel/DTB were not seen at `0x40080000`/`0x47880000`; suspect LK display
  init/watchdog. Next: UART0, correct pstore address, or a small LK patch.
- Stock `boot_a`/`dtbo_a`/`vbmeta_a` restored; Android boots.
- Bootargs: `earlycon=uart8250,mmio32,0x11002000 console=ttyS0,921600n8
  ignore_loglevel clk_ignore_unused regulator_ignore_unused`.
- USB gadget: ACM serial and ECM/RNDIS networking; initramfs starts a shell.
- Disable the stock DTBO overlay for this test (no-op dtbo) or ensure it does
  not target our mainline phandles.

Exit criterion: `Linux version 7.4.0-rc5 ...` banner and an interactive shell
over USB (`/dev/ttyACM0`). **Not met yet** — blocked at the LK handoff, see
`docs/14-lk-dtb-findings.md`.

## Phase 3 — Storage and rootfs

- Bring up eMMC (`mmc0`) read-only first; then microSD (`mmc1`).
- Preferred rootfs location: **microSD** (keeps Android/userdata intact).
  Alternative: a file-backed ext4 image on `userdata`, or reformat `userdata`
  after a verified backup.
- Build a postmarketOS initramfs and install the rootfs with `pmbootstrap`
  using `pmos/device-doov-r77`.
- Add pstore/ramoops so failed boots leave a log.

Exit criterion: rootfs mounts, `getty`/SSH runs, reboot survives.

## Phase 4 — Display and backlight

- Panel is DSI video mode, 2 lanes, 480×640, R61318/ST7703-class.
- First attempt: **LK handoff** — do not reset the panel, keep the image LK
  left on screen, start `mtk_dsi` at our mode and take over. This is the same
  strategy that made the AGM M7 display usable.
- Second attempt: extract the stock R61318 init sequence from the stock kernel
  LCM driver and implement a proper `drm_panel` driver.
- Backlight: MT6765 display PWM (`pwm@1100e000`) via `pwm-backlight`.
  Panel bias rails are GPIO172 (ENP) / GPIO173 (ENN); reset is GPIO45.
- Enable `simpledrm`/fbcon as a fallback if DSI is not ready.

Exit criterion: stable console/logo on the 480×640 panel, backlight adjustable.

## Phase 5 — Input

- Keypad: mainline `mt6779-keypad` compatible `mediatek,mt6765-keypad`,
  5 logical rows × 9 columns, physical rows GPIO92/91/25/26 and columns
  GPIO93/94/107/108/109; keymap generated from the stock
  `mediatek,kpd-hw-init-map` array.
- PMIC keys: MT6357 `keys` node (power, volume-up); volume-down on GPIO7.
- Touch: `edt-ft5x06` with the FT6x36 layout at I2C0 `0x38`, IRQ GPIO9,
  reset GPIO174, 480×640. Proven on the TLSC6x in the AGM M7 port.
- Reuse the Cat `multitap`/T9 concept for text entry, not the Cat keypad driver.

Exit criterion: all 20 keys + power/volume + touch produce correct evdev
events; a T9/multitap daemon can type text.

## Phase 6 — postmarketOS userspace (keypad-first)

- `pmos/device-doov-r77`: aarch64, mainline kernel, no camera packages.
- Session: Sway with pixman (no mainline PowerVR DRM yet), or the Cat-style
  native Rust shell if it can be made resolution/keypad agnostic.
- 480×640 UI config, on-screen keyboard only when needed, T9 input method.
- No camera apps, no `camerahalserver`, no `cameraserver`, no imgsensor udev
  rules or firmware.
- USB networking + SSH for development; Wi-Fi later.

Exit criterion: boot to a usable keypad UI, make/receive a call only if the
modem phase has succeeded; otherwise document the phone as data/UI-only.

## Phase 7 — Power, charging, audio, sensors

- MT6357 gauge + HL7005 charger (driver from the MT6739 tree, adapted to
  I2C6 `0x6a`).
- AW87391 speaker amp (start from `aw8738`/`aw87390`, verify register map with
  the ACF blob) + MT6357 codec + UCM profile.
- gsensor/ALS on I2C1; vibrator on MT6357 VIBR.
- Suspend/resume via the MT6765 SPM sleep driver.

Exit criterion: battery reporting, charging, speaker/earpiece/mic, screen off
suspend.

## Phase 8 — Connectivity (stretch)

- Wi-Fi/BT MT6631: haretic's `drivers/staging/mtk-connectivity` gen4m port,
  firmware from the stock `vendor` partition. Expect bring-up work; BT may
  remain unsupported (as on the AGM M7).
- Modem MT6765 CCCI: haretic has a staging CCCI driver and the AGM M7 has a
  working data-only MT6739 modem + ModemManager plugin. Calls/SMS are a
  research project, not a first-release feature.
- GPU: vendor PowerVR RGX DDK (`rgx.fw`) on the `img-rogue-mtk` driver; only
  after the display and memory paths are stable. Until then use pixman.

Exit criterion: at least Wi-Fi data; modem data if feasible; no regression to
the no-camera guarantee.

## No-camera invariant (applies to every phase)

The no-camera variant must have:

- no `camera@*` / `imgsensor` / `cci` / `camss` / `seninf` / `mipi_csi2` nodes;
- no `CONFIG_MEDIA_CAMERA_SUPPORT`, `CONFIG_VIDEO_*` sensor, `CONFIG_MTK_CAMSV`,
  `CONFIG_MTK_IMGSENSOR`, `CONFIG_MTK_CAMERA_ISP`, `CONFIG_MTK_CCU`,
  `CONFIG_MTK_FLASHLIGHT`;
- no camera power rails enabled at boot;
- no camera HAL/services/apps in the rootfs;
- a boot-time check that fails the build if any camera symbol is enabled.
