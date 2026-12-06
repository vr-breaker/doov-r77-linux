#!/bin/sh
# Build mainline Linux 7.4-rc5 + the DOOV R77 DTB.
#
# Base: ../linux-7.4-rc5 (user-provided clean mainline tree).
# Applied: kernel/mt6765/* (MT6765 dtsi/headers), the PMIC_AP clock patch,
#          kernel/mt6762-doov-r77.dts and its defconfig.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
src="${LINUX_SRC:-$root/out/src/linux-7.4}"
out="${OUT_BUILD:-$root/out/build-7.4}"
repo="${LINUX_REPO:-$root/../linux-7.4-rc5}"
cross="${CROSS_COMPILE:-aarch64-linux-gnu-}"
jobs="${JOBS:-$(nproc)}"

for t in "$cross"gcc make git; do
	command -v "$t" >/dev/null 2>&1 || { echo "missing $t" >&2; exit 1; }
done
command -v bc >/dev/null 2>&1 || { echo "missing bc" >&2; exit 1; }

# 1. Working tree (copy once; never modify the user's tree in place)
if [ ! -d "$src" ]; then
	[ -d "$repo" ] || { echo "missing $repo; set LINUX_SRC or LINUX_REPO" >&2; exit 1; }
	mkdir -p "$(dirname "$src")"
	cp -a "$repo" "$src"
fi

# 2. MT6765 SoC description + headers
install -Dm644 "$root/kernel/mt6765/mt6765.dtsi" \
	"$src/arch/arm64/boot/dts/mediatek/mt6765.dtsi"
install -Dm644 "$root/kernel/mt6765/clock/mt6765-clk.h" \
	"$src/include/dt-bindings/clock/mt6765-clk.h"
install -Dm644 "$root/kernel/mt6765/gce/mediatek,mt6765-gce.h" \
	"$src/include/dt-bindings/gce/mediatek,mt6765-gce.h"
install -Dm644 "$root/kernel/mt6765/memory/mt6765-larb-port.h" \
	"$src/include/dt-bindings/memory/mt6765-larb-port.h"
install -Dm644 "$root/kernel/mt6765/pinctrl/mediatek,mt6765-pinfunc.h" \
	"$src/include/dt-bindings/pinctrl/mediatek,mt6765-pinfunc.h"
install -Dm644 "$root/kernel/mt6765/power/mediatek,mt6765-power.h" \
	"$src/include/dt-bindings/power/mediatek,mt6765-power.h"
install -Dm644 "$root/kernel/mt6765/reset/mediatek,mt6765-resets.h" \
	"$src/include/dt-bindings/reset/mediatek,mt6765-resets.h"

# 3. Clock: add the PMIC_AP gate required by the pwrap node
patch -p1 --forward -d "$src" < "$root/kernel/patches/0001-clk-mt6765-add-pmic-ap.patch" >/dev/null 2>&1 || true

# 3b. Bring-up: persistent in-RAM console + "kernel was entered" marker
patch -p1 --forward -d "$src" < "$root/kernel/patches/0002-doov-memcon.patch" >/dev/null 2>&1 || true
install -Dm644 "$root/kernel/doov_memcon.c" "$src/drivers/char/doov_memcon.c"
grep -q 'doov_memcon.o' "$src/drivers/char/Makefile" || \
	sed -i '1i obj-y += doov_memcon.o' "$src/drivers/char/Makefile"
install -Dm644 "$root/kernel/doov_fb.c" "$src/drivers/char/doov_fb.c"
grep -q 'doov_fb.o' "$src/drivers/char/Makefile" || \
	sed -i '1i obj-y += doov_fb.o' "$src/drivers/char/Makefile"

# 3b. USB vendor function that serves the kernel log ring over EP0.
# Bulk endpoints on this MUSB instance can wedge the CPU; EP0 is reliable.
install -Dm644 "$root/kernel/f_doovlog.c" \
	"$src/drivers/usb/gadget/function/f_doovlog.c"
