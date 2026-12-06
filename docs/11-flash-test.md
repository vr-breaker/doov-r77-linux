# Flashing test procedure

Do not skip the backup. a local checksum manifest (e.g. `backup/SHA256SUMS`) must verify.

## 1. Build the pieces

```bash
./scripts/build-kernel.sh       # Image.gz + DTB
./scripts/mk-initramfs-debug.sh # USB ACM/ECM initramfs
./scripts/mk-bootimg.sh         # boot-doov-r77.img (boot image v2 + DTBO-wrapped DTB)
```

## 2. Enter fastboot

```bash
adb reboot bootloader
fastboot devices
fastboot getvar unlocked      # must be "yes"
fastboot getvar current-slot  # a
```

## 3. Disable the stock DTBO overlay for the test

The stock `dtbo_a` targets MTK vendor phandles that do not exist in mainline.
Use a zero-entry DTBO (the script creates it):

```bash
./scripts/deploy.sh noop-dtbo
```

The original `dtbo_a.bin` is in `backup/r77afterclean`; restore it later with
`fastboot flash dtbo_a backup/r77afterclean/dtbo_a.bin`.

## 4. RAM boot (preferred, writes nothing)

```bash
./scripts/deploy.sh boot
```

Watch the host for a new USB device:

```bash
dmesg -w | grep -Ei 'cdc_acm|ttyACM|usb'
screen /dev/ttyACM0 115200
# or: picocom -b 115200 /dev/ttyACM0
```

Expected banner:

```
DOOV R77 mainline debug initramfs
kernel: Linux version 7.2.0-doov-r77-usb ...
DOOV R77 (no camera)
...
```

If `fastboot boot` is not implemented, use step 5.

## 5. Flash boot_a only (requires --yes)

```bash
./scripts/deploy.sh flash --yes
```

`boot_b` is left untouched; the stock `boot_a.bin` is in the backup.

## 6. Recovery

```bash
# from fastboot
fastboot --set-active=b
# or restore the stock boot image
fastboot flash boot_a backup/r77afterclean/boot_a.bin
fastboot reboot
```

If the stock DTBO was replaced, restore it too:

```bash
fastboot flash dtbo_a backup/r77afterclean/dtbo_a.bin
```

## Expected first-boot order

1. LK splash (stock panel init) — if the panel stayed initialized.
2. Kernel decompression, earlycon on UART0 (test pads) and USB ACM.
3. `mtk-pmic-wrap`, clocks, pinctrl, MUSB probes.
4. USB gadget enumerates; `ttyACM0` and `usb0` appear on the host.
5. Initramfs shell.

If the screen remains on the LK splash but USB works, that is a **success** for
Gate 2; display is Gate 4.

If USB does not enumerate:

- Check `CONFIG_USB_MUSB_MEDIATEK`, `CONFIG_USB_MUSB_GADGET`,
  `CONFIG_USB_CONFIGFS_ACM/ECM`.
- Check the DTB `&usb2` node is `status = "okay"` and `dr_mode = "peripheral"`.
- Check the UDC name in `/sys/class/udc` (if you have another console).
- Check the stock cable is USB-A to C (some C-C cables do not work).
