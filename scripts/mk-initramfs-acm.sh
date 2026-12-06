#!/bin/sh
# Minimal aarch64 initramfs: USB ACM shell only (no networking).
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/out/initramfs-acm"
cache="$root/out/tools"
out="${OUT:-$root/out/initramfs-acm.cpio.gz}"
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
mkdir -p "$work"/{bin,dev,proc,sys,tmp,etc,run}
cp "$bb" "$work/bin/busybox"
for x in sh mount cat ls dmesg echo sleep mkdir ln rm poweroff reboot setsid test timeout; do
	ln -sf busybox "$work/bin/$x"
done

cat > "$work/init" <<'EOF'
#!/bin/sh
export PATH=/bin
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null
exec >/dev/kmsg 2>&1
echo "DOOV initramfs: start"
echo "DOOV model: $(cat /proc/device-tree/model 2>/dev/null)"
mkdir -p /dev/pts; mount -t devpts devpts /dev/pts 2>/dev/null
mount -t configfs none /sys/kernel/config 2>/dev/null
G=/sys/kernel/config/usb_gadget/doov
if mkdir -p $G; then echo "DOOV: gadget dir ok"; else echo "DOOV: gadget mkdir FAILED"; fi
if [ -d "$G" ]; then
  echo 0x1d6b > $G/idVendor && echo "DOOV: idVendor ok" || echo "DOOV: idVendor FAILED"
  echo 0x0104 > $G/idProduct
  mkdir -p $G/strings/0x409
  echo "DOOV" > $G/strings/0x409/manufacturer
  echo "R77 mainline debug" > $G/strings/0x409/product
  echo "0001" > $G/strings/0x409/serialnumber
  mkdir -p $G/configs/c.1/strings/0x409
  echo "ACM" > $G/configs/c.1/strings/0x409/configuration
  mkdir -p $G/functions/acm.usb0 && echo "DOOV: acm function ok" || echo "DOOV: acm function FAILED"
  ln -sf $G/functions/acm.usb0 $G/configs/c.1/ 2>/dev/null
  UDC=$(ls /sys/class/udc 2>/dev/null)
  echo "DOOV: udc=[$UDC]"
  if [ -n "$UDC" ]; then
    echo "$UDC" > $G/UDC && echo "DOOV: UDC bind ok" || echo "DOOV: UDC bind FAILED"
  fi
fi
i=0
while [ ! -c /dev/ttyGS0 ] && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
echo "DOOV: ttyGS0=$([ -c /dev/ttyGS0 ] && echo yes || echo no)"

[ -c /dev/ttyS0 ] && setsid sh -c 'exec sh </dev/ttyS0 >/dev/ttyS0 2>&1' &
# VT console shell for the keypad.
[ -c /dev/tty1 ] && setsid sh -c 'exec sh </dev/tty1 >/dev/tty1 2>&1' &

echo "DOOV: starting respawning ACM shell on ttyGS0 (host /dev/ttyACM0)"
while true; do
  if [ -c /dev/ttyGS0 ]; then
    setsid sh -c 'exec sh </dev/ttyGS0 >/dev/ttyGS0 2>&1'
  fi
  sleep 1
done
EOF
chmod +x "$work/init"
(cd "$work" && find . | cpio -o -H newc 2>/dev/null | gzip -9) > "$out"
echo "wrote $out"
