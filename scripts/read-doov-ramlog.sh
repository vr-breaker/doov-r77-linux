#!/bin/sh
# Wait for the R77 preloader (0e8d:2000 / 0e8d:0003), dump the persistent
# in-RAM boot log, and decode it.
#
#   scripts/read-doov-ramlog.sh [seconds]
#
# With SKIP_FIRST=1 the script ignores the first preloader sighting (the
# normal cold-boot one) and waits until it disappears and a second one shows
# up.  That second window is the watchdog reset, so the DRAM still holds the
# kernel log.  Use this when powering the phone on from off.
#
# Environment: MTK (mtkclient command), PRELOADER, OUTDIR, SKIP_FIRST.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
wait_s="${1:-180}"
mtk="${MTK:-mtkclient}"
pre="${PRELOADER:-$root/out/preloader-r77.bin}"
outdir="${OUTDIR:-/tmp/opencode}"
skip_first="${SKIP_FIRST:-0}"
bin="$outdir/r77-ramlog.bin"

mkdir -p "$outdir"

seen_dev() {
	lsusb 2>/dev/null | grep -qE '0e8d:(2000|0003)'
}

if [ "$skip_first" = 1 ]; then
	i=0
	while [ "$i" -lt "$wait_s" ]; do
		if seen_dev; then
			echo "first preloader at ${i}s (ignoring)"
			break
		fi
		i=$((i + 1))
		sleep 1
	done
	# let the first window close
	i=0
	while [ "$i" -lt 40 ]; do
		seen_dev || break
		i=$((i + 1))
		sleep 1
	done
	echo "first window closed after ${i}s; waiting for reset"
fi

i=0
while [ "$i" -lt "$wait_s" ]; do
	if seen_dev; then
		echo "preloader seen after ${i}s"
		if timeout 180 $mtk --preloader "$pre" da peek 0x47a00000 0x40000 \
				--filename "$bin" >/tmp/opencode/r77-peek.log 2>&1; then
			echo "dumped $bin"
			python3 "$root/scripts/dump-ramlog.py" "$bin"
			exit 0
		fi
		echo "peek failed; retrying" >&2
		tail -2 /tmp/opencode/r77-peek.log >&2 || true
	fi
	i=$((i + 1))
	sleep 1
done

echo "no preloader window within ${wait_s}s" >&2
exit 1
