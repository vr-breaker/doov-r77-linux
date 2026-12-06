# LK / DTB findings (2026-12-05)

These findings come from the phone's own `expdb` log, read through mtkclient.
They explain why every early mainline boot stopped before a USB console.

## 1. LK has two DTBs

```
[LK_BOOT] lk_a name : lk_main_dtb
load_lk_dtb(): load lk_main_dtb dtb_img_size=103847
dtbo_total_len: 0x9e73
dtbo_size: 40499
dtb_overlay takes 8 ms
lk_dtb_init takes 14 ms
...
mblock_reserve-R ... dtb_kernel_addr_mb  0x47880000
mblock_reserve-R ... kernel_addr_mb      0x40080000
```

- `lk_main_dtb` lives inside the `lk_a` partition and is used by **LK itself**
  (display, charger, GPIO). It is 103 847 bytes.
- The **kernel** DTB is reserved separately at `0x47880000` and comes from the
  boot image `dtb` field.
- `dtbo_a` is applied as an overlay to the kernel DTB as well.

## 2. The kernel DTB must contain `__symbols__`

The first mainline boot images failed with:

```
ERROR: ufdt_overlay_do_fixups(): No node __symbols__ in main dtb.
boot image dtb_overlay fail
panic: ASSERT at app/mt_boot/bootargs.c:106: fdt_bootargs
```

LK aborts before loading/jumping to the kernel if it cannot apply the
overlay. Compiling the board DTB with `dtc -@` adds `__symbols__`:

```make
DTC_FLAGS_mt6762-doov-r77 := -@
```

This alone removed the `fdt_bootargs` panic.

## 3. The stock `dtbo_a` references 39 labels missing from mainline

Applied to a pure mainline DTB, the stock overlay fails. The missing labels:

```
accdet audgpio camera_af_hw_node charger chosen consys dsi_te extcon_usb
flashlights_main gpio gpio3 gpio_usage_mapping gse_1 i2c7 i2c8 i2c9
kd_camera_hw1 lcm_pinctrl main_pmic md1_sim1_hot_plug_eint
md1_sim2_hot_plug_eint md_auxadc msdc1_ins mt_pmic_vcama_ldo_reg
mt_pmic_vcamd_ldo_reg mt_pmic_vcamio_ldo_reg mt_pmic_vldo28_ldo_reg
mt_pmic_vsim1_ldo_reg mt_pmic_vsim2_ldo_reg mtk_charger_type odm
otg_iddig pdc pe2 pe4 pmic_clock_buffer_ctrl pmic_codec
rt9465_slave_chr touch
```

`kernel/mt6762-doov-r77.dts` now adds labels/stubs for all of them. With this,
`fdtoverlay -i board.dtb -o merged.dtb stock-overlay.dtb` succeeds offline,
and the merged DTB keeps the mainline nodes (USB, keypad, touch, panel,
memory, clock/pinctrl providers).

## 4. Root cause found: LK panics in `platform_fdt_scp`

The preloader persists the previous boot's preloader + LK log into the
`expdb` partition (`PL_LOG_STORE: /* write preloader/lk log ... */`), so the
failed LK boot can be read back offline.  The last log ends with:

```
[8341]  mem_start=0x40000000 mem_sz=0xc0000000
[8341]  mem_reg_property ...
[8343] [set_fdt_emi_info] get_path_offset fail
[8343] ERROR: EMI info incorrect
[8344] ERROR: PLL info incorrect
[8347] PASS memory DTS node
[8349] [SCP] platform_fdt_scp: getting node from dtb fails
[8349] panic (caller 0x4801c37b): ASSERT at (app/mt_boot/mt_boot.c:997): 0
```

LK loads and decompresses the kernel to `0x40080000` (confirmed: the bytes
there are exactly our arm64 `Image`), then aborts **before jumping** because
`platform_fdt_scp()` cannot find the `mediatek,scp` node in the kernel DTB.
This is why no kernel marker/console ever appeared.

