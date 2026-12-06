# postmarketOS rootfs plan

The device package and kernel package are drafts in `pmos/`. The rootfs is not
built yet.

## Recommended layout

Keep Android/DumberOS intact and put postmarketOS on a **microSD card**. This
avoids touching `userdata` and makes recovery trivial (remove the card).

Alternative: a file-backed ext4 image on `userdata` (requires enough free
space and an initramfs loop mount). Last resort: reformat `userdata` after a
verified backup.

## pmbootstrap outline

```bash
git clone https://gitlab.com/postmarketOS/pmbootstrap.git
cd pmbootstrap
./pmbootstrap.py init
# device: doov-r77 (add pmos/device-doov-r77 + linux-postmarketos-doov-r77
#         to the local pmaports checkout)
# kernel: mainline
# UI: sway (pixman), no camera packages

./pmbootstrap.py install --sdcard /dev/sdX   # or --split for boot/root images
```

The device package must:

- use the pinned mainline kernel and `mt6762-doov-r77.dtb`;
- set `deviceinfo_screen_width=480`, height `640`;
- not install `megapixels`, `libcamera`, camera HALs, or camera firmware;
- provide a keypad-first session and a T9/multitap input method;
- start with USB networking/SSH (`172.16.42.1`) and Wi-Fi later.

## Boot image

The R77 LK boots an Android boot image v2 from `boot_a`. `mkbootimg` must use
the stock base/offsets and the DTBO-wrapped DTB (see `02-partitions-and-boot.md`
and `scripts/mk-bootimg.sh`). pmbootstrap's boot-image generation may need a
small device hook; until that exists, package the kernel with
`scripts/mk-bootimg.sh` and flash `boot_a` manually.

## Initramfs

For the first rootfs, use the postmarketOS initramfs with:

- `ext4`, `vfat`, `overlayfs`;
- USB gadget ACM/ECM (same configfs script as the debug initramfs);
- the rootfs UUID on the kernel command line;
- `pmos.debug-shell` as a fallback.

The debug initramfs in `scripts/mk-initramfs-debug.sh` is the reference for
the USB gadget setup.

## No-camera userspace check

After install:

```bash
ls /dev/video* 2>/dev/null        # must be empty
ps aux | grep -i camera           # must show nothing
apk info | grep -Ei 'camera|megapixels|libcamera'  # must be empty
```

If any of these fails, the rootfs is not no-camera-clean.

## 2026-12-05 status — eMMC storage enabled

The mainline kernel now has:

- `CONFIG_MMC=y`, `CONFIG_MMC_BLOCK=y`, `CONFIG_MMC_MTK=y` (mtk-sd driver
  matching `mediatek,mt8183-mmc`), `CONFIG_EXT4_FS=y`;
- `&mmc0` (eMMC, 8-bit, non-removable) and `&mmc1` (microSD) set to `okay`
  in `kernel/mt6762-doov-r77.dts`;
- `CONFIG_EFI_PARTITION=y` so GPT `PARTUUID=` works.

### Rootfs on `userdata` (chosen path)

The stock GPT has a large `userdata` partition
(`f60b92b4-0e2f-91b6-fb4a-2d0b643bab4b`, ~24 GiB).  Write a prebuilt
aarch64 ext4 rootfs there with mtkclient and boot it with:

```
root=PARTUUID=f60b92b4-0e2f-91b6-fb4a-2d0b643bab4b rootfstype=ext4 rootwait
```

`boot_a`, `lk_a`, `dtbo_a`, `vbmeta_a` stay untouched, so recovery is the
same BROM flow as before.

### Rootfs image

1. Fetch the Alpine aarch64 minirootfs into a loop-mounted ext4 image
   (`scripts/mk-pmos-rootfs.sh`), add `postmarketos-base` from the pmOS repo
   if available, otherwise a minimal Alpine + our console/keypad support.
2. Install the T9 keypad daemon and a `getty` on `tty1` so the phone is
   usable without USB.
3. Optional USB networking (`172.16.42.1`) for ssh.
4. Write to `userdata` with
   `mtkclient w userdata rootfs.img` (or `w userdata` with the sparse image).

