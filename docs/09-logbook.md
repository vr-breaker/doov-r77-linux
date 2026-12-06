# Logbook

## 2026-12-02 — initial analysis and scaffold

- Identified the device from the backup and live ADB:
  - `boot_a.bin` = Android boot image v2, kernel 4.19.191, DTB field is a
    DTBO image with one 103 847-byte MT6765 base DTB.
  - `dtbo_a.bin` = one 40 499-byte overlay, 65 fragments, board wiring.
  - `super.bin` = product_a/system_a/system_b/vendor_a; extracted `vendor_a`
    (ext4, 376 MiB) with `lpunpack`.
  - Live props: `ro.board.platform=mt6765`, `ro.hardware=mt6762`,
    `ro.product.board=mt6762_l283c_r777a_new`, 3 GB RAM.
  - Bootloader: LK, unlocked, `secure: no`, A/B, fastboot.
- Hardware map:
  - panel `l283_r61318_dsi_vdo_qhd640960`, 480×640 visible, DSI video, 2 lanes,
    reset GPIO45, bias GPIO172/173, PWM backlight.
  - touch TLSC6x at I2C0 0x38 (FT6x36), IRQ GPIO9, reset GPIO174.
  - keypad MTK KPD 4×5 physical / 8×9 logical, decoded keymap.
  - PMIC MT6357, charger HL7005 at I2C6 0x6a, amp AW87391 at I2C3 0x34,
    Wi-Fi/BT MT6631, cameras absent.
- Selected `haretic/android-kernel-mt6765-rabbitr1` (Linux 7.3.6) as the
  mainline base; `itsvic-dev/linux-mt6739` + `nixos-agm-m7` as the keypad-phone
  bring-up reference.
- Wrote the board DTS draft, no-camera config fragment, panel driver draft,
  build/package/analysis scripts, and pmOS device-package draft.
- Started the first kernel build; see `out/build.log`.

Open items: fix any DTS/config build errors, produce `Image.gz` + DTB, build the
debug initramfs, then try `fastboot boot` (USB console gate).

## 2026-12-02 — DTS validation and USB-console PoC

- Preprocessed `kernel/mt6762-doov-r77.dts` against the haretic
  `mt6765.dtsi` + `dtc`: **compiles cleanly** (only two pre-existing
  unit-address warnings from the SoC dtsi).
- Fixed the keymap after checking the real Linux keycodes: the stock map's
  `0xe7` is `KEY_SEND` (call) and `0xe3` is `KEY_SWITCHVIDEOMODE` (end/hangup),
  not the reverse.
- Corrected the SD/MMC1 pin group to the MT6765 `MSDC1_*` pins
  (GPIO29-34), not the audio pins GPIO134-139.
- Started a proof-of-concept USB-console build against the local Linux 7.2
  tree (with haretic `mt6765.dtsi`/clock headers) because GitHub clone
  bandwidth in this environment is ~10-25 KB/s and the haretic tree is large.
  This PoC intentionally has DRM/display off; it only tests USB serial/ECM.
- The pinned haretic 7.3.6 build remains the release path.


## 2026-12-05 — first RAM-boot test and recovery

- DTS compiled inside a real kernel build; built `Image.gz` + DTB with the
  local 7.2 USB-console PoC config (DRM/display off).
- Packaged a v2 boot image with a DTBO-wrapped DTB (27 MB) and a busybox
  initramfs (USB ACM/ECM).
- Flashed a no-op `dtbo_a` and ran `fastboot boot`; the phone sent the image,
  then re-enumerated as MTK preloader/ACM and never produced a console.
  The no-op DTBO also broke the stock Android boot (vibrate, no image).
- Restored the stock backup; Android boots again. `boot_a` was never flashed.
- Lessons:
  - do not replace `dtbo_a` before a RAM boot works;
  - the R77 BROM combo is the two top soft keys (Menu + Back), not
    green Call + red End (that powers the phone on);
  - test v2-flat-DTB, v2-DTBO, and v0-appended-DTB images with the stock
    `dtbo_a` first.

## 2026-12-05 — boot image offset bug, fastboot boot unsupported, minimal retry

