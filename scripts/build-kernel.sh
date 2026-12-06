#!/bin/sh
# LEGACY: haretic 7.3.6 base. Use scripts/build-kernel-7.4.sh for the
# current mainline 7.4-rc5 port.
# Build the mainline MT6765 kernel + DOOV R77 DTB.
# Usage: ./scripts/build-kernel.sh [--reconfig]
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
kd="$root/out/src/linux"
out="$root/out/build"
dts_src="$root/kernel/mt6762-doov-r77.dts"
cfg_frag="$root/kernel/doov-r77.config"
panel_src="$root/kernel/drivers/panel-doov-r77.c"
repo="https://github.com/haretic/android-kernel-mt6765-rabbitr1.git"
commit="1df8e096533cedc878d24d4ed4f4d5d077004b8d"
cross="${CROSS_COMPILE:-aarch64-linux-gnu-}"
jobs="${JOBS:-$(nproc)}"

reconfig=0
[ "${1:-}" = "--reconfig" ] && reconfig=1

for t in "$cross"gcc make git; do
	command -v "$t" >/dev/null 2>&1 || {
		echo "missing $t (install aarch64 cross gcc, make, git)" >&2
		exit 1
	}
done
dtc_bin="${DTC:-$(command -v dtc || true)}"
[ -n "$dtc_bin" ] || {
	echo "missing dtc (set DTC=/path/to/dtc)" >&2
	exit 1
}
command -v bc >/dev/null 2>&1 || {
	echo "missing 'bc' (kernel/timeconst needs it)." >&2
	echo "  e.g. download the Arch bc package or build GNU bc from source." >&2
	exit 1
}

mkdir -p "$root/out/src" "$out"

# 1. pinned source
if [ ! -d "$kd/.git" ]; then
	git clone --depth 1 "$repo" "$kd"
fi
git -C "$kd" fetch --depth 1 origin "$commit" 2>/dev/null || true
git -C "$kd" checkout -q "$commit"

# 2. board DTS + panel driver
cp "$dts_src" "$kd/arch/arm64/boot/dts/mediatek/mt6762-doov-r77.dts"
dts_mk="$kd/arch/arm64/boot/dts/mediatek/Makefile"
grep -q 'mt6762-doov-r77.dtb' "$dts_mk" || \
	sed -i '/mt6765-rabbit-r1.dtb/a dtb-$(CONFIG_ARCH_MEDIATEK) += mt6762-doov-r77.dtb' "$dts_mk"

cp "$panel_src" "$kd/drivers/gpu/drm/panel/panel-doov-r77.c"
panel_mk="$kd/drivers/gpu/drm/panel/Makefile"
grep -q 'panel-doov-r77.o' "$panel_mk" || \
	printf 'obj-$(CONFIG_DRM_PANEL_DOOV_R77)\t+= panel-doov-r77.o\n' >> "$panel_mk"
panel_kc="$kd/drivers/gpu/drm/panel/Kconfig"
if ! grep -q 'DRM_PANEL_DOOV_R77' "$panel_kc"; then
	sed -i '/^endmenu$/i \
config DRM_PANEL_DOOV_R77\
\ttristate "DOOV R77 R61318 480x640 MIPI DSI panel"\
\tdepends on OF && DRM_MIPI_DSI && BACKLIGHT_CLASS_DEVICE\
\thelp\
\t  DRM panel driver for the DOOV R77 no-camera keypad phone.\
' "$panel_kc"
fi

# 3. config
if [ "$reconfig" = 1 ] || [ ! -f "$out/.config" ]; then
	make -C "$kd" O="$out" ARCH=arm64 CROSS_COMPILE="$cross" rabbit_r1_defconfig
	"$kd/scripts/kconfig/merge_config.sh" -m -O "$out" "$out/.config" "$cfg_frag"
	make -C "$kd" O="$out" ARCH=arm64 CROSS_COMPILE="$cross" olddefconfig
fi

# 4. no-camera guard
bad=$(grep -E '^CONFIG_(MEDIA_CAMERA_SUPPORT|VIDEO_DEV|V4L2_CAMERA|MTK_IMGSENSOR|MTK_CAMERA_ISP|MTK_CAMSV|MTK_CCU|MTK_CAM_CAL|MTK_FLASHLIGHT|VIDEO_HI846|VIDEO_OV5693|VIDEO_GC5005|VIDEO_SP2509)=' "$out/.config" || true)
if [ -n "$bad" ]; then
	echo "refusing to build: camera symbols are enabled:" >&2
	echo "$bad" >&2
	exit 1
fi
grep -q '^CONFIG_DRM_PANEL_DOOV_R77=y' "$out/.config" || {
	echo "DRM_PANEL_DOOV_R77 was not enabled (check the Kconfig patch)" >&2
	exit 1
}

# 5. build
make -C "$kd" O="$out" ARCH=arm64 CROSS_COMPILE="$cross" -j"$jobs" Image.gz dtbs

image="$out/arch/arm64/boot/Image.gz"
dtb="$out/arch/arm64/boot/dts/mediatek/mt6762-doov-r77.dtb"
[ -f "$image" ] && [ -f "$dtb" ] || { echo "build outputs missing" >&2; exit 1; }

cp "$image" "$root/out/Image.gz"
cp "$dtb" "$root/out/mt6762-doov-r77.dtb"
"$dtc_bin" -I dtb -O dts "$root/out/mt6762-doov-r77.dtb" >/dev/null 2>&1 || {
	echo "DTB failed dtc round-trip" >&2
	exit 1
}

echo "built:"
echo "  $root/out/Image.gz"
echo "  $root/out/mt6762-doov-r77.dtb"
echo "config: $out/.config"
