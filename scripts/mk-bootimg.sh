#!/bin/sh
# Package the mainline kernel as an Android boot image v2 for the R77 LK.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
kernel="$root/out/Image.gz"
dtb="$root/out/mt6762-doov-r77.dtb"
if [ -n "${RAMDISK:-}" ]; then
	ramdisk="$RAMDISK"
elif [ -f "$root/out/initramfs-acm.cpio.gz" ]; then
	ramdisk="$root/out/initramfs-acm.cpio.gz"
else
	ramdisk="$root/out/initramfs.cpio.gz"
fi
out="${OUT:-$root/out/boot-doov-r77.img}"

command -v mkbootimg >/dev/null 2>&1 || { echo "mkbootimg missing (android-tools)" >&2; exit 1; }
[ -f "$kernel" ] || { echo "missing $kernel; run scripts/build-kernel.sh" >&2; exit 1; }
[ -f "$dtb" ] || { echo "missing $dtb; run scripts/build-kernel.sh" >&2; exit 1; }
[ -f "$ramdisk" ] || { echo "missing $ramdisk; run scripts/mk-initramfs-debug.sh" >&2; exit 1; }

cmdline="bootopt=64S3,32N2,64N2 console=tty0 console=doovmem ignore_loglevel panic=5 rcupdate.rcu_cpu_stall_timeout=15 maxcpus=1 clk_ignore_unused regulator_ignore_unused pd_ignore_unused"

# The R77 LK expects the boot image v2 "dtb" field to be a DTBO image
# (the stock field starts with 0xd7b7ab1e), not a bare DTB.
dtbo="$root/out/mt6762-doov-r77.dtbo"
python3 - "$dtb" "$dtbo" <<'PY'
import struct, sys
dtb = open(sys.argv[1], "rb").read()
hdr_size, entry_size, page = 32, 32, 2048
total = hdr_size + entry_size + len(dtb)
hdr = struct.pack(">8I", 0xd7b7ab1e, total, hdr_size, entry_size, 1,
                  hdr_size, page, 0)
entry = struct.pack(">4I16s", len(dtb), hdr_size + entry_size, 0, 0, b"\0" * 16)
open(sys.argv[2], "wb").write(hdr + entry + dtb)
PY

mkbootimg \
	--header_version 2 \
	--pagesize 2048 \
	--base 0x40000000 \
	--kernel_offset 0x00080000 \
	--ramdisk_offset 0x11b00000 \
	--tags_offset 0x07880000 \
	--dtb_offset 0x07880000 \
	--kernel "$kernel" \
	--ramdisk "$ramdisk" \
	--dtb "$dtbo" \
	--cmdline "$cmdline" \
	--os_version 12.0.0 \
	--os_patch_level 2023-03 \
	-o "$out"

echo "wrote $out"
unpack_bootimg --boot_img "$out" 2>/dev/null | sed -n '1,20p' || true