- Found a real bug in the first boot image: `--kernel_offset` was `0x8000`
  (load 0x40008000), while the stock header loads the kernel at **0x40080000**
  (`--kernel_offset 0x00080000`). Fixed in `scripts/mk-bootimg.sh`.
- Confirmed `fastboot boot` is **not usable** on this LK: even the stock
  `boot_a.bin` returns `Booting FAILED (Status read failed (No such device))`
  and the phone reboots to Android. RAM boot is not an option; testing must
  flash a slot.
- Flashed the corrected 27 MB v2 image to `boot_a`; it failed to boot and the
  phone showed MTK preloader. Restored the stock backup with mtkclient.
- New test strategy: keep stock `boot_a`/`dtbo_a`, flash mainline to `boot_b`,
  `fastboot --set-active=b`; if it fails, switch back to slot a. This keeps the
  daily-boot slot intact.
- Rebuilt a **minimal** USB-console kernel (no DRM/net/MMC/sound/modules,
  ~2.1k config symbols) and an ACM-only initramfs to reduce variables.

## 2026-12-05 — valid vs zero-entry DTBO

- The "no-op" DTBO used earlier has **entry_count = 0**. MTK LK may reject a
  DTBO with no entries, which would explain why the phone dropped to preloader
  before the kernel even ran.
- Built a valid one-fragment overlay (`target-path = "/"`, adds a harmless
  `doov,mainline-noop` property). Use this instead of the zero-entry image.
- Next test: boot_b + this valid overlay DTBO, active slot b, minimal 7.4
  kernel with mainline clock driver plus a `CLK_IFR_PMIC_AP` gate.

## 2026-12-05 — vbmeta is the next suspect

- Both the zero-entry and the valid one-fragment DTBO failed the same way:
  the phone stopped at MTK `0e8d:0003` before any kernel console.
- The likely cause is **AVB/vbmeta**: `boot_b` was replaced but `vbmeta_b`
  still contains the stock boot hash. LK can drop to BROM/preloader when the
  boot image does not match its vbmeta, even with an unlocked bootloader.
- Next test: flash `boot_b` + `dtbo_b` (valid overlay) + an **empty vbmeta_b**
  made with `avbtool make_vbmeta_image --flags 3` (verity and verification
  disabled). Keep stock `vbmeta_a`/`boot_a` untouched.


## 2026-12-05 — LK DTB handoff decoded

- `expdb` shows LK uses its own `lk_main_dtb` (display/charger) and a separate
  boot-image DTB at `0x47880000` for the kernel.
- First failures were LK panicking because the boot DTB lacked `__symbols__`:
  `ufdt_overlay_do_fixups(): No node __symbols__ in main dtb`,
  `boot image dtb_overlay fail`, `ASSERT ... fdt_bootargs`.
- Rebuilt the DTB with `DTC_FLAGS_... := -@`; the panic disappeared.
- Stock `dtbo_a` references 39 labels absent from mainline; added labels and
  disabled stubs. The stock overlay now applies successfully offline with
  `fdtoverlay` and preserves mainline nodes.
- Still no kernel console/UART: after overlay success the phone enters a
  reboot loop, and the kernel/DTB were not observed at their load addresses.
- Added a `ramoops` node at LK's reported `0x47c90000`; reading that region
  after failure returned ARM code, so the pstore base is not directly usable.
- Restored stock `lk_a`/`boot_a`/`dtbo_a`/`vbmeta_a`; Android boots.
- Next: UART0, correct pstore/mrdump address, or a small LK patch to skip
  display init; U-Boot second stage is the cleaner long-term option.

## 2026-12-05 (later) — LK abort root cause: missing SCP node

- Verified LK really decompresses the mainline kernel: `0x40080000` holds our
  exact arm64 `Image` (`4d5a40fa 27ac4e14 ...`).
- The kernel's first-instruction marker at `0x47a00000` was never written, so
  LK was aborting before the jump.
- The preloader persists the previous boot's preloader+LK log into `expdb`.
  Reading it showed the real abort:
  `[SCP] platform_fdt_scp: getting node from dtb fails` then
  `panic ... ASSERT at (app/mt_boot/mt_boot.c:997): 0`.
