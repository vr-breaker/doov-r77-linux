#!/bin/sh
# Safe fastboot helper.  Default action is a RAM boot (writes nothing).
#   ./scripts/deploy.sh boot      fastboot boot (preferred)
#   ./scripts/deploy.sh flash     flash boot_a only (requires --yes)
#   ./scripts/deploy.sh restore   restore stock boot_a from ../backup
#   ./scripts/deploy.sh noop-dtbo flash a zero-entry DTBO to dtbo_a
#   ./scripts/deploy.sh status    print bootloader state
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
stock="$root/backup/r77afterclean"
img="${IMG:-$root/out/boot-doov-r77.img}"
action="${1:-boot}"

fastboot devices 2>/dev/null | grep -q . || {
	echo "no fastboot device; run: adb reboot bootloader" >&2
	exit 1
}

case "$action" in
status)
	fastboot getvar unlocked 2>&1
	fastboot getvar current-slot 2>&1
	fastboot getvar slot-successful:a 2>&1
	;;
boot)
	[ -f "$img" ] || { echo "missing $img" >&2; exit 1; }
	echo "RAM-booting $img (nothing is written)"
	fastboot boot "$img"
	;;
flash)
	[ "${2:-}" = "--yes" ] || {
		echo "refusing to flash without --yes" >&2
		echo "this writes boot_a; keep boot_b stock" >&2
		exit 1
	}
	[ -f "$img" ] || { echo "missing $img" >&2; exit 1; }
	fastboot flash boot_a "$img"
	fastboot reboot
	;;
restore)
	[ -f "$stock/boot_a.bin" ] || { echo "missing stock boot_a.bin" >&2; exit 1; }
	fastboot flash boot_a "$stock/boot_a.bin"
	fastboot reboot
	;;
noop-dtbo)
	python3 - "$root/out/noop-dtbo.img" <<'PY'
import struct, sys
# DTBO header: magic, total_size, header_size, entry_size, entry_count,
# entries_offset, page_size, version.  Zero entries = no overlay.
hdr = struct.pack(">8I", 0xd7b7ab1e, 32, 32, 32, 0, 32, 2048, 0)
open(sys.argv[1], "wb").write(hdr)
PY
	fastboot flash dtbo_a "$root/out/noop-dtbo.img"
	;;
*)
	sed -n '2,8p' "$0"
	exit 1
	;;
esac