grep -q 'usb_f_doovlog' "$src/drivers/usb/gadget/function/Makefile" || {
	echo 'usb_f_doovlog-y := f_doovlog.o' >> \
		"$src/drivers/usb/gadget/function/Makefile"
	echo 'obj-$(CONFIG_USB_F_DOOVLOG) += usb_f_doovlog.o' >> \
		"$src/drivers/usb/gadget/function/Makefile"
}
grep -q 'config USB_F_DOOVLOG' "$src/drivers/usb/gadget/Kconfig" || \
	cat >> "$src/drivers/usb/gadget/Kconfig" <<'KCONF'

config USB_F_DOOVLOG
	bool "DOOV R77 EP0 kernel log function"
	depends on USB_GADGET
	default y
	help
	  Vendor-specific function used by the DOOV R77 bring-up image to
	  expose the live kernel log over EP0 control transfers.
KCONF

# 3c. mtk-sd safety: the reset/clock-stable polls use timeout=0 (spin forever).
# On MT6765 an unclocked MSDC hangs the whole CPU with IRQs off; bound them so
# a bad clock fails the probe instead of freezing the phone.  Idempotent.
# 3f. mtk-sd: pinctrl state lookup fails on this DT; LK already muxed the
# eMMC pins, so continue instead of failing the probe.  Idempotent.
python3 - "$src/drivers/mmc/host/mtk-sd.c" <<'PYEOF'
import sys
p=sys.argv[1]; s=open(p).read()
old="""	host->pins_default = pinctrl_lookup_state(host->pinctrl, "default");
	if (IS_ERR(host->pins_default)) {
		dev_err(&pdev->dev, "Cannot find pinctrl default!\\n");
		return PTR_ERR(host->pins_default);
	}

	host->pins_uhs = pinctrl_lookup_state(host->pinctrl, "state_uhs");
	if (IS_ERR(host->pins_uhs)) {
		dev_err(&pdev->dev, "Cannot find pinctrl uhs!\\n");
		return PTR_ERR(host->pins_uhs);
	}"""
new="""	host->pins_default = pinctrl_lookup_state(host->pinctrl, "default");
	if (IS_ERR(host->pins_default)) {
		dev_warn(&pdev->dev, "pinctrl default missing, using LK mux\\n");
		host->pins_default = NULL;
	}

	host->pins_uhs = pinctrl_lookup_state(host->pinctrl, "state_uhs");
	if (IS_ERR(host->pins_uhs)) {
		dev_warn(&pdev->dev, "pinctrl uhs missing, staying at default\\n");
		host->pins_uhs = NULL;
	}"""
if old in s:
    open(p,"w").write(s.replace(old,new,1))
PYEOF

# 3g. MUSB runtime autosuspend: the MT6765 controller does not survive a
# runtime resume in mainline -- the first control request after the 500 ms
# autosuspend hard-locks the CPU.  Keep the controller runtime-active.
python3 - "$src/drivers/usb/musb/musb_core.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
old = """	pm_runtime_use_autosuspend(musb->controller);
	pm_runtime_set_autosuspend_delay(musb->controller, 500);
	pm_runtime_enable(musb->controller);"""
new = """	pm_runtime_use_autosuspend(musb->controller);
	pm_runtime_set_autosuspend_delay(musb->controller, 500);
	pm_runtime_enable(musb->controller);
	/* DOOV R77: no runtime suspend on MT6765 (resume wedges the CPU). */
	pm_runtime_forbid(musb->controller);"""
if old in s:
    open(p, "w").write(s.replace(old, new, 1))
    print("patched MUSB runtime PM")
elif "DOOV R77: no runtime suspend" in s:
    print("MUSB runtime PM already patched")
else:
    print("WARNING: MUSB runtime PM patch context not found")
PYEOF