Fix: `kernel/mt6762-doov-r77.dts` now carries the stock vendor
`scp@10500000` node (`compatible = "mediatek,scp"`, `scp_sramSize`,
`scp_mem_key`, ...).  Mainline's `mtk_scp` driver only matches
`mediatek,mt8183-scp`/`mt8186`/`mt8188`/`mt819x`, so it ignores this node;
it exists purely to satisfy the LK fixup.

## 5. What still fails

Even with the overlay applying, LK shows DSI `SLEEPOUT_DONE` timeouts and the
phone ends in a reboot loop. The kernel/DTB loads were **not** observed at
`0x40080000`/`0x47880000` after the failure; that RAM contained other code.
So LK is likely resetting during display/watchdog or immediately after the
jump, before the kernel reaches USB init.

A `ramoops` node was added at LK's reported pstore region
(`0x47c90000`, size `0xe0000`). Reading that region after a failed boot
returned ARM code, not a pstore record, so the reported address is not a
directly readable physical pstore base (or LK/ATF reuse it).

## 5. Next debugging steps (in order)

0. **Re-test with the SCP node** (done above).  If LK still aborts, read the
   next expdb LK log to find the next `ASSERT`.
1. **UART0**: use the phone's UART0 test pads (`0x11002000`, 921600 8N1).
   This is the only reliable way to see the first kernel lines and LK's
   final jump.
2. **Correct pstore address**: inspect LK's `RAM_CONSOLE`/`mrdump` layout and
   reserve the real physical pstore region, or patch LK to pass a known
   `ramoops` node. The `pstore_addr` string in the LK log is not sufficient.
3. **LK patch to skip display init** for mainline boots: LK's DSI polling may
   be blocking/resetting. A small LK patch that keeps the panel as initialized
   by preloader (or times out faster) may let the kernel be reached.
4. **U-Boot second stage**: the AGM M7 (MT6739) uses U-Boot from `boot` to
   provide extlinux/fastboot and a proper DTB handoff. If building an MT6765
   U-Boot is feasible, it is a cleaner long-term boot path than patching LK.
5. **Do not replace `lk_main_dtb` again**: it breaks LK's own display/charger
   init and does not solve the kernel handoff.

## 6. Safe state

Stock `lk_a`, `boot_a`, `dtbo_a`, `vbmeta_a` are restored; Android boots.
Keep the stock `boot_b`/`dtbo_b`/`vbmeta_b` untouched.


## 7. Solved: LK ATAG panic was a stale `/chosen` offset

LK's `target_atag_imix_r()` writes `val` into
`/soc/.../pmic_auxadc/imix_r`, then sets `atag,imix_r` on `/chosen` using an
offset cached before the insertion.  In a mainline-style DTB `/chosen` comes
*after* `/soc`, so inserting `imix_r.val` shifts `/chosen`; the cached offset
becomes stale, `fdt_setprop` fails and LK hits `ASSERT(0)` at
`app/mt_boot/mt_boot.c:1079`.

The stock vendor DTB has `/chosen` *before* `/soc`.  Moving the board DTS
`chosen` node ahead of the `mt6765.dtsi` include fixes it.  Also renamed the
memory node to `/memory` (no unit address) to match stock.

With that change **LK jumps to the kernel**: the head.S marker
`0xd00f1234` appears at `0x47a00000` and the in-RAM console at `0x47a01000`
contains `Linux version 7.4.0-rc5 ...`.

### In-RAM kernel console (bring-up)

`drivers/char/doov_memcon.c` mirrors printk into
`0x47a01000` (magic `MCN1`, length, then text) and `head.S` writes the marker
at `0x47a00000`.  Read it through BROM after a failed boot:

```
mtk.py --preloader preloader-r77.bin da peek 0x47a00000 0x40000 --filename bootdbg.bin
```