- Added the stock `scp@10500000` node (`mediatek,scp`) to the board DTS.  The
  mainline SCP driver does not match this compatible, so it stays inert.
- Tooling learned: `fastboot oem dump_pllk_log` dumps the live log store;
  `mtk da peek/poke` read/write physical RAM via BROM; DRAM decays across a
  full power-off, so read while the phone is still powered (reboot loop).

## 2026-12-05 (evening) — mainline kernel boots

- Root cause of the LK `mt_boot.c:1079` `ASSERT(0)`: LK writes
  `imix_r.val` under `/soc`, then sets `atag,imix_r` on `/chosen` using a
  stale offset.  `/chosen` came after `/soc` in the mainline DTB.  Moving
  `chosen` ahead of the SoC include fixed the handoff.
- Also renamed `memory@40000000` to `/memory` to match the vendor DTB.
- Implemented a persistent in-RAM console (`0x47a01000`, magic `MCN1`) and a
  head.S entry marker (`0x47a00000`), readable via BROM.
- Confirmed: LK loads/decompresses our Image, jumps, and the kernel prints
  `Linux version 7.4.0-rc5` from the in-RAM console.
- First kernel hang: RCU stall after `clocksource: Switched`; the GIC node
  had a self-referential `interrupt-parent` (of_irq_init cycle).  Removed it.

## 2026-12-05 (night) — mainline userspace + ACM shell

- Fixed the LK `ASSERT(0)` by putting `/chosen` before `/soc` in the DTB
  (LK caches the chosen offset while writing `imix_r.val`).
- Kernel reaches `Run /init`; enabled `CONFIG_MUSB_PIO_ONLY` so MUSB provides
  a UDC; initramfs binds a CDC-ACM gadget and the host gets
  `/dev/ttyACM0` with a `~ #` shell.
- PID 1 now stays alive in a respawn loop; initramfs logs to `/dev/kmsg`.
- The phone still resets ~8-10 s after boot without a Linux panic, likely
  the ATF/RGU boot watchdog. Next: ATF WDT SMC/disable, keypad IRQ, SMP,
  display.

## 2026-12-05 (late) — USB enumeration is real, but data path wedges

Host journal proves the kernel boots and the ACM gadget enumerates
(`1d6b:0104` and `cdc_acm ... ttyACM0` appear on the host, repeatedly).
The preloader's own CDC interface also creates `ttyACM0` and spams `READY`,
so a capture must check the USB idVendor, not just the tty node.

Observed failure mode with the plain mainline MUSB driver:

- enumeration sometimes succeeds and `/dev/ttyACM0` appears (group becomes
  `uucp` after udev runs, ~1 s);
- immediately after opening the tty, host control/bulk transfers time out
  (`error -110`), then `error -71`, then the phone stops answering;
- with `nosmp` there is no other CPU to run the RCU-stall detector, and the
  WDT was disabled, so the box stays enumerated but wedged forever;
- on other boots the same image enumerate cleanly and the busybox `~ #`
  prompt appears.

`drivers/usb/musb/mediatek.c` is the generic MT2701/MT7623 glue.  Its FIFO
table actually fits an 8 KiB MUSB RAM (`ram_bits = 11` => `1 << 13` bytes),
so the FIFO table itself is not obviously wrong.  The wedge looks like a PIO
path / IRQ problem, not a descriptor bug.

Because a wedged CPU0 cannot log anything, the next step is to stop depending
on USB for the console.

## 2026-12-05 (late) — direct fbcon over LK's scanout buffer

`simplefb` did not take over the panel (LK logo stayed) even though the
kernel booted.  To avoid the simplefb/aperture heuristics entirely, a small
driver was added:

- `kernel/doov_fb.c` (`compatible = "doov,r77-framebuffer"`) ioremaps LK's
  live DSI buffer at `0x7efe0000` (480x640, stride 1920, a8r8g8b8),
  builds an `fb_info` with `FB_DEFAULT_IOMEM_OPS`, and calls
  `register_framebuffer()`;
