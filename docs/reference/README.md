# Reference extracts

These files are decompiled/generated from the stock DOOV R77 firmware in
`backup/r77afterclean` and the live device. They are evidence, not
mainline source.  The stock backup itself (boot/lk/dtbo/vbmeta/super/preloader) is not part of this repository.

| File | Origin |
| :--- | :--- |
| `doov-r77-dtbo.dts` | `dtbo_a.bin`, one overlay, decompiled with `dtc` |
| `doov-r77-stock-soc.dts` | `boot_a.bin` `dtb` field (a one-entry DTBO containing the MT6765 base DTB), decompiled |
| `stock-kernel.config` | live `/proc/config.gz` from the stock 4.19.191 kernel |

Useful greps:

```bash
# board wiring
grep -nE 'lcm|panel|touch|keypad|gpio_key|charger|hl7005|speaker|aw87|wifi|bt|sensor' \
    doov-r77-dtbo.dts

# stock display/keypad/camera config
grep -E 'CONFIG_(MTK_FB|MTK_LCM|MTK_IMGSENSOR|MTK_CAMERA|MTK_CAMSV|MTK_CCU|MTK_FLASHLIGHT)' \
    stock-kernel.config
```

The stock DTBO is a single overlay with 65 fragments. It targets stock
phandles (`&pio`, `&i2c0`, `&keypad`, `&dsi0`, ...) that do not exist in the
mainline tree, so it must not be applied to `mt6762-doov-r77.dtb`. Its content
is used as a wiring reference only.
