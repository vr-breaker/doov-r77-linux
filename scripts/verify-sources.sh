#!/bin/sh
# Verify pinned source and stock backup checksums.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
kd="$root/out/src/linux"
commit="1df8e096533cedc878d24d4ed4f4d5d077004b8d"

if [ -d "$kd/.git" ]; then
	got=$(git -C "$kd" rev-parse HEAD)
	echo "kernel: $got"
	[ "$got" = "$commit" ] || {
		echo "kernel commit mismatch: expected $commit" >&2
		exit 1
	}
else
	echo "kernel source not cloned yet: $kd"
fi

if [ -f "$root/backup/SHA256SUMS" ]; then
	(cd "$root/backup/r77afterclean" && sha256sum -c "$root/backup/SHA256SUMS")
else
	echo "backup/SHA256SUMS missing" >&2
	exit 1
fi
