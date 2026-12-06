# Display bring-up

## What stock does

The stock boot chain initializes the panel in LK using the `l283_r61318` LCM
driver, then the kernel's MTK fbdev/LCM stack takes over. The DTBO only carries
the name and the framebuffer atag:

```dts
fragment@0 {
    target = <&chosen>;
    __overlay__ {
        atag,videolfb-lcmname = "l283_r61318_dsi_vdo_qhd640960";
        atag,videolfb-fps = <0x1770>;        /* 6000? project-specific */
        atag,videolfb-vramSize = <0x17bb000>;/* ~24.9 MiB */
    };
};
```

The visible Android mode is **480×640 @ 60 Hz**. Product listings describe a
2.8" 640×480 IPS panel mounted portrait, which matches a 480×640 portrait mode.

## Mainline display block (haretic MT6765 tree)

- `mmsys` at `0x14000000`, `mutex`, `ovl0`, `rdma0`, `color0`, `ccorr0`,
  `dither0`, `dsi` at `0x14014000`, `dsi_phy` at `0x11c80000`.
- `compatible = "mediatek,mt6765-mmsys"`, `"mediatek,mt6765-dsi"`.
- The DSI driver has explicit `mt6765_regs` timing handling.
- `panel@0` on the DSI bus with `compatible = "doov,r77-panel"`.

## First version: LK handoff

The safest path is to not reinitialize the panel:

1. In the panel driver's `prepare()`, read the reset GPIO but do **not** drive
   it if LK left it released and the panel is already displaying.
2. Optionally read DCS power mode; if sleep-out + display-on are set, skip the
   init sequence.
3. Start `mtk_dsi` in video mode at 480×640, 2 lanes, 60 Hz.
4. Keep the backlight at the LK level until `pwm-backlight` probes.

This is how the AGM M7 port gets a working display ("uses the bootloader's
panel setup") and how the rabbit R1 driver's `lk_handoff` works.

Mode candidates (from the rabbit R1 480×640 panel, same class of timing):

```c
.clock        = 22096,   /* 60 Hz: 540 * 682 * 60 / 1000 */
.hdisplay     = 480,
.hsync_start  = 500,
.hsync_end    = 520,
.htotal       = 540,
.vdisplay     = 640,
.vsync_start  = 666,
.vsync_end    = 668,
.vtotal       = 682,
```

The stock panel may use different porches; if the image is shifted or blank,
try the values from the stock LCM driver. Do not guess the lane rate: the
MT6765 DSI PHY driver derives it from the mode clock and lane count.

## Second version: real R61318 init

The stock kernel contains the `l283_r61318` LCM driver. Extract:

- `lcm_init_cmd` / `lcm_init_setting` tables from the 4.19.191 `vmlinux`
  (the kernel Image is uncompressed after `zcat`; the LCM strings are at file
  offset ~`0x146e917` and the driver has `[ST7003]`-style messages);
- the panel width/height and DSI timing from the same driver;
- the reset/bias sequence (GPIO45, GPIO172, GPIO173).

A Raydium R61318 reference init sequence exists in the Qualcomm msm tree
(`dsi-panel-r61318-hd-video.dtsi`, 720×1280). It is a **different resolution**
but the same command family (`B0/B3/B6/C0/C1/C3/C8/CA/...`). Use it only as a
cross-check, not as the R77 sequence.

## Backlight

Stock uses the MTK display PWM, not a PMIC/MT6370 backlight:

```dts
backlight: backlight {
    compatible = "pwm-backlight";
    pwms = <&pwm1 0 1000000>;      /* #pwm-cells = <2> on MT6765 */
    brightness-levels = <0 4 8 ... 255>;
    default-brightness-level = <...>;
    power-supply = <&mt6357_vldo28_reg>; /* verify */
};
```

`pwm1` is `mediatek,mt6765-disp-pwm` at `0x1100e000`, clocked from
`CLK_IFR_DISP_PWM`/`CLK_TOP_DISP_PWM_SEL`, power domain `DISP`.

If the first mainline boot shows a black panel but the LK splash was visible,
the backlight is probably still on and the DSI mode is wrong, not the panel
power.

## Acceptance checklist

- [ ] LK splash remains visible while the kernel boots (handoff).
- [ ] A mainline frame (logo/console) replaces it.
- [ ] 480×640 mode reported by `modetest`/`drm_info`.
- [ ] Backlight sysfs changes brightness.
- [ ] No blank after 10 min; no ESD/underflow errors in `dmesg`.
- [ ] Screen off/on (DPMS) works; panel resumes after suspend.
