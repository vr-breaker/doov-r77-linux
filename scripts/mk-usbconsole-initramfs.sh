#!/bin/sh
# Alpine userspace with a USB gadget that exposes BOTH:
#   - a CDC-ACM port (ttyGS0 -> host /dev/ttyACM0) for an interactive shell,
#     started on demand from the on-screen menu, and
#   - the "doovlog" vendor function (EP0-only) that serves the live kernel
#     log ring, so the host can read dmesg even when bulk data wedges.
#
# Boots with the numeric on-screen menu on tty1; the USB port is bound but
# idle (no bulk traffic) until option 0 is pressed.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cache="$root/out/tools"
work="$root/out/rootfs-usbconsole"
out="${OUT:-$root/out/rootfs-usbconsole.cpio.gz}"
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
mount -t configfs none /sys/kernel/config 2>/dev/null
exec >/dev/kmsg 2>&1
echo "DOOV USB: start (menu on tty1, EP0 log gadget)"
hostname doov-r77 2>/dev/null

# --- USB composite gadget: ACM shell + EP0 kernel-log function ------------
G=/sys/kernel/config/usb_gadget/doov
if mkdir -p "$G" 2>/dev/null && [ -d "$G" ]; then
	echo 0x0e8d > "$G/idVendor"
	echo 0x201d > "$G/idProduct"
	echo 0x0100 > "$G/bcdDevice"
	echo 0x0200 > "$G/bcdUSB"
	# No USB strings: string descriptor reads are delegated control-IN
	# transfers and one of the first things that wedges this controller.
	# With iManufacturer/iProduct/iSerial/iConfiguration = 0 the host goes
	# straight to the configuration descriptor.
	mkdir -p "$G/configs/c.1"
	echo 250 > "$G/configs/c.1/MaxPower"

	# /etc/doov-acm adds the CDC-ACM shell port.  The first bring-up
	# image intentionally has no endpoints at all, so the only USB
	# traffic is EP0 enumeration + vendor log requests.
	if [ -e /etc/doov-acm ]; then
		mkdir -p "$G/functions/acm.g1" 2>/dev/null
		[ -d "$G/functions/acm.g1" ] && \
			ln -sf "$G/functions/acm.g1" "$G/configs/c.1/" 2>/dev/null
	fi
	mkdir -p "$G/functions/doovlog.0" 2>/dev/null
	[ -d "$G/functions/doovlog.0" ] && \
		ln -sf "$G/functions/doovlog.0" "$G/configs/c.1/" 2>/dev/null
	echo "DOOV USB: acm=$([ -d $G/functions/acm.g1 ] && echo yes || echo no)" \
	     "doovlog=$([ -d $G/functions/doovlog.0 ] && echo yes || echo no)"

	# The MT6765 MUSB wakeup path is broken: musb sets a 500 ms
	# autosuspend, and the first control request after it suspends
	# hard-locks the CPU.  Keep the controller runtime-active.
	for d in /sys/bus/platform/devices/musb-hdrc.* \
		 /sys/bus/platform/devices/*.usb; do
		[ -w "$d/power/control" ] && echo on > "$d/power/control" \
			&& echo "DOOV USB: pm on $(basename $d)"
	done

	UDC=$(ls /sys/class/udc 2>/dev/null | head -1)
	echo "DOOV USB: udc=[$UDC]"
	if [ -n "$UDC" ]; then
		echo "$UDC" > "$G/UDC" && echo "DOOV USB: bound" || \
			echo "DOOV USB: bind FAILED"
		# Mainline has no VBUS/extcon event on this board, so the UDC
		# may keep the D+ pull-up off.  Force connect via the standard
		# sysfs attribute (bypasses vbus state).
		if [ -w "/sys/class/udc/$UDC/soft_connect" ]; then
			echo connect > "/sys/class/udc/$UDC/soft_connect" \
				&& echo "DOOV USB: soft_connect forced"
		fi
	fi
else
	echo "DOOV USB: configfs gadget unavailable"
fi

# No bulk traffic at boot: ttyGS0 stays closed until menu option 0.
[ -c /dev/tty1 ] && busybox setsid sh /menu </dev/tty1 >/dev/tty1 2>&1 &
while true; do sleep 3600; done
EOF

cat > "$work/menu" <<'EOF'
#!/bin/sh
export PATH=/sbin:/bin:/usr/sbin:/usr/bin
while true; do
	echo
	echo "==== DOOV R77 / Alpine (USB) ===="
	echo "1 uname      2 dmesg(mm/pwrap)"
	echo "3 partitions 4 interrupts"
	echo "5 regulators 6 shell(digits)"
	echo "7 reboot     8 poweroff"
	echo "0 USB shell (ttyGS0)   9 mmc/msdc"
	printf "> "
	read n
	case "$n" in
	0)
		if [ -c /dev/ttyGS0 ]; then
			echo "starting shell on ttyGS0 (host /dev/ttyACM0)"
			busybox setsid sh -c 'exec sh </dev/ttyGS0 >/dev/ttyGS0 2>&1' &
		else
			echo "no /dev/ttyGS0 (gadget not bound)"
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
[ "${WITH_ACM:-0}" = 1 ] && touch "$work/etc/doov-acm"

ln -sf /proc/mounts "$work/etc/mtab" 2>/dev/null || true
[ -f "$work/etc/resolv.conf" ] || printf 'nameserver 1.1.1.1\n' > "$work/etc/resolv.conf"

(cd "$work" && find . -print0 | cpio --null -o -H newc --owner=0:0 2>/dev/null | gzip -9) > "$out"
echo "wrote $out ($(du -h "$out" | cut -f1))"
