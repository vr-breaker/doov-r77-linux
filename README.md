# DOOV R77 (no-camera) — mainline Linux port

Bring-up of mainline Linux on the **DOOV R77** keypad phone (MediaTek
MT6762V/CB, MT6765 platform), keeping the stock bootloader and a strict
no-camera configuration.

> **Status: early bring-up.** Linux 7.4-rc5 boots through the stock LK to an
> on-screen Alpine (postmarketOS-style) menu. The display console and keypad
> work and the eMMC is detected. USB gadget, SMP and the PMIC IRQ are still
> blocked. See [Status](#status).

## Hardware

| | |
| :--- | :--- |
| SoC | MediaTek MT6762V/CB (MT6765 platform), 8× Cortex-A53 |
| RAM / storage | 3 GB / 32 GB eMMC (GPT, A/B) |
| Display | 480×640 DSI (R61318), initialised by LK |
| Input | 4×5 numeric keypad (MTK KPD) + Telink TLSC6x touch (I2C0 `0x38`, `edt-ft5x06`) |
| PMIC / charger | MT6357 / HL7005 |
| Audio | AW87391 speaker amplifier |
| Connectivity | MT6631 Wi-Fi/BT (not enabled) |
| Cameras | **none** — no camera drivers, nodes or userspace |

## Status

| Area | State |
| :--- | :--- |
| Kernel entry / LK handoff | works (DTB must carry `__symbols__`, `/chosen` before `/soc`) |
| On-screen console (fbcon) | works — 480×640 ARGB8888 on LK's DSI buffer |
| Keypad | works — `mt6779-keypad`, direct GIC SPI 180 |
| Touch | TLSC6x panel, `edt-ft5x06` built and enabled in the DT (I2C0 `0x38`, IRQ GPIO9); menu is currently keypad-driven |
| Watchdog | disarmed (`TOPRGU` mode 0x7d → 0x7c) |
| Userspace | Alpine aarch64 RAM root with a numeric on-screen menu |
| eMMC | detected; `mmcblk0` and the GPT partitions are visible |
| Persistent rootfs | ext4 on `userdata` mounts, but large MSDC reads freeze |
| USB | gadget enumerates; the controller wedges at EP0/`SET_ADDRESS` |
| SMP | blocked in the PSCI `CPU_ON` SMC (needs SPM/SSPM firmware) |
| PMIC | pwrap probes; parent IRQ unusable; regulators modelled as fixed rails |
| Camera | disabled everywhere (no-camera variant) |

The USB work, including the vendor PHY/IP/clock/EP0 ports and the
`doovlog` EP0 log function, is documented in
[`docs/15-usb-console.md`](docs/15-usb-console.md).
The chronological record is in [`docs/09-logbook.md`](docs/09-logbook.md).

## Repository layout

| Path | Contents |
| :--- | :--- |
| `kernel/` | board DTS, MT6765 dtsi/headers, small drivers, defconfig, patches |
| `scripts/` | reproducible kernel/DTB build, boot-image and initramfs builders, host tools |
| `docs/` | hardware, boot, display, input, no-camera, recovery, logbook |
| `pmos/` | postmarketOS device package and APKBUILD |
| `sources.lock` | pinned upstream revisions |

The stock firmware backup, `hwparam.json` (radio calibration) and build
artifacts are **not** part of this repository. Keep your own private
`backup/` next to the checkout (it is gitignored).

## Requirements

- `aarch64-linux-gnu-` GCC toolchain, `make`, `bc`, `dtc`
- `mkbootimg`/`unpack_bootimg` from `android-tools`
- Python 3
- A clean Linux **7.4-rc5** tree at `../linux-7.4-rc5`
  (override with `LINUX_REPO=` or `LINUX_SRC=`)
- `mtkclient` for BROM flashing (not bundled)

## Build

```bash
# mainline kernel + DTB (also applies the MT6765/board pieces)
./scripts/build-kernel-7.4.sh

# Alpine (postmarketOS-style) RAM rootfs with the on-screen menu
sh scripts/mk-pmos-initramfs.sh

# Android boot image v2 with the DTB in the DTBO-wrapped "dtb" field
RAMDISK=out/rootfs-alpine.cpio.gz ./scripts/mk-bootimg.sh
```

The result is `out/boot-doov-r77.img`.

## Flashing and recovery

**Read [`docs/13-recovery.md`](docs/13-recovery.md) first.** The rules that
keep the phone recoverable:

- **Never flash the preloader.**
- Keep the stock `lk_a`, `boot_b`, `dtbo_a`, `vbmeta_a` untouched.
- Flash only `boot_a`; use the A/B slot as the recovery path.
- BROM/preloader mode: hold **both top soft keys** while connecting/powering.
- To recover, power off and restore the stock `boot_a` from your private
  backup (`backup/r77afterclean/`) with `mtkclient` or fastboot.

The build scripts do **not** flash anything.

## No-camera invariant

This port is for the no-camera variant. Do not enable camera kernel
symbols, device-tree nodes, ISP/imgsensor drivers, or userspace camera
services. `scripts/build-kernel-7.4.sh` refuses to finish if camera config
symbols are present. See [`docs/07-no-camera.md`](docs/07-no-camera.md).

## Documentation

Start at [`docs/00-INDEX.md`](docs/00-INDEX.md). Key documents:

- [`docs/01-hardware.md`](docs/01-hardware.md) — measured hardware
- [`docs/02-partitions-and-boot.md`](docs/02-partitions-and-boot.md) — boot image and GPT
- [`docs/05-display.md`](docs/05-display.md) / [`docs/06-input.md`](docs/06-input.md)
- [`docs/09-logbook.md`](docs/09-logbook.md) — full bring-up history
- [`docs/15-usb-console.md`](docs/15-usb-console.md) — USB EP0 log work
- [`docs/13-recovery.md`](docs/13-recovery.md) — recovery

## License and credits

Documentation is CC BY-SA 4.0; scripts and kernel code are GPL-2.0-only
(matching the kernel they target); `pmos/` follows its upstream licenses.
The stock DT/config extracts remain under their original licenses. See
[`LICENSE`](LICENSE), [`COPYING`](COPYING) (GPL-2.0) and [`CREDITS.md`](CREDITS.md).