# 3h. MUSB EP0 setup: match the vendor wait exactly.  The controller can
# take up to ~500 ms to clear RXPKTRDY after SVDRXPKTRDY; the vendor polls
# with mdelay(1) and does NOT flush the FIFO.  Flushing here corrupts EP0
# and wedges the next setup.
python3 - "$src/drivers/usb/musb/musb_gadget_ep0.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "#include <linux/delay.h>" not in s:
    s = s.replace("#include <linux/interrupt.h>",
                  "#include <linux/interrupt.h>\n#include <linux/delay.h>", 1)

vendor = ("\t\tmusb->ep0_state = MUSB_EP0_STAGE_TX;\n"
          "\t\tmusb_writew(regs, MUSB_CSR0, MUSB_CSR0_P_SVDRXPKTRDY);\n"
          "\t\t{\n"
          "\t\t\tint time_count = 500;\n"
          "\t\t\twhile ((musb_readw(regs, MUSB_CSR0)\n"
          "\t\t\t\t\t& MUSB_CSR0_RXPKTRDY) != 0 && time_count--)\n"
          "\t\t\t\tmdelay(1);\n"
          "\t\t\tif (time_count <= 0)\n"
          "\t\t\t\tpr_err(\"DOOV: EP0 setup timeout\\n\");\n"
          "\t\t}\n"
          "\t\tmusb->ackpend = 0;")

orig = ("\t\tmusb->ep0_state = MUSB_EP0_STAGE_TX;\n"
        "\t\tmusb_writew(regs, MUSB_CSR0, MUSB_CSR0_P_SVDRXPKTRDY);\n"
        "\t\twhile ((musb_readw(regs, MUSB_CSR0)\n"
        "\t\t\t\t& MUSB_CSR0_RXPKTRDY) != 0)\n"
        "\t\t\tcpu_relax();\n"
        "\t\tmusb->ackpend = 0;")

doov = ("\t\tmusb->ep0_state = MUSB_EP0_STAGE_TX;\n"
        "\t\tmusb_writew(regs, MUSB_CSR0, MUSB_CSR0_P_SVDRXPKTRDY);\n"
        "\t\t{\n"
        "\t\t\tunsigned int spins = 0;\n"
        "\t\t\twhile ((musb_readw(regs, MUSB_CSR0)\n"
        "\t\t\t\t\t& MUSB_CSR0_RXPKTRDY) != 0) {\n"
        "\t\t\t\tif (++spins > 1000) {\n"
        "\t\t\t\t\tpr_err(\"DOOV: EP0 SVDRXPKTRDY stuck csr0=%04x\\n\",\n"
        "\t\t\t\t\t       musb_readw(regs, MUSB_CSR0));\n"
        "\t\t\t\t\tmusb_writew(regs, MUSB_CSR0,\n"
        "\t\t\t\t\t\t    MUSB_CSR0_P_SVDRXPKTRDY |\n"
        "\t\t\t\t\t\t    MUSB_CSR0_FLUSHFIFO);\n"
        "\t\t\t\t\tbreak;\n"
        "\t\t\t\t}\n"
        "\t\t\t\tudelay(10);\n"
        "\t\t\t}\n"
        "\t\t}\n"
        "\t\tmusb->ackpend = 0;")

if doov in s:
    s = s.replace(doov, vendor, 1)
    print("patched MUSB EP0 wait -> vendor style")
elif orig in s:
    s = s.replace(orig, vendor, 1)
    print("patched MUSB EP0 wait -> vendor style")
elif "time_count = 500" in s:
    print("MUSB EP0 wait already vendor style")
else:
    print("WARNING: MUSB EP0 wait context not found")
open(p, "w").write(s)
PYEOF

# 3i. Run the gadget at full speed (12 Mbps).  The MT6765 HS chirp is
# unreliable on these hosts (-71 and "not responding to setup address"),
# and with the DMA-IRQ storm fixed full speed is the stable option.
python3 - "$src/drivers/usb/musb/mediatek.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
old = """	.ram_bits = MTK_MUSB_RAM_BITS,
};"""
new = """	.ram_bits = MTK_MUSB_RAM_BITS,
	/* DOOV R77: run the gadget at 12 Mbps (HS chirp is flaky). */
	.maximum_speed = USB_SPEED_FULL,
};"""
if old in s:
    open(p, "w").write(s.replace(old, new, 1))
    print("patched MUSB maximum_speed=full")
