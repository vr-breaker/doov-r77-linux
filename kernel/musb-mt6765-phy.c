// SPDX-License-Identifier: GPL-2.0
/*
 * MT6765 USB2 PHY recovery/tuning for the MediaTek MUSB glue.
 *
 * Ported from the vendor ALPS kernel:
 *   drivers/misc/mediatek/usb20/mt6765/usb20_phy.c
 *     - usb_phy_poweron()
 *     - usb_phy_recover()
 *     - hs_slew_rate_cal()
 *     - usb_rev6_setting()
 *     - set_usb_phy_mode(PHY_DEV_ACTIVE)
 *
 * The generic tPHY "v1" driver only powers the PHY; it does not run the
 * MT6765 power-on/recovery sequence, the HS slew-rate calibration, or
 * program RG_USB20_INTR_CAL from eFuse index 107.  Without these the HS
 * link is marginal and the controller can stop answering mid-transfer.
 *
 * Register addressing follows the vendor macros:
 *   USBPHY_<op>(off)  ==  phy_common + 0x800 + off   (U2 port bank)
 * Passed as "absolute" offsets (0xF00/0xF0C/0xF10), the vendor writes
 * phy_common + off, hence the separate *_abs helpers.
 */

#include <linux/bitops.h>
#include <linux/delay.h>
#include <linux/device.h>
#include <linux/export.h>
#include <linux/io.h>
#include <linux/jiffies.h>
#include <linux/kernel.h>
#include <linux/nvmem-consumer.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/processor.h>
#include <linux/slab.h>
#include <linux/unaligned.h>

#define MTK_U2P_OFF		0x800
#define MTK_U2P_MAP_SIZE	0x1000

#define MTK_SLEW_FRA		48
#define MTK_SLEW_PARA		28

static inline u32 u2p_read(void __iomem *b, u32 off)
{
	return readl(b + MTK_U2P_OFF + off);
}

static inline void u2p_write(void __iomem *b, u32 off, u32 val)
{
	writel(val, b + MTK_U2P_OFF + off);
}

static void u2p_set(void __iomem *b, u32 off, u32 mask)
{
	u2p_write(b, off, u2p_read(b, off) | mask);
}

static void u2p_clr(void __iomem *b, u32 off, u32 mask)
{
	u2p_write(b, off, u2p_read(b, off) & ~mask);
}

/* Absolute offsets: the vendor passes (0xF00 - 0x800) to its +0x800 macro. */
static inline u32 u2p_read_abs(void __iomem *b, u32 abs)
{
	return readl(b + abs);
}

static inline void u2p_write_abs(void __iomem *b, u32 abs, u32 val)
{
	writel(val, b + abs);
}

static void u2p_set_abs(void __iomem *b, u32 abs, u32 mask)
{
	u2p_write_abs(b, abs, u2p_read_abs(b, abs) | mask);
}

static void u2p_clr_abs(void __iomem *b, u32 abs, u32 mask)
{
	u2p_write_abs(b, abs, u2p_read_abs(b, abs) & ~mask);
}

/*
 * Vendor hs_slew_rate_cal(): measure the USB ring oscillator with the
 * frequency meter and program RG_USB20_HSTX_SRCTRL (0x814[14:12]).
 */
static void mt6765_u2phy_slew_cal(void __iomem *b)
{
	unsigned long timeout;
	u32 data, x;
	u8 value;
	bool timed_out = false;

	/* enable usb ring oscillator */
	u2p_set_abs(b, 0x814, BIT(15));
	udelay(1);

	/* enable free run clock */
	u2p_set_abs(b, 0xf10, BIT(8));
	/* setting cyclecnt */
	u2p_set_abs(b, 0xf00, 0x04 << 8);
	/* enable frequency meter */
	u2p_set_abs(b, 0xf00, BIT(24));

	/* wait for frequency valid */
	timeout = jiffies + 3 * HZ;
	while ((u2p_read_abs(b, 0xf10) & 0xff) != 0x1) {
		if (time_after(jiffies, timeout)) {
			timed_out = true;
			break;
		}
		cpu_relax();
	}

	if (timed_out) {
		value = 0x4;
	} else {
		data = u2p_read_abs(b, 0xf0c);
		if (!data)
			data = 1;
		x = (1024 * MTK_SLEW_FRA * MTK_SLEW_PARA) / data;
		value = (u8)(x / 1000);
		if ((x - value * 1000) / 100 >= 5)
			value++;
	}

	/* disable frequency meter and free run clock */
	u2p_clr_abs(b, 0xf00, BIT(24));
	u2p_clr_abs(b, 0xf10, BIT(8));

	/* RG_USB20_HSTX_SRCTRL[2:0] = value */
	u2p_clr_abs(b, 0x814, 0x7 << 12);
	u2p_set_abs(b, 0x814, ((value & 0x7) << 12));

	/* disable usb ring oscillator */
	u2p_clr_abs(b, 0x814, BIT(15));
}

/**
 * mt6765_usb_ip_reset - toggle the PERICFG USB IP reset (bit 29).
 * @dev: unused, kept for symmetry with the PHY helper.
 *
 * Vendor musb_otg_reset_usb() does this before re-powering the PHY; without
 * it a USB bus reset can leave the MUSB/PHY in a half-initialised state.
 */