- `CONFIG_FB` + `CONFIG_FRAMEBUFFER_CONSOLE` + 8x16 font are enabled;
  `CONFIG_FB_SIMPLE` is present only to select the cfb/fb_io helpers and has
  no node to bind to;
- the board DTS reserves `0x7efe0000` and describes the framebuffer.

This should replace the LK logo with fbcon text and give an on-screen kernel
log + console that survives the USB issue.

## 2026-12-05 (final) — display console + keypad working

Mainline 7.4 now boots to a **stable** system (no watchdog resets) with a
readable on-screen console and a working keypad driver.

Live `dmesg` proof:

```
input: mt6779-keypad as /devices/platform/soc/10010000.keyboard/input/input0
Console: switching to colour frame buffer device 60x40
doov-fb: fb0 480x640 32bpp stride 1920 at 0x7efe0000
DOOV: TOPRGU before pet mode=0x7d ... after disable mode=0x7c
PM: genpd: Not disabling unused power domains
```

What made it work, after several wrong turns:

1. **Framebuffer geometry**: the live LK log (`show_logo_common`,
   `i=639 j=479`) and the 0x12c000 logo buffer show the scanout is
   **480x640 ARGB8888, stride 1920** — not 640x960. The wrong stride was
   what sheared the fbcon text.
2. **Do not add a framebuffer reserved-memory node**: LK already injects
   `/reserved-memory/mblock-14-framebuffer` at 0x7efe0000 (0x420000).
   Adding a second `framebuffer@7efe0000` stopped LK/kernel boot entirely
   (endless preloader loop). Only the root `framebuffer` node is needed.
3. **`pd_ignore_unused`** is required: without it genpd powers off the DISP
   domain and the panel freezes on the LK logo. `clk_ignore_unused` +
   `regulator_ignore_unused` were already present.
4. `kernel/doov_fb.c` registers the fb from a `late_initcall` (no platform
   bus dependency) and fbcon takes over tty0.
5. **Keypad**: the mainline CIRQ driver has no MT6765 support, so routing
   the keypad through `&cirq` made `of_irq_init` fail and every keypad IRQ
   was rejected. Use the vendor's plain GIC SPI 180; the driver then binds
   and IRQ 180 fires on key presses.
6. The keypad is a 4x5 **numeric** pad. The OK/centre key is mapped to
   `KEY_ENTER`; add a T9 multi-tap daemon if letters are wanted.

The earlier "USB wedge" and reset loop were caused by the broken fb images
(extra reserved-memory node / wrong geometry / premature ACM writes), not by
an MUSB IRQ storm. With the correct image the ACM shell is responsive and
`/proc/interrupts` shows healthy MUSB counts.

Remaining: T9 text input, big-cluster SMP (MCUPM/SPM), pmOS rootfs.

## 2026-12-05 — SMP blocked in PSCI CPU_ON / SPM firmware

Booting with `nosmp` removed (or `maxcpus=4`) reboot-loops before the
console; the display/WDT only come up with `maxcpus=1`. A screen-only
hot-plug test (initramfs writes progress to tty1) showed it freezes at:

```
===== DOOV SMP TEST =====
online before: 0
--- online cpu1 ---
```

i.e. **CPU1 (same little cluster) hangs**, not just the big cluster. The
`echo 1 > /sys/.../cpu1/online` never returns, so the PSCI `CPU_ON` SMC is
not coming back from the ATF.

Why this is not a DT knob:

- all CPU nodes already use `enable-method = "psci"` and the stock DT does
  the same (plus `operating-points-v2` and 7 idle states per CPU);
- `drivers/soc/mediatek/` in 7.4 has **no SSPM / SPM / MCUPM driver**, and
  `find drivers -iname '*sspm*'` is empty; `mtk-pm-domains` only covers
  SCPSYS leaf domains (MD1/CONN/DISP/...), not CPU/cluster power;
- the stock vendor kernel contains a full `sspm@10440000` driver and the
  firmware partitions `spmfw_a`/`scp_a`/`sspm_a` exist.  On MT6765 the
  secondary-CPU/cluster power sequencing goes through that SPM/SSPM
  firmware, which mainline never initialises.

