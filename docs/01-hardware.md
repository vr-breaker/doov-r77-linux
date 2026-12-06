# DOOV R77 (no-camera) — hardware findings

All values below are measured from the stock backup in `../../backup` and from
the live device over ADB, not copied from the Cat S22 Flip.

## Identity

| Property | Value | Source |
| :--- | :--- | :--- |
| Model / project | `mt6762_l283c_r777a_new` | `ro.product.board`, bootloader `product` |
| Brand | DOOV, model `r17` in vendor props | `vendor/build.prop` |
| SoC | MT6762V/CB, platform `mt6765` | `/proc/cpuinfo`, `ro.board.platform` |
| CPU | 8× Cortex-A53 (`0xd03`), arm64 | `/proc/cpuinfo` |
| RAM | 3 GB (2 928 984 kB) | `/proc/meminfo` |
| eMMC | 32 GB, A/B slots, dynamic super | GPT / fastboot |
| Stock Android | 12, `SP1A.210812.016`, kernel 4.19.191 | boot image / props |
| Bootloader | MediaTek LK, unlocked, `secure: no` | `fastboot getvar` |
| Current OS | DumberOS GSI (LineageOS 21/Android 14) | `ro.build.display.id` |

## Display

| Item | Value |
| :--- | :--- |
| LCM name | `l283_r61318_dsi_vdo_qhd640960` |
| Interface | MIPI DSI, **video mode**, 2 lanes |
| Visible mode | **480×640 @ 60 Hz** (Android `dumpsys display`), density 210 |
| Panel physical | 2.8" IPS; product listing says 640×480 landscape, mounted portrait |
| Controller | R61318 (Raydium/ST7703-class command set) |
| Reset | GPIO45 |
| Bias enable | GPIO172 (`ENP`), GPIO173 (`ENN`) |
| Backlight | MT6765 display PWM at `0x1100e000` (stock `led6`, mode 5) |
| Framebuffer (stock) | `atag,videolfb` in DTBO, vram ~0x17bb000 (24.9 MB) |

Note: the LCM name suffix `qhd640960` conflicts with the measured 480×640. The
HWC/Android display mode is the authoritative visible mode; the suffix may refer
to the controller's maximum or an internal project name. Verify against the
first mainline mode.

## Touch

| Item | Value |
| :--- | :--- |
| Controller | Telink **TLSC6x** (FT6x36-compatible register layout) |
| Bus/address | I2C0 `0x38` |
| IRQ | GPIO9 (EINT, level/edge low) |
| Reset | GPIO174 |
| Reported axes | X 0..480, Y 0..640, 5 touch points |
| Driver in Android | generic `mtk-tpd` (compatible `mediatek,cap_touch`) |
| Mainline plan | `edt-ft5x06` (`edt,edt-ft5306`), proven on AGM M7 TLSC6x |

The DTBO also has a Hynitron node at I2C0 `0x15`, but only `0-0038` is bound in
the live kernel, so the Hynitron part is not populated.

## Keypad

The stock driver is `mtk-kpd` (MTK keypad matrix), not the Cat's custom GPIO
matrix driver. Live input device `mtk-kpd` exposes:

`KEY_1..KEY_9, KEY_0, KEY_UP, KEY_LEFT, KEY_RIGHT, KEY_DOWN, KEY_MENU,
KEY_BACK, KEY_SWITCHVIDEOMODE, KEY_SEND, KEY_OK, KEY_NUMERIC_POUND`

The stock `mediatek,kpd-hw-init-map` has 72 entries = **8 rows × 9 columns**
(mainline `mt6779-keypad` single mode uses `row = key / 9`, `col = key % 9`).
Only rows 0,1,3,4 and columns 0,1,3,4,5 are populated: a physical **4×5**
matrix.

| Logical row | GPIO | Function |
| :---: | :---: | :--- |
| 0 | 92 | KPROW0 |
| 1 | 91 | KPROW1 |
| 3 | 25 | KPROW3 |
| 4 | 26 | KPROW4 |