void mt6765_usb_ip_reset(struct device *dev)
{
	struct device_node *np;
	void __iomem *pericfg;
	u32 v;

	np = of_find_compatible_node(NULL, NULL, "mediatek,mt6765-pericfg");
	if (!np)
		np = of_find_compatible_node(NULL, NULL, "mediatek,pericfg");
	if (!np)
		return;

	pericfg = of_iomap(np, 0);
	of_node_put(np);
	if (!pericfg)
		return;

	v = readl(pericfg);
	writel(v | BIT(29), pericfg);
	mdelay(10);
	writel(v & ~BIT(29), pericfg);
	iounmap(pericfg);
	mdelay(10);
}
EXPORT_SYMBOL_GPL(mt6765_usb_ip_reset);

/**
 * mt6765_usb_phy_recover - run the vendor MT6765 U2 PHY init sequence.
 * @dev: the MUSB glue device (its "phys" phandle gives the U2 port node).
 *
 * Must be called with the PHY powered on (after phy_power_on()) and the
 * USB clocks enabled.
 */
int mt6765_usb_phy_recover(struct device *dev)
{
	struct device_node *port, *tphy;
	struct resource res;
	struct nvmem_cell *cell;
	void *efuse_buf;
	size_t efuse_len;
	void __iomem *b;
	u32 efuse = 0;
	int ret;

	port = of_parse_phandle(dev->of_node, "phys", 0);
	if (!port)
		return -ENODEV;
	tphy = of_get_parent(port);
	of_node_put(port);
	if (!tphy)
		return -ENODEV;

	ret = of_address_to_resource(tphy, 0, &res);
	of_node_put(tphy);
	if (ret)
		return ret;

	b = devm_ioremap(dev, res.start, MTK_U2P_MAP_SIZE);
	if (!b)
		return -ENOMEM;

	cell = nvmem_cell_get(dev, "u2_phy");
	if (!IS_ERR(cell)) {
		efuse_buf = nvmem_cell_read(cell, &efuse_len);
		if (!IS_ERR(efuse_buf)) {
			if (efuse_len >= 4)
				efuse = get_unaligned_le32(efuse_buf) & 0x1f;
			kfree(efuse_buf);
		}
		nvmem_cell_put(cell);
	}

	/* usb_phy_poweron(): wait for PHY 3.3v/1.8v, then unhook UART/GPIO */
	udelay(50);
	u2p_clr(b, 0x68, BIT(26));		/* force_uart_en */
	u2p_clr(b, 0x6c, BIT(16));		/* RG_UART_EN */
	u2p_clr(b, 0x20, BIT(9) | BIT(8));	/* gpio_ctl / gpio_mode */
	u2p_clr(b, 0x18, BIT(23));		/* RG_USB20_BC11_SW_EN */
	u2p_set(b, 0x20, BIT(18));		/* dp_100k_mode */
	u2p_clr(b, 0x20, BIT(16) | BIT(17));	/* DP/DM 100k enable */
	u2p_set(b, 0x18, BIT(20));		/* OTG_VBUSCMP_EN */
	u2p_clr(b, 0x68, BIT(18));		/* force_suspendm */
	u2p_clr(b, 0x18, GENMASK(31, 24));
	u2p_set(b, 0x18, (u32)0x40 << 24);	/* RG_USB20_PHY_REV */
	udelay(800);

	/* usb_phy_recover() */
	u2p_clr(b, 0x1c, BIT(12));		/* PUPD_BIST_EN */
	u2p_clr(b, 0x68, BIT(26));
	u2p_clr(b, 0x6c, BIT(16));
	u2p_clr(b, 0x20, BIT(9) | BIT(8));
	u2p_clr(b, 0x68, BIT(18));
	u2p_clr(b, 0x68, BIT(6) | BIT(7));	/* DP/DM pulldown */
	u2p_clr(b, 0x68, GENMASK(5, 4));	/* XCVRSEL */
	u2p_clr(b, 0x68, BIT(2));		/* TERMSEL */
	u2p_clr(b, 0x68, GENMASK(13, 10));	/* DATAIN */
	u2p_clr(b, 0x68, BIT(20) | BIT(21) | BIT(19) | BIT(17) | BIT(23));
	u2p_clr(b, 0x18, BIT(23));
	u2p_set(b, 0x18, BIT(20));
	u2p_clr(b, 0x18, GENMASK(31, 24));
	u2p_set(b, 0x18, (u32)0x40 << 24);
	udelay(800);

	/* force device mode: VBUSVALID/AVALID/BVALID, IDDIG=1, IDPULLUP=1 */
	u2p_clr(b, 0x6c, 0x10);
	u2p_set(b, 0x6c, 0x2f);
	u2p_set(b, 0x6c, 0x3f << 8);

	mt6765_u2phy_slew_cal(b);

	/* M_ANALOG8[4:0] -> RG_USB20_INTR_CAL[4:0] */
	if (efuse) {
		u2p_clr(b, 0x04, 0x1f << 19);
		u2p_set(b, 0x04, (efuse & 0x1f) << 19);
	}

	/* disc threshold to max: RG_USB20_DISCTH[7:4] = 1111 */
	u2p_set(b, 0x18, 0xf0);

	dev_info(dev, "MT6765 U2 PHY recovered (intr_cal=%u)\n", efuse);
	return 0;
}
EXPORT_SYMBOL_GPL(mt6765_usb_phy_recover);