So SMP needs a port of the MT6765 SPM/SSPM (MCUPM) power-management
interface, not a device-tree change.  Deferred; the device is usable on one
CPU (`maxcpus=1`) with display console + keypad.

## 2026-12-05 — Alpine/pmOS-style rootfs boots to userspace

`scripts/mk-pmos-initramfs.sh` builds the official Alpine aarch64 minirootfs
as the boot ramdisk (~3.9 MiB gz, image ~14 MiB, fits 32 MiB `boot_a`).
With `RAMDISK=out/rootfs-alpine.cpio.gz ./scripts/mk-bootimg.sh` the phone
boots to `/init`; the instrumented init prints:

```
DOOV Alpine: A0 start
DOOV Alpine: A1 mounts regs=…
DOOV Alpine: A2 tty1 shell up
DOOV Alpine: G gadget udc=musb-hdrc.3.auto
```

so the Alpine userspace (`apk`, musl, busybox) is running and the ACM gadget
binds.  The gadget setup was moved to a background subshell so a UDC bind
cannot block the screen console.

Remaining rootfs blockers:

1. **USB ACM data wedge.** Once the host opens `/dev/ttyACM0` and writes,
   the MUSB host→device path blocks (the same intermittent issue seen with
   the debug shell); reads then return nothing and the open itself can
   block.  The display console is the reliable channel.
2. **eMMC/persistence.** `&mmc0` gives "wait for supplier" until the MT6357
   regulators exist; the pwrap previously failed `-ENOENT`.  The pwrap "spi"
   clock was corrected to the fixed `clk26m` (stock wiring) — needs a clean
   boot to confirm the MT6357 now probes.  `msdc` polls are bounded so a bad
   clock fails the probe instead of hanging the CPU.
3. **SMP** still blocked in the PSCI `CPU_ON` SMC (SPM/SSPM firmware).

The Alpine init is instrumented and RAM-backed; the next step is confirming
pwrap success and then `mmcblk0`/`userdata`.

## 2026-12-05 — Alpine rootfs usable on-screen (no USB)

The MUSB host→device data path hard-locks the CPU (even the UDC/ttyGS0 open
triggers it), so the rootfs is now **USB-free**: `/init` starts a numeric
action menu on `tty1` and does not create the gadget at all.  Confirmed on
hardware: the menu renders, the centre key = Enter, and the phone stays
responsive.  Menu actions: uname, filtered dmesg (pwrap/mmc/clk),
/proc/partitions, /proc/interrupts, regulator list, shell (digits), reboot,
poweroff.

This is the first usable postmarketOS-style userspace on the R77: Alpine
aarch64 (apk/musl/busybox) in the boot ramdisk, console on the DSI panel,
input from the 4x5 keypad.

## 2026-12-06 — eMMC works on mainline

The MMC stack now probes and reads the eMMC. Menu 3 (`/proc/partitions` +
`ls /dev/mmcblk*`) shows `mmcblk0` and the GPT partitions.

Fixes needed, in order:

1. pwrap `-ENOENT`: `pwrap_mt6765` has `PWRAP_CAP_RESET`, but the stock DT
   has no `resets` for the pwrap.  Made the reset optional (LK configured
   it) — `mtk-pmic-wrap.c`.
2. MT6357 MFD failed `request_irq(158) -> -EINVAL`.  The PMIC parent EINT is
   not usable here; made the PMIC IRQ non-fatal (`mt6358-irq.c`) so the MFD
   and regulators can register.
3. `mtk-msdc ... cannot find pinctrl default`: the MT6765 pinctrl state
   lookup fails; LK already muxed the eMMC pins, so made pinctrl optional
   (`mtk-sd.c`).
4. `mtk-msdc ... no support for cards volts`: with no vmmc/vqmmc the host
   advertised no OCR.  Added always-on `regulator-fixed` VEMC (3.3 V) and
   VIO18 (1.8 V) and referenced them from `&mmc0`.
5. `msdc_init_hw` unbounded reset poll (timeout=0) could hard-lock the CPU;
   bounded to 10 ms x 100 ms in `mtk-sd.c`.