| Logical column | GPIO | Function |
| :---: | :---: | :--- |
| 0 | 93 | KPCOL0 |
| 1 | 94 | KPCOL1 |
| 3 | 107 | KPCOL3 |
| 4 | 108 | KPCOL4 |
| 5 | 109 | KPCOL5 |

Decoded keymap (row, column → Linux keycode), from the stock array:

| Row | Col 0 | Col 1 | Col 3 | Col 4 | Col 5 |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 0 | `KEY_SEND` (0xe7) | `KEY_MENU` (0x8b) | `KEY_OK` (0x160) | `KEY_BACK` (0x9e) | `KEY_RIGHT` (0x6a) |
| 1 | `KEY_NUMERIC_POUND` (0x20b) | `KEY_9` (0x0a) | `KEY_6` (0x07) | `KEY_3` (0x04) | `KEY_LEFT` (0x69) |
| 3 | `KEY_0` (0x0b) | `KEY_8` (0x09) | `KEY_5` (0x06) | `KEY_2` (0x03) | `KEY_1` (0x02) |
| 4 | `KEY_SWITCHVIDEOMODE` (0xe3) | `KEY_7` (0x08) | `KEY_4` (0x05) | `KEY_DOWN` (0x6c) | `KEY_UP` (0x67) |

Additional keys:

- Volume-down: GPIO7, `gpio-keys` in the stock DT.
- Power and volume-up: MT6357 PMIC keys (`mtk-pmic-keys` in Android).

## PMIC, power and charging

| Item | Value |
| :--- | :--- |
| PMIC | MediaTek MT6357 (pwrap at `0x1000d000`) |
| Gauge | MT6357 gauge (`/sys/class/power_supply/mtk-gauge`) |
| Charger IC | **Halo HL7005** at I2C6 `0x6a` (`halo,hl7005`) |
| Charger type | MT6357 charger-type detection + MTK master/slave charger |
| USB | MT6765 USB 2.0, Type-C, extcon ID GPIO41, OTG GPIO11 |
| Battery | 3.8 V class, 4055 mV at analysis time, USB powered |

## Audio

| Item | Value |
| :--- | :--- |
| Codec | MT6357 internal codec |
| Speaker amp | **Awinic AW87391** at I2C3 `0x34` |
| Firmware | `/vendor/firmware/aw87xxx_acf.bin` (strings: Awinic AW87391) |
| Android controls | `Speaker_Amp_Switch`, `Ext_Speaker_Amp_Switch` |
| Mainline plan | start from `aw8738`/`aw87390`, verify with ACF |

## Connectivity

| Item | Value |
| :--- | :--- |
| Combo chip | MediaTek **MT6631** (`connac1x`, "soc1_0") |
| Wi-Fi | gen4m vendor driver (`wlan_drv_gen4m.ko`, `WIFI_RAM_CODE_soc1_0_1_1.bin`) |
| Bluetooth | `bt_drv_connac1x.ko`, `mt6631` FM patches |
| GPS | MT6631 GNSS (vendor) |
| Mainline plan | haretic gen4m staging driver + stock firmware; BT/GPS stretch |

## Sensors

| Item | Bus/address |
| :--- | :--- |
| Accelerometer | I2C1 `0x18` (`gsensor`) |
| Accelerometer #2 | I2C1 `0x26` (`gsensor_1`) |
| ALS/PS | I2C1 `0x48` (`alsps`) |
| Fingerprint | `goodix_fp` node in stock DT (not relevant to mainline) |

## Cameras — intentionally absent

Stock DT lists OV5693 / GC5005 / SP2509 and MTK imgsensor/ISP/CCU nodes. The
no-camera variant has no camera modules. The mainline board DTS therefore has
**no camera nodes at all**, and the config fragment disables every camera
subsystem. See `07-no-camera.md`.