elif ".maximum_speed = USB_SPEED_FULL" in s:
    print("MUSB full-speed already set")
else:
    print("WARNING: MUSB FS context not found")
PYEOF

# 3j. Temporary EP0 trace (first 80 requests of each kind) so the RAM log
# shows the exact control request that wedges the phone.
python3 - "$src/drivers/usb/musb/musb_gadget_ep0.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "DOOVEP0 setup" not in s:
    old = """	musb_read_fifo(&musb->endpoints[0], sizeof *req, (u8 *)req);

	/* NOTE:  earlier 2.6 versions changed setup packets to host"""
    new = """	musb_read_fifo(&musb->endpoints[0], sizeof *req, (u8 *)req);
	{
		static unsigned int doov_setup_n;
		if (doov_setup_n++ < 80)
			pr_info("DOOVEP0 setup %02x.%02x v=%04x i=%04x l=%04x\\n",
				req->bRequestType, req->bRequest,
				le16_to_cpu(req->wValue),
				le16_to_cpu(req->wIndex),
				le16_to_cpu(req->wLength));
	}

	/* NOTE:  earlier 2.6 versions changed setup packets to host"""
    if old in s:
        s = s.replace(old, new, 1)
        print("patched EP0 setup trace")

if "DOOVEP0 queue" not in s:
    old2 = """	req = to_musb_request(r);
	req->musb = musb;
	req->request.actual = 0;"""
    new2 = """	req = to_musb_request(r);
	req->musb = musb;
	{
		static unsigned int doov_q_n;
		if (doov_q_n++ < 80)
			pr_info("DOOVEP0 queue state=%d len=%u\\n",
				musb->ep0_state, r->length);
	}
	req->request.actual = 0;"""
    if old2 in s:
        s = s.replace(old2, new2, 1)
        print("patched EP0 queue trace")

open(p, "w").write(s)
PYEOF

# 3k. Trace the EP0 TX path and the EP0 IRQ entry (bounded) to locate the
# point after which the controller stops responding.
python3 - "$src/drivers/usb/musb/musb_gadget_ep0.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()

if "DOOVEP0 tx enter" not in s:
    old = """	request = &req->request;

	/* load the data */
	fifo_src = (u8 *) request->buf + request->actual;"""
    new = """	request = &req->request;
	{
		static unsigned int doov_txn;
		if (doov_txn++ < 120)
			pr_info("DOOVEP0 tx enter len=%u act=%u\\n",
				request->length, request->actual);
	}

	/* load the data */
	fifo_src = (u8 *) request->buf + request->actual;"""
    if old in s:
        s = s.replace(old, new, 1)

    old2 = """	musb_write_fifo(&musb->endpoints[0], fifo_count, fifo_src);
	request->actual += fifo_count;"""
    new2 = """	musb_write_fifo(&musb->endpoints[0], fifo_count, fifo_src);
	{
		static unsigned int doov_txf;
		if (doov_txf++ < 120)
			pr_info("DOOVEP0 tx fifo=%u\\n", fifo_count);
	}
	request->actual += fifo_count;"""
    if old2 in s:
        s = s.replace(old2, new2, 1)

    old3 = """	/* send it out, triggering a "txpktrdy cleared" irq */
	musb_ep_select(musb->mregs, 0);
	musb_writew(regs, MUSB_CSR0, csr);
}"""
    new3 = """	/* send it out, triggering a "txpktrdy cleared" irq */
	musb_ep_select(musb->mregs, 0);
	{
		static unsigned int doov_txc;
		if (doov_txc++ < 120)
			pr_info("DOOVEP0 tx csr=%04x\\n", csr);
	}
	musb_writew(regs, MUSB_CSR0, csr);
}"""
    if old3 in s:
        s = s.replace(old3, new3, 1)
    print("patched EP0 tx trace")