Next: put an ext4 rootfs on the `userdata` partition
(`f60b92b4-0e2f-91b6-fb4a-2d0b643bab4b`) and boot it persistently.

## 2026-12-06 — persistent ext4 on userdata: mounts, data path unstable

A 1 GiB ext4 image (`mkfs.ext4 -d out/rootfs-alpine`, label `doov-root`)
was written to the stock `userdata` partition (GPT start sector 0xaf4000,
`mtkclient w userdata`).  The switch_root initramfs
(`scripts/mk-switch-initramfs.sh`) waits for the async eMMC scan, mounts the
root by **filesystem label** (`mount -t ext4 LABEL=doov-root`) and
`switch_root`s to its `/init`.

Observed:

- `DOOV: switch_root by LABEL` is reached — the ext4 superblock and inodes
  are readable at the bootloader/default timing;
- then the boot freezes while the kernel reads/executes the rootfs files
  (larger MSDC data transfers).  Dropping `&mmc0` to 26 MHz (no HS) made it
  freeze even earlier, so this is not just clock rate — the mtk-sd
  **data/DMA path** needs the vendor pad-tune / `register_setting` /
  HS200 timing work before a rootfs can live on eMMC.

Stable deliverable kept on `boot_a`: the **RAM-backed Alpine menu** image
(`RAMDISK=out/rootfs-alpine.cpio.gz`), which boots, shows the on-screen
menu, the keypad works, and eMMC partitions are listable.

## 2026-12-06 — USB EP0 log channel: works, then MUSB hard-locks

Goal: read `dmesg` from the host over USB.  Added a zero-endpoint vendor
function (`doovlog`) serving the console ring over EP0, plus
`scripts/usb-dmesg.py`, and kept the Apple-like composite with an optional
ACM function.  The device enumerates as `0e8d:201d`; one fetch returned
4928 bytes of the real kernel log, proving the protocol and ring.

The controller then hard-locks after a few control transactions, usually
while the host reads the config/string descriptors.  Tried, without effect:
4096-byte EP0 chunks, full-speed (`maximum_speed`), MUSB runtime-PM forbid,
a bounded `SVDRXPKTRDY` wait, and the vendor `u2_phy_data@1ac` eFuse
calibration (`nvmem-cells = <&u2_phy_data>`, `nvmem-cell-names = "intr"`).
The host sees `-110`/`-71` and port power-cycles.  Needs the vendor
MUSB/PHY programming; USB is not usable as a log channel yet.

eMMC fallback: a menu action wrote `dmesg` to raw `userdata` at +1 MiB, but
the MSDC data path froze before the first block hit flash (the sector reads
back as zeros).  mtkclient partition read/write still works; `da peek` of
DRAM does not handshake.

## 2026-12-06 — vendor MT6765 USB port: still wedges at config

Fetched the ALPS MT6761/6763/6765 GPL tree and ported the vendor USB
pieces: PHY power-on/recover + HS slew calibration + eFuse INTR_CAL
(`kernel/musb-mt6765-phy.c`), the PERICFG USB-IP reset, the USB top mux
parent (UNIVPLL3_D4), and the vendor EP0 wait (500 ms, no FIFO flush).
Still hard-locks at the config-descriptor control transfer, at attach and
on hotplug after a clean boot.  The phone works fine with USB absent.
Next candidates: vendor MUSB FIFO table/double-buffer and num_eps=16,
VBUS/extcon, or a full vendor MUSB-core port.

## 2026-12-06 — USB: DMA IRQ storm fixed; still wedges at SET_ADDRESS

Fixed a genuine glue bug (PIO-only build unmasked the HSDMA level IRQ
whose handler was compiled out) and forced the UDC pull-up via
`soft_connect`.  The phone no longer freezes merely by attaching, but
enumeration still fails at SET_ADDRESS at both FS and HS and then locks
the CPU.  The remaining difference is the 4.9 vs 7.4 MUSB core itself.
Vendor sequences already ported: PHY power/recover/slew/eFuse, PERICFG
reset, clock parent, EP0 wait.  A full vendor core port is the next
option but is a large multi-day task.