### microSD alternative

Insert a card; it appears as `/dev/mmcblk1`.  Write the same image to
`/dev/mmcblk1` and set `root=/dev/mmcblk1p1` / `rootwait`.

### Once it boots

- `cat /proc/partitions`, `lsblk` to confirm the eMMC and partitions;
- mount `userdata` read/write to confirm ext4;
- then iterate on the userspace (OpenRC, keypad session, no-camera check).

## 2026-12-05 — first userspace rootfs (Alpine, RAM-backed)

`scripts/mk-pmos-initramfs.sh` builds a real Alpine aarch64 userspace from the
official minirootfs and packs it as the boot ramdisk.  It fits the 32 MiB
`boot_a` partition (rootfs ~3.9 MiB gz, image ~14 MiB total):

```
sh scripts/mk-pmos-initramfs.sh
RAMDISK=out/rootfs-alpine.cpio.gz ./scripts/mk-bootimg.sh
```

`/init` mounts proc/sys/dev, brings up the USB ACM gadget (`1d6b:0104`, same
as the debug image), starts a shell on `tty1` (screen/keypad) and a
respawning shell on `ttyGS0` (USB), then keeps PID1 alive.  This gives `apk`,
musl libc, busybox, vi, etc. on the phone.

It is RAM-backed because the persistent path (eMMC `userdata`) is blocked:

- the MT6357 **pwrap fails to probe with -ENOENT**, so regulators/RTC/charger
  are missing (clock-ID mismatch or the PMIC_AP gate not registering);
- enabling `&mmc0` made the kernel freeze; `msdc_init_hw()` uses
  `readl_poll_timeout_atomic(..., timeout=0)` (spin forever) for the
  controller reset, so an unclocked MSDC hangs the CPU with IRQs off.
  `scripts/build-kernel-7.4.sh` now bounds those polls (10 ms x 100 ms) so a
  bad clock fails the probe instead of freezing the phone.

Next for persistence: fix pwrap/MT6357 (regulators) and the MSDC source
clock, then mount `userdata` (`PARTUUID=f60b92b4-…`) and pivot to it.

## 2026-12-06 — persistent ext4 rootfs on `userdata`

The eMMC now works (pwrap reset optional, PMIC IRQ non-fatal, mtk-sd
pinctrl optional, fixed VEMC/VIO18 regulators, bounded msdc polls).

Build a populated ext4 image without mounting (no root needed):

```
sh scripts/mk-pmos-initramfs.sh            # out/rootfs-alpine (Alpine + /init,/menu)
truncate -s 1G out/rootfs.ext4
mkfs.ext4 -q -F -L doov-root -d out/rootfs-alpine out/rootfs.ext4
```

Write it to the stock `userdata` partition with mtkclient (preloader mode):

```
mtk.py --preloader out/preloader-r77.bin w userdata out/rootfs.ext4
```

Boot it by changing the boot-image cmdline to:

```
root=PARTUUID=f60b92b4-0e2f-91b6-fb4a-2d0b643bab4b rootfstype=ext4 rootwait rw init=/init
```

and using a **zero-length ramdisk** (`RAMDISK=out/empty-ramdisk`) so the
kernel does not treat the boot ramdisk as the rootfs and mounts the eMMC
partition instead.  `init=/init` runs the on-screen numeric menu from the
ext4 root (the same Alpine `/init`).

The stock `boot_a`/`lk_a`/`dtbo_a`/`vbmeta_a` remain untouched; `userdata`
is the only stock partition overwritten (Android user data is not needed for
this port).  Recovery is still the BROM flow.

### Persistent boot caveat (2026-12-06)

The ext4 image is on `userdata` and mounts by label, but reading the rootfs
files (larger MSDC transfers) freezes the CPU.  The mtk-sd driver still
needs the MT6765 pad-tune/`register_setting`/HS timing from the vendor
driver before the root can live on eMMC.  Until then the stable image is
the RAM Alpine menu (`RAMDISK=out/rootfs-alpine.cpio.gz`).