The buffer must stay out of the loader's `DBGC` region
(`0x47c90000..0x47d70000`).

## 8. Kernel bring-up status

The kernel gets to `clocksource: Switched to clocksource arch_sys_counter`
and then RCU stalls.  Early fixes applied:

- removed the GIC node's self-referential `interrupt-parent` (it broke
  `of_irq_init` for sysirq/cirq);
- `chosen` ordering and `/memory` naming as above.

Next: re-check the in-RAM log after the GIC fix; if it still stalls, look at
the clock/pwrap/pinctrl initcalls and try `nosmp`/`maxcpus=1`.


## 9. Kernel reaches userspace

With the handoff fixed and `nosmp`, the kernel completes all driver
initcalls (stage 8) and runs `/init` from the initramfs:

```
[    0.412] Run /init as init process
```

The first remaining blocker was USB: MUSB failed with
`DMA controller not set` / `musb_init_controller failed` because the kernel
was built without `CONFIG_MUSB_PIO_ONLY`.  Enabling `CONFIG_MUSB_PIO_ONLY`
lets the MTK glue run in PIO mode and provide a UDC for the initramfs ACM
gadget.

SMP is still disabled (`nosmp`) because the big cluster (CPU4-7) stalls RCU;
to be debugged after the console works.


## 10. Milestone: mainline boot + USB ACM shell

With the LK handoff fixed and `nosmp`, the mainline kernel reaches userspace
and the initramfs binds a CDC-ACM gadget:

```
[0.412] Run /init as init process
[0.43 ] DOOV: acm function ok
[0.43 ] DOOV: udc=[musb-hdrc.3.auto]
[0.43 ] DOOV: UDC bind ok
[0.43 ] DOOV: ttyGS0=yes
```

Host side: `1d6b:0104` + `/dev/ttyACM0`, and a busybox shell prompt `~ #`.

Required fixes for this step:
- `CONFIG_MUSB_PIO_ONLY=y` (the MTK glue has no DMA ops);
- keep PID 1 alive in a respawn loop (do not `exec` the ttyGS0 shell as PID 1;
  otherwise closing the host port kills init and panics);
- initramfs logs to `/dev/kmsg` so the in-RAM console sees it.

## 11. Remaining blocker: firmware watchdog reset

The phone resets ~8-10 s after boot (host sees `error -71` then the MTK
preloader), with no Linux panic in the in-RAM log. It still resets without
any USB interaction. This looks like the ATF/RGU boot watchdog
(`[RGU-ATF]` in the LK/ATF logs); the mainline `mtk_wdt` driver's ping did
not satisfy it and disabling the driver leaves an even shorter timeout.
The vendor kernel presumably disables it via an SMC.

Next candidates:
1. find/implement the ATF WDT-disable SMC (or patch LK to keep it disabled);
2. keypad: `mt6779-keypad: IRQ index 0 not found` (add `interrupts` /
   `interrupt-names` as the mainline binding expects);
3. SMP: the big cluster (CPU4-7) stalls RCU; needs the MT6765 CPU
   power/clock (MCUPM/SPM) handling;
4. display: panel/DRM not probed yet (LK logo remains).

## 12. Reset root cause: ATF/RGU watchdog (expdb evidence)

The stock `expdb.bin` is not only an LK log: it also contains the last ATF
ring buffer.  Grepping it for `[ATF]` shows the previous stock boot ending
with the RGU watchdog reset path:

```
[ATF](4)[102.49] INFO:    [RGU-ATF] MODE:0xfd
[ATF](4)[102.49] INFO:    [RGU-ATF] LENGTH:0xf800
[ATF](4)[102.49] INFO:    [RGU-ATF] STATUS:0x20080000
[ATF](4)[102.49] INFO:    [RGU-ATF] COUNTER:0xf01b1
[ATF](4)[102.49] INFO:    [RGU-ATF] disable pwrap before wdt reset
[ATF](4)[102.50] INFO:    pmic wrap disable
[ATF](4)[102.50] INFO:    [RGU-ATF] wait for system reset
```

