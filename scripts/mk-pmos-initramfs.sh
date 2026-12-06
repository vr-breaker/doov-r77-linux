#!/bin/sh
# Build a bootable Alpine (postmarketOS-style) aarch64 userspace as an
# initramfs.  Fits the 32 MiB boot_a partition; RAM-backed, so it is a
# bring-up rootfs until eMMC (pwrap/msdc) is working.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cache="$root/out/tools"
work="$root/out/rootfs-alpine"
out="${OUT:-$root/out/rootfs-alpine.cpio.gz}"
tar="$cache/alpine-minirootfs.tar.gz"
ver="${ALPINE_VER:-3.25.0}"
url="https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/aarch64/alpine-minirootfs-${ver}-aarch64.tar.gz"

mkdir -p "$cache"
if [ ! -f "$tar" ]; then
	echo "fetching $url"
	curl -L --fail -o "$tar" "$url"
fi

rm -rf "$work"
mkdir -p "$work"
tar -xzf "$tar" -C "$work"

mkdir -p "$work"/{proc,sys,dev,tmp,run,dev/pts,dev/shm,etc}

cat > "$work/init" <<'EOF'
#!/bin/sh
export PATH=/sbin:/bin:/usr/sbin:/usr/bin
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mkdir -p /dev/pts /dev/shm /tmp /run
mount -t devpts devpts /dev/pts 2>/dev/null
exec >/dev/kmsg 2>&1
echo "DOOV Alpine: start (numeric menu on tty1)"
hostname doov-r77 2>/dev/null
# No USB gadget: the MUSB data path wedges the CPU.  Use the screen.
[ -c /dev/tty1 ] && busybox setsid sh /menu </dev/tty1 >/dev/tty1 2>&1 &
while true; do sleep 3600; done
EOF

cat > "$work/menu" <<'EOF'
#!/bin/sh
export PATH=/sbin:/bin:/usr/sbin:/usr/bin
while true; do
	echo
	echo "==== DOOV R77 / Alpine ===="
	echo "1 uname      2 dmesg(mm/pwrap)"
	echo "3 partitions 4 interrupts"
	echo "5 regulators 6 shell(digits)"
	echo "7 reboot     8 poweroff"
	echo "0 dump dmesg to eMMC (mtkclient)  9 mmc"
	printf "> "
	read n
	case "$n" in
	0)
		# Dump the kernel log to raw userdata at +1 MiB so the host can
		# read it back with `mtkclient rs` (no USB gadget needed).
		dev=""
		for p in /dev/mmcblk0p*; do
			b=${p##*/}
			st=$(cat "/sys/class/block/$b/start" 2>/dev/null)
			[ "$st" = "11485184" ] && { dev=$p; break; }
		done
		echo "userdata=$dev"
		if [ -z "$dev" ]; then
			echo "no userdata (mmc not ready)"
		else
			dmesg | tail -c 61440 > /tmp/dmesg.txt
			echo "log bytes=$(wc -c < /tmp/dmesg.txt)"
			dd if=/tmp/dmesg.txt of="$dev" bs=4096 seek=256 \
				conv=fsync 2>&1 | tail -2
			echo "dumped to $dev at +1MiB"
		fi
		;;
	1) uname -a ;;
	2) dmesg | grep -iE 'pwrap|mt6357|regulator|mmc|msdc|clk|deferred' ;;
	3) cat /proc/partitions; ls -l /dev/mmcblk* 2>/dev/null ;;
	4) cat /proc/interrupts ;;
	5) ls /sys/class/regulator 2>/dev/null ;;
	6) sh ;;
	7) reboot -f ;;
	8) poweroff -f ;;
	9) dmesg | grep -iE 'msdc|mmc|mmcblk' ;;
	*) echo "?" ;;
	esac
	echo
	printf "[Enter] "
	read x
done
EOF
chmod 755 "$work/init" "$work/menu"

# Some tools expect /etc/mtab -> /proc/mounts and a resolv.conf template.
ln -sf /proc/mounts "$work/etc/mtab" 2>/dev/null || true
[ -f "$work/etc/resolv.conf" ] || printf 'nameserver 1.1.1.1\n' > "$work/etc/resolv.conf"

(cd "$work" && find . -print0 | cpio --null -o -H newc --owner=0:0 2>/dev/null | gzip -9) > "$out"
echo "wrote $out ($(du -h "$out" | cut -f1))"
