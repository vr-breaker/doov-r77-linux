# USB kernel-log console (EP0-only)

The R77's MT6765 MUSB gadget data path can wedge the CPU when bulk
endpoints carry traffic, while EP0 enumeration is reliable.  The bring-up
image therefore exposes two independent USB facilities:

1. `doovlog` — a vendor-specific function with **no endpoints**.  The host
   pulls the live kernel-log ring with vendor control requests on EP0.
   This works even when the bulk path is broken.
2. `acm` — an optional CDC-ACM port (`ttyGS0` on the phone,
   `/dev/ttyACM0` on the host).  The initramfs only instantiates it when
   `/etc/doov-acm` exists (i.e. built with `WITH_ACM=1`), and the shell is
   started on demand from the on-screen menu, so the default boot makes no
   bulk traffic at all.

## Kernel side

`kernel/doov_memcon.c` keeps the last 512 KiB of console output in a
circular buffer (`doov_log_ring`) in addition to the fixed BROM-readable
`MCN1` buffer.  Exported helpers:

```c
u64  doov_log_head_get(void);
size_t doov_log_read(u64 pos, void *dst, size_t len);
```

`kernel/f_doovlog.c` registers the `doovlog` configfs function.  Protocol
(`bmRequestType = 0xc1`, vendor, interface, `wIndex` = interface number):

| Request | `wValue` | Payload |
| :--- | :--- | :--- |
| `0x01` INFO | 0 | 36 bytes: magic `DLG1`, chunk size, head, tail, base, ring size (all LE) |
| `0x02` READ | chunk index relative to `base` | up to chunk-size log bytes |

The chunk is one EP0 packet (64 bytes), the transfer size that
enumeration has already proven on this controller.

## Host side

```bash
# one-shot: last 256 KiB of kernel log
scripts/usb-dmesg.py --tail 262144 > /tmp/doov-dmesg.txt

# live follow while using the phone
scripts/usb-dmesg.py --follow | tee /tmp/doov-live.log
```

The script talks raw usbfs ioctls (`USBDEVFS_CONTROL`), no pyusb needed.
It finds the device by `idVendor=0e8d idProduct=201d`, picks the
class-`0xff` interface, and needs write access to `/dev/bus/usb/...`.
The existing `99-mtk.rules` (`idVendor == 0e8d` → mode 0666) covers it.

## Getting an interactive ACM shell

Build the initramfs with the ACM function:

```bash
WITH_ACM=1 sh scripts/mk-usbconsole-initramfs.sh
RAMDISK=out/rootfs-usbconsole.cpio.gz ./scripts/mk-bootimg.sh
```

After boot, press **0** in the on-screen menu to start `/bin/sh` on
`ttyGS0`; the host then opens `/dev/ttyACM0`.  Keep the EP0 reader as the
fallback if the MUSB bulk OUT path wedges.

## 2026-12-06 — status: EP0 channel works, controller wedges

Implemented and tested on hardware:

- `kernel/f_doovlog.c`: configfs function `doovlog` with **zero endpoints**;
  serves the 512 KiB console ring via vendor control requests on EP0
  (INFO/READ, 4 KiB max per transfer).
- `scripts/usb-dmesg.py`: raw usbfs fetcher (no pyusb).
- `scripts/mk-usbconsole-initramfs.sh`: Alpine image that binds `doovlog`
  (optionally `acm`) and keeps MUSB runtime-active.

Result: the gadget enumerates as `0e8d:201d`, the class-`ff` interface
appears, and a first fetch successfully returned **4928 bytes of the kernel
log** over EP0.  The ring/protocol is correct.

The blocker is the MT6765 MUSB controller itself: after a limited number of
control transactions (often during enumeration, at the config or string
descriptor) the CPU hard-locks with IRQs off.  Observed with:

- 64-byte and 4096-byte EP0 chunks (same behaviour),
- high speed and forced full speed (`maximum_speed = USB_SPEED_FULL`),
- MUSB runtime suspend forbidden (`pm_runtime_forbid`),
- the unbounded `SVDRXPKTRDY` wait bounded + FIFO flush (never triggered),
- the vendor `u2_phy_data@1ac` eFuse `intr` HS-termination calibration wired
  into `u2port` (mainline tphy does read it, but it did not fix the wedge).

