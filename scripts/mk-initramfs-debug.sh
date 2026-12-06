#!/bin/sh
# Build a minimal aarch64 debug initramfs: USB ACM shell + ECM network.
# The phone appears as /dev/ttyACM0 and 172.16.42.1 on the ECM interface.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/out/initramfs"
cache="$root/out/tools"
out="${OUT:-$root/out/initramfs.cpio.gz}"
bb="$cache/busybox.static"
bb_url="https://dl-cdn.alpinelinux.org/alpine/latest-stable/main/aarch64/busybox-static-1.37.0-r32.apk"

mkdir -p "$cache"
if [ ! -x "$bb" ]; then
	apk="$cache/busybox-static.apk"
	curl -L --fail -o "$apk" "$bb_url"
	mkdir -p "$cache/bb"
	tar -xzf "$apk" -C "$cache/bb" 2>/dev/null || true
	cp "$cache/bb/bin/busybox.static" "$bb"
	chmod +x "$bb"
fi

rm -rf "$work"
mkdir -p "$work"/{bin,dev,proc,sys,tmp,etc,run,newroot}
cp "$bb" "$work/bin/busybox"
for x in sh mount umount cat ls dmesg echo sleep ip ifconfig mdev mkdir ln rm poweroff reboot modprobe; do
	ln -sf busybox "$work/bin/$x"
done

cat > "$work/init" <<'EOF'
#!/bin/sh
export PATH=/bin
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mkdir -p /dev/pts
mount -t devpts devpts /dev/pts 2>/dev/null
mount -t configfs none /sys/kernel/config 2>/dev/null
echo "DOOV R77 mainline debug initramfs"
echo "kernel: $(cat /proc/version 2>/dev/null)"
cat /proc/device-tree/model 2>/dev/null; echo
dmesg | tail -40

G=/sys/kernel/config/usb_gadget/doov
mkdir -p $G 2>/dev/null
if [ -d "$G" ]; then
	echo 0x1d6b > $G/idVendor
	echo 0x0104 > $G/idProduct
	mkdir -p $G/strings/0x409
	echo "DOOV" > $G/strings/0x409/manufacturer
	echo "R77 mainline debug" > $G/strings/0x409/product
	echo "0001" > $G/strings/0x409/serialnumber
	mkdir -p $G/configs/c.1/strings/0x409
	echo "ACM+ECM" > $G/configs/c.1/strings/0x409/configuration
	mkdir -p $G/functions/acm.usb0 $G/functions/ecm.usb0
	ln -sf $G/functions/acm.usb0 $G/configs/c.1/ 2>/dev/null
	ln -sf $G/functions/ecm.usb0 $G/configs/c.1/ 2>/dev/null
	ls /sys/class/udc > $G/UDC 2>/dev/null || true
fi

# ECM interface is usually usb0; configure the phone side.
ip link set usb0 up 2>/dev/null || true
ip addr add 172.16.42.1/24 dev usb0 2>/dev/null || true
ip link set lo up 2>/dev/null || true

echo "USB console: /dev/ttyACM0 on the host, shell on ttyGS0"
i=0
while [ ! -c /dev/ttyGS0 ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
setsid sh -c 'exec sh </dev/ttyGS0 >/dev/ttyGS0 2>&1' &
[ -c /dev/ttyS0 ] && setsid sh -c 'exec sh </dev/ttyS0 >/dev/ttyS0 2>&1' &
exec sh </dev/tty0 >/dev/tty0 2>&1 || exec sh
EOF
chmod +x "$work/init"

(cd "$work" && find . | cpio -o -H newc 2>/dev/null | gzip -9) > "$out"
echo "wrote $out ($(stat -c%s "$out") bytes)"
