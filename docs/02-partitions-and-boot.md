# Partitions and boot

## Bootloader

Measured with `fastboot getvar all`:

```
product: mt6762_l283c_r777a_new
kernel: lk
unlocked: yes
secure: no
current-slot: a
slot-count: 2
slot-successful:a: yes
slot-unbootable:a: no
version-bootloader: mt6762_l283c_r777a_new-acdb4fddb0d-2025
version-baseband: MOLY.LR12A.R3.MP.V241.4
max-download-size: 0x8000000 (128 MiB)
```

The bootloader is **not** a Qualcomm aboot and does **not** support `lk2nd`.
It boots a normal Android boot image from `boot_a`/`boot_b` and applies the
`dtbo_a`/`dtbo_b` overlay. `fastboot flashing get_unlock_ability` returns
`16777216`; the device is already unlocked.

## Partition map

The device is A/B with a dynamic `super`. Important partitions (from fastboot and
`/dev/block/by-name`):

| Partition | Size | Notes |
| :--- | ---: | :--- |
| `preloader_a` / `preloader_b` | 0x40000 (256 KiB) | **never flash** |
| `lk_a` / `lk_b` | 0x100000 (1 MiB) | stock LK |
| `boot_a` / `boot_b` | 0x2000000 (32 MiB) | Android boot image v2 |
| `init_boot_a` / `_b` | 0x800000 (8 MiB) | Android 13 init_boot (stock 12 uses boot ramdisk) |
| `vendor_boot_a` / `_b` | 0x4000000 (64 MiB) | vendor boot |
| `dtbo_a` / `dtbo_b` | 0x800000 (8 MiB) | one overlay DTB |
| `super` | 0x128a00000 (4.97 GiB) | product/system/vendor |
| `userdata` | 0x5e58f8000 (~25.3 GiB) | `mmcblk0p46`, ext4 |
| `metadata` | 0x2000000 (32 MiB) | |
| `nvram`, `nvdata`, `nvcfg`, `protect1/2`, `persist`, `sec1`, `seccfg` | — | modem/calibration/security; preserve |
| `md1img_a` / `_b` | 0x6400000 (100 MiB) | MTK modem image |
| `scp_a`, `sspm_a`, `spmfw_a`, `gz_a`, `tee_a` | small | MTK firmware |
| `logo` | 0xb00000 (11 MiB) | boot logo partition |

`/dev/block/by-name` on the live device maps `boot_a` to `mmcblk0p23`,
`dtbo_a` to `p26`, `super` to `p42`, `userdata` to `p46`, `vendor_boot_a` to
`p24`, and `boot_b` to `p37`.

## `super` layout (lpdump)

```
Name: product_a   extents 0 .. 2151263   (2151264 sectors)
Name: system_a    extents 2154496 .. 6154880 (4000384 sectors)
Name: system_b    extents 6156288 .. 6441320 (285032 sectors, small)
Name: vendor_a    extents 6443008 .. 7177792 (734784 sectors, ~376 MiB)
```

`vendor_a` is ext4 (volume name `vendor`) and was extracted with
`lpunpack -p vendor_a`. It contains the MTK HALs, init `.rc` files, proprietary
firmware, camera/audio configs, and the vendor `build.prop`.

## Stock boot image

`unpack_bootimg` reports:

```
magic: ANDROID!
header version: 2
kernel_size: 11065614
kernel load address: 0x40080000
ramdisk_size: 11497480
ramdisk load address: 0x51b00000
page size: 2048
os version: 12.0.0
os patch level: 2023-03
command line: bootopt=64S3,32N2,64N2 buildvariant=user
dtb size: 103911
dtb address: 0x47880000
```

The `dtb` field is itself a **DTBO image** (magic `0xd7b7ab1e`, one entry at
offset 64, payload 103 847 bytes). It is the MT6765 base SoC device tree; the
board-specific overlay is in `dtbo_a.bin` (also one entry, 40 499 bytes, 65
fragments). The stock kernel inside `boot_a.bin` is gzip-compressed Linux
4.19.191 (MTK downstream).

## Mainline packaging

Use Android boot image v2:

```
mkbootimg \
  --header_version 2 \
  --kernel  out/linux/arch/arm64/boot/Image.gz \
  --ramdisk out/initramfs.cpio.gz \
  --dtb     out/linux/arch/arm64/boot/dts/mediatek/mt6762-doov-r77.dtb \
  --cmdline "bootopt=64S3,32N2,64N2 console=tty0 earlycon=uart8250,mmio32,0x11002000 console=ttyS0,921600n8 ..." \
  --pagesize 2048 --base 0x40000000 \
  -o out/boot-doov-r77.img
```

The `dtb` field must contain a single DTB (or a DTBO image if the LK insists on
the overlay form; test both). The stock `dtbo_a` overlay targets stock phandles
and must not be applied to the mainline tree. A no-op DTBO image (valid header,
zero entries) is the clean way to disable it during bring-up.

## Recovery

`boot_b` is the untouched stock boot slot. Keep it that way. If a `boot_a` test
fails, enter fastboot (power + volume keys, or `adb reboot bootloader`) and:

```
fastboot --set-active=b     # boot stock boot_b
# or restore boot_a from backup/r77afterclean/boot_a.bin
fastboot flash boot_a backup/r77afterclean/boot_a.bin
```

Never flash `preloader_a/b`, `lk_a/b`, `seccfg`, `nvram`, `nvdata`, `persist`,
`proinfo`, or `protect1/2` during development.