Decoding the toprgu register layout from `drivers/watchdog/mtk_wdt.c`:

- `MODE = 0xfd` => `EN(0) | EXRST_EN(2) | IRQ_EN(3) | AUTO_START(4) |
  IRQ_LEVEL_EN(5) | DUAL_EN(6)` — **dual mode**;
- `LENGTH = 0xf800` => `0xf800 >> 5 = 1984`; `1984 * 512 / 32768 = 31 s`;
- so the AP/RGU watchdog barks at ~15.5 s and resets at ~31 s.

In dual mode a reload of `WDT_RST` alone is not enough if the latched bark
IRQ is never deasserted; `mtk_wdt_isr()` toggles `IRQ_LEVEL_EN` to clear it.
`kernel/doov_memcon.c` now (a) logs `MODE/LENGTH/STATUS` at boot, (b) clears
`WDT_MODE_EN`, and (c) still pets + deasserts the bark IRQ from a thread so a
re-armed watchdog cannot reset us.

ATF keeps its ring buffer in DRAM at **`0xbff44000`** (128 KiB), with the
crash flag at **`0xbff3002c`** (`atf_log_buf_addr`/`atf_crash_flag addr` in
the LK log).  After a warm reset this can be peeked through BROM to see the
last ATF messages.

Diagnostic markers added at the top of the bootlog carve-out
(`0x47a00000..0x47a3ffff`), decoded by `scripts/dump-ramlog.py`:

| offset | content |
| :--- | :--- |
| `0x47a3f000` | unary "DOOV" stage counters |
| `0x47a3f100` | last initcall pointer (+ inverted copy) |
| `0x47a3f200` | heartbeat magic `OHDB`, seq, ktime, wdt ping count |
| `0x47a3f300` | panic marker `PAN1` + ktime |

Heartbeat sequence keeps incrementing while the CPU runs; if it stops well
before the reset, the CPU hung, if it runs to the reset the reset was
external (watchdog/PMIC).

## 13. Keypad IRQ: mainline CIRQ has no MT6765 support

`platform 10010000.keyboard: deferred probe pending: mt6779-keypad: IRQ
index 0 not found` was not a binding-cell problem.  `of_irq_init` logged:

```
OF: of_irq_init: Failed to init /soc/interrupt-controller@10204000 ...
```

that node is CIRQ.  The mainline `drivers/irqchip/irq-mtk-cirq.c` match
table only knows mt2701/mt8135/mt8173/mt8192, so `of_match_node()` returns
NULL and the domain never registers — every child IRQ translation fails.

The stock DT does **not** route the keypad through CIRQ:

```
keypad: kp@10010000 {
    compatible = "mediatek,kp";
    interrupts = <0x00 0xb4 0x02>;   /* GIC SPI 180, edge falling */
};
```

so the mainline node now uses that plain SPI (CIRQ is only needed for edge
wake from suspend, which is not implemented yet).

## 14. Display console: LK framebuffer handoff

`expdb` confirms the DDP scanout buffer:

```
mblock_reserve-R start: 0x7efe0000, sz: 0x420000 map:0 name:framebuffer
mblock_reserve-R start: 0x7deb0000, sz: 0x12c000 name:display-others_logo_fb-addr
[lk logo] mt_disp_config_fb_layer, addr = 0x7efe0000
```

`0x12c000 = 480 * 640 * 4`, so the panel is 480x640 portrait with a 1920-byte
stride.  The board DTS reserves `0x7efe0000` and adds a
`simple-framebuffer` node; `CONFIG_FB_SIMPLE` + `FRAMEBUFFER_CONSOLE` draw
fbcon over the LK logo without re-initialising MMSYS/DSI.