The host logs show the device stopping mid-configuration
(`unable to read config index 0 ... -110`) followed by xHCI/EHCI `-71`
errors and port power-cycles.  This is a MUSB/PHY data-path problem, not a
gadget-protocol problem; it needs the vendor MUSB/PHY register sequence.

Fallback tested: writing `dmesg` to raw `userdata` from Linux froze in the
MSDC data path before any block reached flash (the read-back sector is all
zeros), and mtkclient `da peek` (DRAM) does not handshake on this device
(`Wrong magic`); partition read/write with mtkclient (`rs`/`w`) does work.

Stable image restored: `out/boot-stable-menu.img` (RAM Alpine menu, no USB
gadget).  The EP0 image is kept as `out/boot-usb-ep0-phy.img`.

## 2026-12-06 — vendor MT6765 USB port (ALPS) and result

Ported from the public ALPS MT6761/6763/6765 kernel
(`mediatek-android-development/android_kernel_mediatek_mt6761-62-4.9`,
`drivers/misc/mediatek/usb20/`):

- `kernel/musb-mt6765-phy.c` (new): the vendor
  `usb_phy_poweron()` + `usb_phy_recover()` sequence, HS slew-rate
  calibration (`hs_slew_rate_cal`), `RG_USB20_PHY_REV=0x40`,
  force-device-mode, `DISCTH` max, and `RG_USB20_INTR_CAL` from eFuse
  index 107 (`u2_phy_data@1ac`, `nvmem-cell-names = "u2_phy"`).
- PERICFG USB-IP reset (bit 29 of `0x10003000`), as in the vendor
  `musb_otg_reset_usb()`.
- USB top mux parent forced to `UNIVPLL3_D4` (`clk_set_parent`), as the
  vendor `usb_prepare_clock()` does.
- EP0 `SVDRXPKTRDY` wait matched to the vendor: 500 x `mdelay(1)`, no
  FIFO flush (the earlier 10 ms + flush was wrong).

All of it runs (the build/DT are clean), but the controller still wedges at
the **config-descriptor** control transfer, both with the cable attached at
boot and when hot-plugged after boot.  The phone itself is healthy without
USB.  Remaining suspects: the vendor MUSB FIFO table / double-buffering and
`num_eps=16`, VBUS/extcon handling, or other MUSB-core differences that the
single-file ports do not cover.

Stable image (RAM Alpine menu, no gadget) restored; the USB build is
`out/boot-usb-ep0-phy.img`.

## 2026-12-06 — final USB finding: SET_ADDRESS wedge

Further fixes and tests on hardware:

- Found and fixed a real glue bug: with `CONFIG_MUSB_PIO_ONLY=y` the glue
  still unmasked `DMA_INT_STATUS` in `USB_L1INTM`, while the DMA IRQ
  handler is compiled out.  The asserted level interrupt stormed the
  shared IRQ.  Now `MUSB_HSDMA_INTR` is always masked/cleared and DMA is
  removed from `L1INTM`.
- Forced the UDC pull-up with the standard
  `/sys/class/udc/*/soft_connect = connect` (mainline has no VBUS/extcon
  event on this board), and retried full speed.
- Result: the host now sees the FS device, but enumeration dies at
  **SET_ADDRESS** ("Device not responding to setup address", `-71`) and
  the CPU hard-locks.  Same at high speed.

So the failure is inside the MUSB core's EP0/address handling, below the
PHY, clock, IP-reset, EP0-wait and DMA fixes we ported.  The vendor 4.9
`musb_core.c`/`musb_gadget*.c` (27k lines, divergent `struct musb` and
gadget APIs) would have to be ported to 7.4 to change it.  That is a
multi-day project and cannot be validated blind (no log channel: eMMC
writes freeze, BROM `peek` cannot read DRAM, no SD card).
