#!/bin/sh
# Tiny initramfs that finds the largest eMMC partition (userdata), mounts it
# as ext4 and switch_roots into it.  Falls back to a shell if that fails.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
bb="$root/out/tools/busybox.static"
work="$root/out/initramfs-switch"
out="${OUT:-$root/out/initramfs-switch.cpio.gz}"

[ -x "$bb" ] || { echo "missing $bb" >&2; exit 1; }

rm -rf "$work"
mkdir -p "$work"/{bin,dev,proc,sys,newroot,tmp}
cp "$bb" "$work/bin/busybox"
for x in sh mount umount cat sleep mkdir basename switch_root ls dmesg tail head wc; do
	ln -sf busybox "$work/bin/$x"
done

cat > "$work/init" <<'EOF'
#!/bin/sh
export PATH=/bin
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mkdir -p /newroot
# Wait for the async eMMC card scan to publish the partitions.
i=0
while [ $i -lt 30 ]; do
	set -- /dev/mmcblk0p*
	[ -b "$1" ] && break
	sleep 1
	i=$((i+1))
done
# Preferred: mount by filesystem label so the partition number does not matter.
mkdir -p /newroot
if mount -t ext4 LABEL=doov-root /newroot 2>/dev/null; then
	if [ -x /newroot/init ]; then
		echo "DOOV: switch_root by LABEL"
		exec switch_root /newroot /init
	fi
	umount /newroot
fi

# Fallback: userdata starts at sector 0xaf4000 = 11485184.
rootdev=""
for p in /dev/mmcblk0p*; do
	[ -b "$p" ] || continue
	b=$(basename "$p")
	st=$(cat "/sys/class/block/$b/start" 2>/dev/null) || continue
	if [ "$st" = "11485184" ]; then
		rootdev=$p
		break
	fi
done
echo "DOOV: userdata by start=$rootdev"
if [ -n "$rootdev" ] && mount -t ext4 "$rootdev" /newroot; then
	if [ -x /newroot/init ]; then
		echo "DOOV: switch_root to $rootdev"
		exec switch_root /newroot /init
	fi
	umount /newroot
fi

echo "DOOV: mount failed; large partitions:"
for p in /dev/mmcblk0p*; do
	[ -b "$p" ] || continue
	b=$(basename "$p")
	sz=$(cat "/sys/class/block/$b/size" 2>/dev/null)
	st=$(cat "/sys/class/block/$b/start" 2>/dev/null)
	[ -n "$sz" ] && [ "$sz" -gt 1000000 ] && echo "  $p start=$st size=$sz"
done
dmesg | tail -n 15
exec sh
EOF
chmod +x "$work/init"

(cd "$work" && find . | cpio -o -H newc --owner=0:0 2>/dev/null | gzip -9) > "$out"
echo "wrote $out ($(du -h "$out" | cut -f1))"
