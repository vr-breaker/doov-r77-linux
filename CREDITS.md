# Credits

- **haretic/android-kernel-mt6765-rabbitr1** — mainline MT6765 SoC support
  (clocks, pinctrl, DRM/DSI, PMIC, keypad, audio, CCCI, gen4m staging).
  Linux 7.3.6 fork, pinned in `sources.lock`.
- **itsvic-dev/linux-mt6739** and **itsvic-dev/nixos-agm-m7** — AGM M7
  (MT6739) mainline keypad-phone port: TLSC6x via `edt-ft5x06`, HL7005 charger,
  MT6357 PMIC, LK panel handoff, T9 input method, modem/CCCI notes.
- **postmarketOS / pmaports** — device package conventions, initramfs, userspace.
- **Cat S22 Flip (QM215) port** — repository structure, docs
  discipline, keypad-first UX ideas, small-screen UI, boot-image tooling shape.
- **DOOV / MediaTek stock firmware** — board DTBO, vendor configs, firmware,
  and the GPL'd 4.19.191 kernel whose LCM/keypad/charger behaviour this port
  reproduces.
- **DumberOS** — the current Android GSI, used only as a live-hardware
  reference (keypad, touch, display, charger, no-camera configuration).

Vendor DT snippets and stock kernel config are from the device's own firmware;
they remain under their original licenses.
