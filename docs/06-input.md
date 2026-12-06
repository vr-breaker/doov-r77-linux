# Input bring-up

## Keypad matrix

The R77 uses the MediaTek KPD block (`keyboard@10010000`,
`mediatek,mt6765-keypad` / `mediatek,mt6779-keypad`), not the Cat's custom GPIO
matrix driver.

The stock map has 72 entries (8×9). Mainline `mt6779-keypad` "single" mode
computes `row = key / 9`, `col = key % 9`, so keep `num-columns = <9>` to
preserve the stock indices. Only rows 0,1,3,4 and columns 0,1,3,4,5 are wired,
so `num-rows = <5>` is enough.

### Pins

```dts
&pio {
    keypad_pins: keypad-pins {
        pins-rows {
            pinmux = <PINMUX_GPIO92__FUNC_KPROW0>,
                     <PINMUX_GPIO91__FUNC_KPROW1>,
                     <PINMUX_GPIO25__FUNC_KPROW3>,
                     <PINMUX_GPIO26__FUNC_KPROW4>;
            output-low;
            bias-disable;
        };

        pins-cols {
            pinmux = <PINMUX_GPIO93__FUNC_KPCOL0>,
                     <PINMUX_GPIO94__FUNC_KPCOL1>,
                     <PINMUX_GPIO107__FUNC_KPCOL3>,
                     <PINMUX_GPIO108__FUNC_KPCOL4>,
                     <PINMUX_GPIO109__FUNC_KPCOL5>;
            input-enable;
            input-schmitt-enable;
            bias-pull-up = <MTK_PUPD_SET_R1R0_10>;
        };
    };
};
```

### Keymap

Generated from the stock `mediatek,kpd-hw-init-map` array (row-major, 9
columns). Unused entries are omitted; `matrix_keypad_build_keymap` leaves them
as `KEY_RESERVED`.

```dts
&keypad {
    pinctrl-names = "default";
    pinctrl-0 = <&keypad_pins>;
    keypad,num-rows = <5>;
    keypad,num-columns = <9>;
    linux,keymap = <
        MATRIX_KEY(0, 0, KEY_SEND)
        MATRIX_KEY(0, 1, KEY_MENU)
        MATRIX_KEY(0, 3, KEY_OK)
        MATRIX_KEY(0, 4, KEY_BACK)
        MATRIX_KEY(0, 5, KEY_RIGHT)
        MATRIX_KEY(1, 0, KEY_NUMERIC_POUND)
        MATRIX_KEY(1, 1, KEY_9)
        MATRIX_KEY(1, 3, KEY_6)
        MATRIX_KEY(1, 4, KEY_3)
        MATRIX_KEY(1, 5, KEY_LEFT)
        MATRIX_KEY(3, 0, KEY_0)
        MATRIX_KEY(3, 1, KEY_8)
        MATRIX_KEY(3, 3, KEY_5)
        MATRIX_KEY(3, 4, KEY_2)
        MATRIX_KEY(3, 5, KEY_1)
        MATRIX_KEY(4, 0, KEY_SWITCHVIDEOMODE)
        MATRIX_KEY(4, 1, KEY_7)
        MATRIX_KEY(4, 3, KEY_4)
        MATRIX_KEY(4, 4, KEY_DOWN)
        MATRIX_KEY(4, 5, KEY_UP)
    >;
    debounce-delay-ms = <32>;
    wakeup-source;
    status = "okay";
};
```

Verification: press each key and run `evtest`/`getevent -l`. The expected
logical keycodes are in `01-hardware.md`. If the physical layout feels
scrambled, do not "fix" the matrix blindly: the stock map is the hardware
truth; adjust the userspace T9 layout instead.

## PMIC keys

Live Android exposes `mtk-pmic-keys` with `KEY_VOLUMEUP` and `KEY_POWER`.
The MT6357 mainline `keys` node only has `key-power` and `key-home`; map the
"home" slot to `KEY_VOLUMEUP` pending a hardware check:

```dts
&mt6357_pmic {
    keys {
        mediatek,long-press-mode = <1>;
        power-off-time-sec = <0>;
        key-home {
            linux,keycodes = <KEY_VOLUMEUP>;
            wakeup-source;
        };
    };
};
```

If that produces the wrong event, move volume-up to a `gpio-keys` entry after
finding its GPIO in the stock `gpio_init_default` table.

## Volume-down GPIO key

```dts
gpio-keys {
    compatible = "gpio-keys";
    pinctrl-names = "default";
    pinctrl-0 = <&vol_down_pins>;

    key-volume-down {
        label = "volume_down";
        linux,code = <KEY_VOLUMEDOWN>;
        gpios = <&pio 7 GPIO_ACTIVE_LOW>;
        debounce-interval = <10>;
        wakeup-source;
    };
};
```

## Touch

The TLSC6x is register-compatible with the FT6x36 family and works with
mainline `edt-ft5x06` on the AGM M7 (same controller, I2C0 `0x38`).

```dts
&i2c0 {
    status = "okay";
    clock-frequency = <400000>;

    touchscreen@38 {
        compatible = "edt,edt-ft5306";
        reg = <0x38>;
        interrupt-parent = <&pio>;
        interrupts = <9 IRQ_TYPE_EDGE_FALLING>;
        reset-gpios = <&pio 174 GPIO_ACTIVE_LOW>;
        touchscreen-size-x = <480>;
        touchscreen-size-y = <640>;
        /* add touchscreen-inverted-x/y only after measuring */
        status = "okay";
    };
};
```

Pinctrl for I2C0 (stock uses GPIO82/83 in mode 1):

```dts
i2c0_pins: i2c0-pins {
    pins-bus {
        pinmux = <PINMUX_GPIO82__FUNC_SDA0>,
                 <PINMUX_GPIO83__FUNC_SCL0>;
        input-enable;
        bias-pull-up;
    };
};

touch_pins: touch-pins {
    pins-irq {
        pinmux = <PINMUX_GPIO9__FUNC_GPIO9>;
        input-enable;
        bias-pull-up;
    };
    pins-reset {
        pinmux = <PINMUX_GPIO174__FUNC_GPIO174>;
    };
};
```

## Text input

The Cat port's `cat-s22flip-multitap` is a good starting point, but the R77
keymap is different and the device has a T9-style keypad. Two options:

1. Port the Cat multitap daemon and remap the keys from `06-input.md`.
2. Use the `t9` input method from `nixos-agm-m7` (C, Wayland input-method-v2),
   which was written for exactly this class of keypad phone.

Acceptance: type a word with 2-9, cycle candidates with `*`/D-pad, space with
0, punctuation with 1, mode switch with `#`; Backspace works; no stuck keys.
