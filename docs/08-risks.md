# Risks and honest expectations

## High risk

1. **Display is the hardest part.** Mainline MT6765 DSI exists only in the
   community `haretic` tree, not upstream. The R61318 panel init sequence is
   not public; the first version relies on LK handoff. If the panel resets or
   the DSI link cannot restart without losing sync, the screen stays blank
   until the init sequence is extracted.
2. **Modem calls/SMS will not work initially.** The MT6765 modem is a closed
   MD1/CCCI stack. The closest reference (AGM M7, MT6739) reached data-only LTE
   with a custom CCCI driver and ModemManager plugin; calls/SMS were not done.
   A mainline R77 may end up as a Wi-Fi/UI device first.
3. **Wi-Fi/BT MT6631 is a vendor staging driver.** The haretic tree has gen4m
   support, but firmware/NVRAM come from the stock `vendor` partition and the
   bring-up is fragile. BT/GPS may remain unsupported (as on the AGM M7).
4. **No mainline GPU.** PowerVR GE8320 needs the vendor RGX DDK. Until it runs,
   use pixman/software rendering; a 480×640 screen is usable but not smooth.
5. **eMMC/rootfs.** `mtk-sd` support for MT6765 is reported as partial. The
   first rootfs should be on microSD or an initramfs; do not assume the Android
   `userdata` is mountable (it may be FBE-encrypted).

## Medium risk

6. **Keypad mapping.** The stock map is a scrambled 8×9 logical matrix. A wrong
   `num-rows/num-columns` silently maps the wrong keys. Use the decoded table
   and verify every key with `evtest`.
7. **Touch orientation.** TLSC6x via `edt-ft5x06` may need X/Y swap or
   inversion on this panel. Measure before adding quirks.
8. **Charger.** HL7005 has a driver in the MT6739 tree but the R77 wiring
   (I2C6, no IRQ in the stock DT) differs. Charging may be limited until the
   driver is adapted.
9. **Panel bias.** GPIO172/173 control the bias rails. If mainline resets the
   panel without enabling them in the right order, the panel can latch off.
10. **Audio.** AW87391 is not the same as AW87390/AW8738; the register map must
    be checked against the ACF blob before enabling the speaker.

## Low risk / known

11. **AVB/vbmeta.** Bootloader is unlocked and `secure: no`, so a custom boot
    image should boot. If verification still blocks, flash `vbmeta_a` with
    `--disable-verity --disable-verification`; keep the stock copy.
12. **DTBO overlay.** The stock overlay targets stock phandles; applying it to
    mainline can fail or corrupt nodes. Use a no-op dtbo during bring-up.
13. **RTC year.** MT6357 RTC may report a wrong year (base-year mapping); fix
    later, not a boot blocker.
14. **No camera is a feature, not a bug.** Any camera symbol/service that slips
    in must be removed; it can hang boot on an unpopulated bus.

## Stop conditions

- No USB console after two boot-image variants (different base/offsets, DTB
  vs DTBO, initramfs vs none): stop and debug the boot image, do not keep
  flashing.
- Panel still blank after LK handoff + correct mode + backlight: stop display
  work and extract the stock init sequence before more attempts.
- Any sign of preloader/partition-table damage: stop immediately; do not flash
  `preloader`, `lk`, `seccfg`, or GPT.

## What "done" realistically looks like

A successful first release is:

- boots mainline from `boot_a` with USB serial/network;
- 480×640 display + backlight;
- full keypad + touch + PMIC keys;
- postmarketOS rootfs on microSD/userdata;
- keypad-first UI, Wi-Fi if the MT6631 bring-up succeeds;
- no camera, ever;
- modem data as a stretch goal, calls/SMS explicitly out of scope until proven.
