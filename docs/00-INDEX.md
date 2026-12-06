# DOOV R77 (no camera) mainline port — documentation index

| Document | Contents |
| :--- | :--- |
| [`../README.md`](../README.md) | Overview, status, layout, build, flashing safety |
| [`../PLAN.md`](../PLAN.md) | Phased plan with exit criteria and the no-camera invariant |
| [`01-hardware.md`](01-hardware.md) | Measured SoC/display/touch/keypad/PMIC/audio/connectivity |
| [`02-partitions-and-boot.md`](02-partitions-and-boot.md) | GPT, super layout, stock boot image, packaging, recovery |
| [`03-soc-vs-cat.md`](03-soc-vs-cat.md) | Why the Cat S22 Flip (QM215) is not reusable |
| [`04-roadmap.md`](04-roadmap.md) | Execution gates, commands, expected logs, rollback |
| [`05-display.md`](05-display.md) | R61318 DSI panel, LK handoff, PWM backlight, init extraction |
| [`06-input.md`](06-input.md) | Keypad matrix/keymap, PMIC keys, TLSC6x touch, T9 |
| [`07-no-camera.md`](07-no-camera.md) | No-camera kernel/DT/rootfs rules and build guard |
| [`08-risks.md`](08-risks.md) | Risks, stop conditions, realistic first-release scope |
| [`09-logbook.md`](09-logbook.md) | Chronological analysis/build log |
| [`10-build-notes.md`](10-build-notes.md) | Primary vs proof-of-concept build, tooling requirements |
| [`11-flash-test.md`](11-flash-test.md) | Flash/RAM-boot/recovery commands for the first tests |
| [`12-pmos-rootfs.md`](12-pmos-rootfs.md) | pmbootstrap/rootfs layout, userspace, no-camera check |
| [`13-recovery.md`](13-recovery.md) | Key combos, BROM, restoring stock partitions, ADB authorization |
| [`14-lk-dtb-findings.md`](14-lk-dtb-findings.md) | LK DTB handoff, `__symbols__`, overlay stubs |
| [`15-usb-console.md`](15-usb-console.md) | USB EP0 log function, vendor PHY/MUSB ports, current blocker |
| [`reference/doov-r77-dtbo.dts`](reference/doov-r77-dtbo.dts) | Decompiled stock DTBO (board wiring truth) |
| [`reference/doov-r77-stock-soc.dts`](reference/doov-r77-stock-soc.dts) | Decompiled stock base MT6765 DTB |
| [`reference/stock-kernel.config`](reference/stock-kernel.config) | Stock 4.19.191 kernel config |

## Key facts in one screen

- SoC: **MediaTek MT6762V/CB, MT6765 platform**, 8× A53, 3 GB RAM, 32 GB eMMC.
- Not a Qualcomm QM215; the Cat S22 Flip DTS/kernel/lk2nd are not reusable.
- Display: 480×640 DSI video, 2 lanes, R61318; LK initialises it.
- Touch: Telink TLSC6x at I2C0 0x38 → mainline `edt-ft5x06`.
- Keypad: MTK KPD 4×5 physical / 8×9 logical; 20 keys.
- PMIC MT6357; charger HL7005; amp AW87391; Wi-Fi/BT MT6631.
- Cameras: none; all camera nodes/drivers/services must stay off.
- Boot: stock LK, unlocked, Android boot image v2 with a DTBO-wrapped DTB.

## Current state

Mainline 7.4-rc5 boots through the stock LK to an on-screen Alpine menu.
Display/fbcon and keypad work, the watchdog is disarmed, and the eMMC GPT is
visible. Still blocked: reliable USB control transfers (MUSB EP0/SET_ADDRESS),
SMP (PSCI `CPU_ON` needs SPM/SSPM firmware), and the PMIC parent IRQ. See the
status table in [`../README.md`](../README.md) and the history in
[`09-logbook.md`](09-logbook.md).
