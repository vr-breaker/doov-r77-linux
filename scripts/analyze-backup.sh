#!/bin/sh
# Reproduce the stock-firmware analysis from ../backup without modifying it.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
backup=${BACKUP:-"$root/backup"}
after="$backup/r77afterclean"
work=${WORK:-"$root/out/analysis"}
tools="$root/out/tools"

mkdir -p "$work"

for f in "$after/boot_a.bin" "$after/dtbo_a.bin" "$after/super.bin"; do
	[ -f "$f" ] || { echo "missing $f" >&2; exit 1; }
done

# 1. boot image
if command -v unpack_bootimg >/dev/null 2>&1; then
	mkdir -p "$work/boot"
	unpack_bootimg --boot_img "$after/boot_a.bin" --out "$work/boot" >/dev/null
	echo "boot:  $(file -b "$work/boot/kernel")"
	echo "dtb:   $(stat -c%s "$work/boot/dtb") bytes (DTBO image)"
else
	echo "unpack_bootimg missing (android-tools)" >&2
fi

# 2. dtbo -> per-entry DTBs.  Build a local dtc if none is available.
dtc=${DTC:-$(command -v dtc || true)}
if [ -z "$dtc" ]; then
	if [ ! -x "$tools/dtc" ]; then
		mkdir -p "$tools"
		if [ ! -d "$tools/dtc-src" ]; then
			git clone --depth 1 https://git.kernel.org/pub/scm/utils/dtc/dtc.git "$tools/dtc-src"
		fi
		make -C "$tools/dtc-src" NO_PYTHON=1 -j"$(nproc)" >/dev/null
	fi
	dtc="$tools/dtc"
fi

python3 - "$after/dtbo_a.bin" "$work/dtbo" <<'PY'
import os, struct, sys
src, out = sys.argv[1], sys.argv[2]
d = open(src, "rb").read()
magic, total, hsize, esize, ecount, eoff, psize, ver = struct.unpack(">8I", d[:32])
if magic != 0xd7b7ab1e:
    sys.exit("not a DTBO image")
os.makedirs(out, exist_ok=True)
for i in range(ecount):
    off = eoff + i * esize
    sz, doff, did, rev = struct.unpack(">4I", d[off:off+16])
    path = os.path.join(out, f"{i:02d}_id{did}_rev{rev}.dtb")
    open(path, "wb").write(d[doff:doff+sz])
    print(path, sz)
PY

for f in "$work"/dtbo/*.dtb; do
	"$dtc" -I dtb -O dts -o "${f%.dtb}.dts" "$f" 2>/dev/null || true
done
echo "dtbo:  $(ls "$work"/dtbo/*.dts 2>/dev/null | wc -l) decompiled overlay(s)"

# 3. vendor from super
if command -v lpunpack >/dev/null 2>&1; then
	mkdir -p "$work/super"
	[ -f "$work/super/vendor_a.img" ] || \
		lpunpack -p vendor_a "$after/super.bin" "$work/super" >/dev/null
	echo "vendor: $(file -b "$work/super/vendor_a.img")"
	if command -v debugfs >/dev/null 2>&1; then
		mkdir -p "$work/vendor"
		debugfs -R "rdump / $work/vendor" "$work/super/vendor_a.img" >/dev/null 2>&1 || true
		echo "vendor tree: $work/vendor"
	fi
else
	echo "lpunpack missing (android-tools)" >&2
fi

# 4. live device facts (optional)
if command -v adb >/dev/null 2>&1 && adb get-state >/dev/null 2>&1; then
	adb shell 'zcat /proc/config.gz' > "$work/live-kernel.config" 2>/dev/null || true
	adb shell getprop > "$work/live-getprop.txt" 2>/dev/null || true
	adb shell dumpsys display > "$work/live-display.txt" 2>/dev/null || true
	adb shell getevent -pl > "$work/live-getevent.txt" 2>/dev/null || true
	echo "live:  $work/live-*.txt"
fi

echo "done: $work"
