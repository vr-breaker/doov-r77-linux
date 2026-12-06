// SPDX-License-Identifier: GPL-2.0
/*
 * earlycon-mem: write the early boot log into a fixed physical RAM buffer.
 *
 * Bring-up aid for boards without an accessible UART.  The buffer survives a
 * watchdog reset (DRAM is not cleared by the bootloader on this platform), so
 * the log can be read back through the BROM/download-agent after a failed
 * boot.
 *
 * Usage:  earlycon=memcon,0x<physaddr>[,<size>]
 *
 * Buffer layout:
 *   0x00  magic   "MCN1" (little endian 0x314e434d)
 *   0x04  length  number of valid bytes at offset 0x10
 *   0x08  size    total buffer size
 *   0x0c  stage   caller supplied progress marker (0 by default)
 *   0x10  data[]
 */

#include <linux/console.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/kernel.h>
#include <linux/serial_core.h>
#include <linux/sizes.h>
#include <linux/string.h>

#define MEMCON_MAGIC	0x314e434d	/* "MCN1" */
#define MEMCON_HDR	16
#define MEMCON_MAX	SZ_1M

static size_t memcon_len;

static void memcon_write(struct console *con, const char *s, unsigned int count)
{
	struct earlycon_device *dev = con->data;
	u8 __iomem *base = dev->port.membase;
	size_t size = readl_relaxed(base + 8);

	if (!size)
		return;

	if (memcon_len + count > size - MEMCON_HDR)
		count = size - MEMCON_HDR - memcon_len;

	if (!count)
		return;

	memcpy_toio(base + MEMCON_HDR + memcon_len, s, count);
	memcon_len += count;
	/* Publish the length after the data so a reset never exposes garbage. */
	writel_relaxed(memcon_len, base + 4);
}

static int __init memcon_setup(struct earlycon_device *device, const char *opt)
{
	void __iomem *base;
	phys_addr_t addr = device->port.mapbase;
	size_t size = SZ_512K;

	if (!addr)
		return -ENODEV;

	if (opt && opt[0])
		size = memparse(opt, NULL);
	size = min_t(size_t, size, MEMCON_MAX);

	base = ioremap(addr, size);
	if (!base)
		return -ENOMEM;

	device->port.membase = base;
	device->con->write = memcon_write;

	memcon_len = 0;
	memset_io(base, 0, MEMCON_HDR);
	writel_relaxed(MEMCON_MAGIC, base + 0);
	writel_relaxed(0, base + 4);
	writel_relaxed(size, base + 8);
	writel_relaxed(0, base + 12);

	return 0;
}
EARLYCON_DECLARE(memcon, memcon_setup);
