# Why this is not a Cat S22 Flip port

| Subsystem | Cat S22 Flip | DOOV R77 | Reusable? |
| :--- | :--- | :--- | :--- |
| SoC | Qualcomm QM215 (MSM8917 family) | MediaTek MT6762/MT6765 | **No** |
| Boot chain | Qualcomm aboot + `lk2nd` | MediaTek LK, Android boot v2 | **No**, but boot-image format is standard |
| CPU | 4× Cortex-A53 | 8× Cortex-A53 (2 clusters) | No |
| GPU | Adreno 308 (`drm/msm` + Freedreno) | PowerVR GE8320 (vendor DDG) | No |
| Display | `drm/msm` MDP5 + ST7701S | MTK MMSYS/DSI + R61318 | No |
| Touch | Chipsemi CHSC5448 (I2C) | Telink TLSC6x (FT6x36) | No, but generic `edt-ft5x06` works |
| Keypad | 5×5 GPIO matrix, custom driver | MTK KPD 4×5 matrix | No; reuse multitap/T9 ideas only |
| PMIC | Qualcomm PM8916 | MediaTek MT6357 | No |
| Charger | PM8916 LBC + WUSB3801 | HL7005 + MT6357 charger-type | No |
| Audio | QDSP6 + PM8916 + AW88194 | MT6357 codec + AW87391 | No |
| Wi-Fi | Qualcomm WCN36xx | MediaTek MT6631 (gen4m) | No |
| Modem | Qualcomm MSS + BAM DMUX | MediaTek MD1 + CCCI | No |
| Cameras | GC5035/GC02M2 (working) | **none (no-camera variant)** | No; must stay off |

## Reusable from the Cat repository

- Repository layout, docs style, `sources.lock`/verify-sources approach.
- `scripts/mk-bootimg.sh` shape (adapted to boot v2 + appended DTB).
- `pmos/device-cat-s22flip` package layout: `deviceinfo`, `APKBUILD`, initd,
  udev rules, UCM/session wrappers.
- The native Rust shell and keypad-first UI, if made generic:
  - 480×640 layout is identical.
  - Keypad multitap/T9 logic.
  - Small-screen quick settings, lists, dialer, messages, clock, calculator.
- Documentation habits: measure every claim, keep a logbook, verify dumps.

## Not reusable

- `kernel/qm215-cat-s22flip.dts`, `cat-s22flip.config`, all `kernel/drivers`
  (panel/ST7701, cover, keypad, GC5035/GC02M2, AW88194, CHSC5x).
- `lk2nd` packaging and `extlinux.conf` boot; the R77 LK boots Android images.
- `drm/msm`, `wcn36xx`, `btqcomsmd`, QDSP6/PM8916, `qcom-camss`.
- Any Qualcomm firmware, modem, rmtfs/tqftpserv stack.

## Actual technical basis

1. **haretic/android-kernel-mt6765-rabbitr1** — Linux 7.3.6 fork containing the
   MT6765 SoC support that is missing from mainline: `mt6765.dtsi`, MT6765
   clock/pinctrl/PM-domain drivers, MTK DRM/DSI/DPI, MT6357 regulator/gauge,
   `mt6779-keypad`, MTK SD, MTU3 USB, MT6765 audio, CCCI and gen4m staging.
2. **itsvic-dev/linux-mt6739 + nixos-agm-m7** — a mainline MT6739 keypad phone
   with the same class of display (LK handoff), TLSC6x touch, HL7005 charger,
   MT6357 PMIC, and a T9 input method. It is the closest proven low-end MTK
   feature-phone bring-up.
3. **Stock R77 DTBO / vendor** — board wiring, pinmux, keymap, charger, amp,
   sensors, panel reset/bias, and firmware.

The port therefore takes the MT6765 SoC support from (1), the keypad-phone
bring-up strategy from (2), and the board wiring from (3).