if "DOOVEP0 irq" not in s:
    old4 = """	csr = musb_readw(regs, MUSB_CSR0);
	len = musb_readb(regs, MUSB_COUNT0);

	musb_dbg(musb, "csr %04x, count %d, ep0stage %s","""
    new4 = """	csr = musb_readw(regs, MUSB_CSR0);
	len = musb_readb(regs, MUSB_COUNT0);
	{
		static unsigned int doov_irqn;
		if (doov_irqn++ < 160)
			pr_info("DOOVEP0 irq csr=%04x len=%u state=%d\\n",
				csr, len, musb->ep0_state);
	}

	musb_dbg(musb, "csr %04x, count %d, ep0stage %s","""
    if old4 in s:
        s = s.replace(old4, new4, 1)
        print("patched EP0 irq trace")

open(p, "w").write(s)
PYEOF

# 3l. Traces are in place; disable them for the log-fetch build (they slow
# EP0 and flood the ring).  Re-enable by reverting the condition strings.
python3 - "$src/drivers/usb/musb/musb_gadget_ep0.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
changed = False
for a in ["doov_setup_n++ < 80", "doov_q_n++ < 80", "doov_txn++ < 120",
          "doov_txf++ < 120", "doov_txc++ < 120", "doov_irqn++ < 160"]:
    if a in s:
        s = s.replace(a, "0")
        changed = True
open(p, "w").write(s)
print("EP0 traces disabled" if changed else "EP0 traces already disabled")
PYEOF

# 3m. MT6765 USB2 PHY recovery: ported from the vendor ALPS
# usb20_phy.c (power-on, HS slew calibration, eFuse INTR_CAL).
install -Dm644 "$root/kernel/musb-mt6765-phy.c" \
	"$src/drivers/usb/musb/musb-mt6765-phy.c"
grep -q 'musb-mt6765-phy.o' "$src/drivers/usb/musb/Makefile" || \
	sed -i '1i obj-y += musb-mt6765-phy.o' "$src/drivers/usb/musb/Makefile"
python3 - "$src/drivers/usb/musb/mediatek.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = '#include "musb_dma.h"'
if "extern void mt6765_usb_ip_reset" not in s and anchor in s:
    s = s.replace(anchor, anchor +
                  "\n\nextern void mt6765_usb_ip_reset(struct device *dev);"
                  "\nextern int mt6765_usb_phy_recover(struct device *dev);", 1)
call = "\tmt6765_usb_phy_recover(glue->dev);\n"
reset = "\tmt6765_usb_ip_reset(glue->dev);\n"
if call not in s:
    old = "\tphy_set_mode(glue->phy, glue->phy_mode);\n"
    new = (old +
           "\n\t/* DOOV R77: vendor MT6765 USB IP reset + U2 PHY recover. */\n"
           + reset + call)
    if old in s:
        s = s.replace(old, new, 1)
        print("patched mediatek.c PHY recover call")
    else:
        print("WARNING: mediatek.c PHY call context not found")
elif reset not in s:
    s = s.replace(call, reset + call, 1)
    print("patched mediatek.c USB IP reset call")
else:
    print("mediatek.c PHY calls already patched")
open(p, "w").write(s)
PYEOF

# 3n. Vendor sets the USB TOP mux parent to UNIVPLL3_D4 before enabling
# the controller; mainline leaves whatever LK programmed.
python3 - "$src/drivers/usb/musb/mediatek.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "vendor USB top mux parent" not in s:
    old = ("\tret = mtk_musb_clks_get(glue);\n"
           "\tif (ret)\n"
           "\t\treturn ret;\n")
    new = (old +
           "\n\t/* DOOV R77: vendor USB top mux parent = UNIVPLL3_D4. */\n"
           "\tif (glue->clks[1].clk && glue->clks[2].clk)\n"
           "\t\tclk_set_parent(glue->clks[1].clk, glue->clks[2].clk);\n")
    if old in s:
        s = s.replace(old, new, 1)
        print("patched mediatek.c USB clock parent")
    else:
        print("WARNING: mediatek.c clock parent context not found")
    open(p, "w").write(s)
