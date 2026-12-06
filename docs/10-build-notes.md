# Build notes

## Primary build (release path)

`scripts/build-kernel-7.4.sh` uses the clean mainline **Linux 7.4-rc5** tree
(`../linux-7.4-rc5`, or `LINUX_SRC`) and applies:

- `kernel/mt6762-doov-r77.dts`
- `kernel/drivers/panel-doov-r77.c`
- `kernel/mt6765/*` (MT6765 dtsi/headers from the haretic tree)
- `kernel/patches/0001-clk-mt6765-add-pmic-ap.patch`
- `kernel/doov-r77-7.4_defconfig` (minimal console config)

It builds `Image.gz` + `mt6762-doov-r77.dtb`. This is the tree that should be
used for a real release because it contains the complete MT6765 DRM/DSI,
MT6357 gauge, MT6765 PM-domain and CCCI/gen4m support.

## Environment note

The analysis environment used here has very slow GitHub raw/clone bandwidth
(~10-25 KB/s) and the haretic tree is large, so the primary clone may take a
long time. The DTS in this repository was validated by preprocessing it against
the haretic `mt6765.dtsi` + `dtc`; it compiles cleanly (only two pre-existing
unit-address warnings from `mt6765.dtsi`).

## USB-console proof-of-concept (optional, not the release path)

To prove the boot chain without downloading the whole haretic tree, a local
Linux 7.2 tree (with the same MT6765 `mt6765.dtsi`, clock headers and our DTS)
can be used with a reduced config that disables DRM/display. This only tests:

- CPU/PSCI/timer, MT6765 clocks + pinctrl
- UART0 earlycon
- MUSB peripheral gadget (USB ACM/ECM)
- MT6357 pwrap/regulators/RTC/keys
- keypad and TLSC6x touch (I2C0 driver may need the MT6765 compatible)

It does **not** test the R61318 display, PWM backlight, gauge/charging, Wi-Fi,
modem or audio. Do not ship a kernel built this way; use the pinned haretic
tree for the real port.

## Tooling requirements

- `aarch64-linux-gnu-gcc` (GCC 12+)
- `make`, `git`, `flex`, `bison`, `bc`, `dtc`, `cpio`, `gzip`
- `mkbootimg`/`unpack_bootimg` (android-tools)
- `lpunpack`, `simg2img` (android-tools) for `super`
- `debugfs` (e2fsprogs) for `vendor_a`
- a static aarch64 busybox (the initramfs script downloads one from Alpine)

`bc` is easy to miss; `kernel/time/timeconst.bc` needs it. On Arch, extract the
`bc` package to a local prefix and add it to `PATH`.