else:
    print("mediatek.c USB clock parent already patched")
PYEOF

# 3o. PIO-only build must NOT unmask the HSDMA level interrupt: its handler
# is compiled out, so an asserted DMA bit in USB_L1INTM storms the IRQ and
# starves the CPU.  Mask/clear HSDMA unconditionally and drop DMA from L1INTM.
python3 - "$src/drivers/usb/musb/mediatek.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()

old = """#if defined(CONFIG_USB_INVENTRA_DMA)
	musb_writel(musb->mregs, MUSB_HSDMA_INTR,
		    DMA_INTR_STATUS_MSK | DMA_INTR_UNMASK_SET_MSK);
#endif
	musb_writel(musb->mregs, USB_L1INTM, TX_INT_STATUS | RX_INT_STATUS |
		    USBCOM_INT_STATUS | DMA_INT_STATUS);"""
new = """	/*
	 * DOOV R77: always mask/clear the HSDMA interrupts.  This build is
	 * PIO-only but the DMA block can still raise a level interrupt;
	 * leaving DMA_INT_STATUS unmasked without a DMA handler storms the
	 * shared IRQ and starves the CPU.
	 */
	musb_writel(musb->mregs, MUSB_HSDMA_INTR,
		    DMA_INTR_STATUS_MSK | DMA_INTR_UNMASK_SET_MSK);
	musb_writel(musb->mregs, USB_L1INTM, TX_INT_STATUS | RX_INT_STATUS |
		    USBCOM_INT_STATUS);"""
if old in s:
    s = s.replace(old, new, 1)
    print("patched mediatek.c L1INTM (DMA masked)")
elif "leaving DMA_INT_STATUS unmasked" in s:
    print("mediatek.c L1INTM already patched")
else:
    print("WARNING: mediatek.c L1INTM context not found")

old2 = """	if (l1_ints & DMA_INT_STATUS)
		retval = dma_controller_irq(irq, musb->dma_controller);"""
new2 = """	if ((l1_ints & DMA_INT_STATUS) && musb->dma_controller)
		retval = dma_controller_irq(irq, musb->dma_controller);"""
if old2 in s:
    s = s.replace(old2, new2, 1)
    print("patched mediatek.c dma_irq guard")

open(p, "w").write(s)
PYEOF

# 3p. Vendor MUSB software reset (reg 0x74 = MUSB_SWRST).  The stock
# kernel's musb_start issues DISUSBRESET|SWRST; mainline never does, which
# can leave the EP0/address state machine wedged.
python3 - "$src/drivers/usb/musb/mediatek.c" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "#include <linux/delay.h>" not in s:
    s = s.replace("#include <linux/usb/role.h>",
                  "#include <linux/delay.h>\n#include <linux/usb/role.h>", 1)
old = ("\tmt6765_usb_ip_reset(glue->dev);\n"
       "\tmt6765_usb_phy_recover(glue->dev);\n")
new = ("\tmt6765_usb_ip_reset(glue->dev);\n"
       "\tmt6765_usb_phy_recover(glue->dev);\n"
       "\t/* DOOV R77: vendor MUSB SWRST (0x74) = DISUSBRESET|SWRST. */\n"
       "\tmusb_writew(musb->mregs, 0x74, 0x0003);\n"
       "\tmdelay(10);\n")
if old in s:
    s = s.replace(old, new, 1)
    print("patched MUSB SWRST")
elif "MUSB SWRST (0x74)" in s:
    print("MUSB SWRST already patched")
else:
    print("WARNING: MUSB SWRST context not found")
open(p, "w").write(s)
PYEOF

# 3e. PMIC IRQ: the MT6357 MFD's parent EINT cannot be requested on this
# board (request_irq(158) -> -EINVAL), but the regulators/RTC/keys child
# devices only need the pwrap.  Continue without the PMIC IRQ.
python3 - "$src/drivers/mfd/mt6358-irq.c" <<'PYEOF'
import sys
p=sys.argv[1]; s=open(p).read()
old="""	if (ret) {
		dev_err(chip->dev, "Failed to register IRQ=%d, ret=%d\\n",
			chip->irq, ret);
		irq_domain_remove(chip->irq_domain);
		return ret;
	}"""
new="""	if (ret) {
		dev_warn(chip->dev,
			 "PMIC IRQ=%d unavailable (%d), continuing without it\\n",
			 chip->irq, ret);
	}"""
if old in s:
    open(p,"w").write(s.replace(old,new,1))
PYEOF

# 3d. pwrap: pwrap_mt6765 has PWRAP_CAP_RESET but the stock DT has no
# "resets" for the pwrap (LK left it configured).  Make it optional so the
# MT6357 can probe; reset_control_* treats NULL as a no-op.
sed -i 's/devm_reset_control_get(wrp->dev, "pwrap")/devm_reset_control_get_optional(wrp->dev, "pwrap")/' \
	"$src/drivers/soc/mediatek/mtk-pmic-wrap.c"

sed -i 's/MSDC_CFG_RST), 0, 0)/MSDC_CFG_RST), 10, 100000)/; s/MSDC_FIFOCS_CLR), 0, 0)/MSDC_FIFOCS_CLR), 10, 100000)/; s/(val \& MSDC_CFG_CKSTB), 0, 0)/(val \& MSDC_CFG_CKSTB), 10, 100000)/' \
	"$src/drivers/mmc/host/mtk-sd.c"

# 4. Board DTS + symbols + defconfig
install -Dm644 "$root/kernel/mt6762-doov-r77.dts" \
	"$src/arch/arm64/boot/dts/mediatek/mt6762-doov-r77.dts"
dts_mk="$src/arch/arm64/boot/dts/mediatek/Makefile"
grep -q 'mt6762-doov-r77.dtb' "$dts_mk" || \
	echo 'dtb-$(CONFIG_ARCH_MEDIATEK) += mt6762-doov-r77.dtb' >> "$dts_mk"
grep -q 'DTC_FLAGS_mt6762-doov-r77' "$dts_mk" || \
	echo 'DTC_FLAGS_mt6762-doov-r77 := -@' >> "$dts_mk"
install -Dm644 "$root/kernel/doov-r77-7.4_defconfig" \
	"$src/arch/arm64/configs/doov-r77_defconfig"

# 5. Build
mkdir -p "$out"
make -C "$src" O="$out" ARCH=arm64 CROSS_COMPILE="$cross" doov-r77_defconfig
make -C "$src" O="$out" ARCH=arm64 CROSS_COMPILE="$cross" -j"$jobs" Image.gz dtbs

image="$out/arch/arm64/boot/Image.gz"
dtb="$out/arch/arm64/boot/dts/mediatek/mt6762-doov-r77.dtb"
[ -f "$image" ] && [ -f "$dtb" ] || { echo "build outputs missing" >&2; exit 1; }

# 6. No-camera guard
bad=$(grep -E '^CONFIG_(MEDIA_CAMERA_SUPPORT|VIDEO_DEV|V4L2_CAMERA|MTK_IMGSENSOR|MTK_CAMERA_ISP|MTK_CAMSV|MTK_CCU|MTK_CAM_CAL|MTK_FLASHLIGHT|VIDEO_HI846|VIDEO_OV5693|VIDEO_GC5005|VIDEO_SP2509)=' "$out/.config" || true)
if [ -n "$bad" ]; then
	echo "refusing to build: camera symbols enabled:" >&2
	echo "$bad" >&2
	exit 1
fi

install -Dm644 "$image" "$root/out/Image.gz"
install -Dm644 "$dtb" "$root/out/mt6762-doov-r77.dtb"
echo "built: $root/out/Image.gz"
echo "built: $root/out/mt6762-doov-r77.dtb"
