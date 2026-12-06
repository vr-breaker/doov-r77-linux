// SPDX-License-Identifier: GPL-2.0
/*
 * DOOV R77 bring-up: persistent in-RAM kernel console.
 *
 * The R77 has no accessible UART and its LK does not provide a usable USB
 * console before the kernel is fully up.  DRAM survives the watchdog resets
 * this phone does on a failed boot, so the early log is mirrored into a
 * fixed physical buffer that can be read back with the BROM download agent
 * (mtkclient) after the boot has failed.
 *
 * Buffer layout at 0x47a01000:
 *   0x00  magic  0x314e434d ("MCN1")
 *   0x04  length valid bytes at offset 0x10
 *   0x08  size   total buffer size
 *   0x0c  stage  progress marker
 *   0x10  data[]
 */

#include <linux/console.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/kernel.h>
#include <linux/sizes.h>
#include <linux/spinlock.h>
#include <linux/string.h>

#define DOOV_MEMCON_MAGIC	0x314e434d	/* "MCN1" */
#define DOOV_MEMCON_HDR		16
#define DOOV_MEMCON_ADDR	0x47a01000
#define DOOV_MEMCON_SIZE	(SZ_256K - SZ_64K)

static void __iomem *doov_memcon_base;
static size_t doov_memcon_len;

/*
 * Live kernel log ring.  The fixed MCN1 buffer above is linear and stops at
 * 192 KiB; it is meant for BROM readback after a failed boot.  For a running
 * phone we also keep the last 512 KiB in normal memory, which the USB
 * doovlog gadget function serves over EP0 control transfers (no bulk data
 * path, so it works even when MUSB bulk OUT wedges).
 */
#define DOOV_LOG_RING_SIZE	SZ_512K
#define DOOV_LOG_CHUNK		SZ_4K

static char doov_log_ring[DOOV_LOG_RING_SIZE];
static u64 doov_log_head;
static DEFINE_RAW_SPINLOCK(doov_log_lock);

static void doov_log_append(const char *s, unsigned int count)
{
	unsigned long flags;
	u64 head;
	size_t off, first;

	if (!count)
		return;

	/* printk context: never spin here, a dropped line is fine. */
	if (!raw_spin_trylock_irqsave(&doov_log_lock, flags))
		return;

	head = doov_log_head;
	off = head & (DOOV_LOG_RING_SIZE - 1);
	first = min_t(size_t, count, DOOV_LOG_RING_SIZE - off);
	memcpy(doov_log_ring + off, s, first);
	if (count > first)
		memcpy(doov_log_ring, s + first, count - first);
	WRITE_ONCE(doov_log_head, head + count);

	raw_spin_unlock_irqrestore(&doov_log_lock, flags);
}

static inline u64 doov_log_tail(u64 head)
{
	return head > DOOV_LOG_RING_SIZE ? head - DOOV_LOG_RING_SIZE : 0;
}

/**
 * doov_log_head_get - absolute byte offset one past the newest log byte.
 */
u64 doov_log_head_get(void)
{
	return READ_ONCE(doov_log_head);
}
EXPORT_SYMBOL_GPL(doov_log_head_get);

/**
 * doov_log_read - copy live kernel log bytes at an absolute ring offset.
 * @pos: absolute offset (use doov_log_head_get()/tail to derive it)
 * @dst: destination buffer
 * @len: maximum bytes to copy
 *
 * Returns the number of bytes copied, or 0 if @pos has already been
 * overwritten or is not yet written.
 */
size_t doov_log_read(u64 pos, void *dst, size_t len)
{
	unsigned long flags;
	u64 head, tail, n;
	size_t off, first;

	raw_spin_lock_irqsave(&doov_log_lock, flags);
	head = doov_log_head;
	tail = doov_log_tail(head);
	if (pos < tail || pos >= head) {
		raw_spin_unlock_irqrestore(&doov_log_lock, flags);
		return 0;
	}

	n = min_t(u64, len, head - pos);
	off = pos & (DOOV_LOG_RING_SIZE - 1);
	first = min_t(u64, n, DOOV_LOG_RING_SIZE - off);
	memcpy(dst, doov_log_ring + off, first);
	if (n > first)
		memcpy((char *)dst + first, doov_log_ring, n - first);
	raw_spin_unlock_irqrestore(&doov_log_lock, flags);

	return n;
}
EXPORT_SYMBOL_GPL(doov_log_read);

static void doov_memcon_write(struct console *con, const char *s,
			      unsigned int count)
{
	size_t room;

	doov_log_append(s, count);

	if (!doov_memcon_base || !count)
		return;

	room = DOOV_MEMCON_SIZE - DOOV_MEMCON_HDR - doov_memcon_len;
	if (count > room)
		count = room;
	if (!count)
		return;

	memcpy_toio(doov_memcon_base + DOOV_MEMCON_HDR + doov_memcon_len,
		    s, count);
	doov_memcon_len += count;
	/* Publish the length only after the data is in place. */
	writel(doov_memcon_len, doov_memcon_base + 4);
}

static struct console doov_memcon = {
	.name	= "doovmem",
	.write	= doov_memcon_write,
	.flags	= CON_PRINTBUFFER | CON_ENABLED,
	.index	= -1,
};

int __init doov_memcon_init(void)
{
	doov_memcon_base = ioremap(DOOV_MEMCON_ADDR, DOOV_MEMCON_SIZE);
	if (!doov_memcon_base)
		return -ENOMEM;

	doov_memcon_len = 0;
	writel(DOOV_MEMCON_MAGIC, doov_memcon_base + 0);
	writel(0, doov_memcon_base + 4);
	writel(DOOV_MEMCON_SIZE, doov_memcon_base + 8);
	writel(0, doov_memcon_base + 12);

	register_console(&doov_memcon);
	return 0;
}

/*
 * Decay-tolerant boot stage marker.  Each stage sets one more 32-bit
 * "DOOV" word at 0x47a3f000, so the count survives partial DRAM decay
 * after a power-off (unlike text).
 */
#define DOOV_STAGE_ADDR	0x47a3f000

void doov_stage(unsigned int stage)
{
	static void __iomem *base;
	unsigned int i;

	if (!base)
		base = ioremap(DOOV_STAGE_ADDR, 0x100);
	if (!base)
		return;
	if (stage > 32)
		stage = 32;
	for (i = 0; i < stage; i++)
		writel(0x444f4f56, base + i * 4);	/* "DOOV" */
}

/* Last initcall function pointer, redundant (survives decay). */
void doov_stage_ptr(unsigned long ptr)
{
	static void __iomem *b;

	if (!b)
		b = ioremap(0x47a3f100, 0x40);
	if (!b)
		return;
	writel((u32)ptr, b + 0);
	writel((u32)~ptr, b + 4);
	writel((u32)ptr, b + 8);
	writel((u32)ptr, b + 12);
}

/*
 * Bring-up: the LK/ATF toprgu watchdog is left armed in dual mode (the ATF
 * crash log prints MODE=0xfd, LENGTH=0xf800 => ~31 s, IRQ+ext reset).  In
 * dual mode a reload alone is not always enough: the latched bark IRQ also
 * has to be deasserted, exactly like mtk_wdt_isr() does.  Do both from a
 * thread and record progress in RAM so a reset can be classified later.
 */
#include <linux/kthread.h>
#include <linux/delay.h>
#include <linux/timer.h>
#include <linux/ktime.h>
#include <linux/notifier.h>
#include <linux/panic_notifier.h>

#define DOOV_HB_ADDR	0x47a3f200
#define DOOV_PANIC_ADDR	0x47a3f300

#define WDT_MODE	0x00
#define WDT_LENGTH	0x04
#define WDT_RST		0x08
#define WDT_STATUS	0x0c
#define WDT_RST_RELOAD	0x1971
#define WDT_MODE_EN		(1 << 0)
#define WDT_MODE_IRQ_LEVEL_EN	(1 << 5)
#define WDT_MODE_KEY	0x22000000

static void __iomem *doov_hb_base;
static void __iomem *doov_panic_base;
static u32 doov_ping_count;

static void doov_hb_update(void)
{
	static u32 seq;

	if (!doov_hb_base)
		doov_hb_base = ioremap(DOOV_HB_ADDR, 0x40);
	if (!doov_hb_base)
		return;
	writel(0x4244484f, doov_hb_base + 0x00);	/* "OHDB" */
	writel(++seq, doov_hb_base + 0x04);
	writeq(ktime_get_ns(), doov_hb_base + 0x08);
	writel(doov_ping_count, doov_hb_base + 0x10);
}

static void doov_hb_timer_fn(struct timer_list *t)
{
	doov_hb_update();
	mod_timer(t, jiffies + msecs_to_jiffies(250));
}
static DEFINE_TIMER(doov_hb_timer, doov_hb_timer_fn);

static int __init doov_hb_init(void)
{
	doov_hb_update();
	mod_timer(&doov_hb_timer, jiffies + msecs_to_jiffies(250));
	return 0;
}
late_initcall(doov_hb_init);

/* Panic marker: unlike text, it tells us even after DRAM has decayed. */
static int doov_panic_notify(struct notifier_block *nb, unsigned long event,
			     void *data)
{
	if (doov_panic_base) {
		writel(0x314e4150, doov_panic_base + 0x00);	/* "PAN1" */
		writeq(ktime_get_ns(), doov_panic_base + 0x08);
	}
	return NOTIFY_OK;
}

static struct notifier_block doov_panic_nb = {
	.notifier_call = doov_panic_notify,
};

static int __init doov_panic_init(void)
{
	doov_panic_base = ioremap(DOOV_PANIC_ADDR, 0x40);
	atomic_notifier_chain_register(&panic_notifier_list, &doov_panic_nb);
	return 0;
}
core_initcall(doov_panic_init);

static int doov_wdt_thread(void *data)
{
	void __iomem *w = data;

	while (!kthread_should_stop()) {
		u32 reg;

		/* deassert a latched dual-mode bark IRQ */
		reg = readl(w + WDT_MODE);
		writel((reg ^ WDT_MODE_IRQ_LEVEL_EN) | WDT_MODE_KEY,
		       w + WDT_MODE);
		udelay(70);
		reg = readl(w + WDT_MODE);
		writel((reg ^ WDT_MODE_IRQ_LEVEL_EN) | WDT_MODE_KEY,
		       w + WDT_MODE);

		writel(WDT_RST_RELOAD, w + WDT_RST);
		doov_ping_count++;
		msleep(1000);
	}
	return 0;
}

static int __init doov_wdt_pet_init(void)
{
	void __iomem *w = ioremap(0x10007000, 0x100);
	u32 mode, reg;

	if (!w)
		return 0;

	mode = readl(w + WDT_MODE);
	pr_info("DOOV: TOPRGU before pet mode=%08x length=%08x status=%08x\n",
		mode, readl(w + WDT_LENGTH), readl(w + WDT_STATUS));

	/*
	 * Disarm the AP-visible watchdog so a stale dual-mode bark cannot
	 * reset us.  Keep petting in case ATF re-arms it or only the
	 * reload/IRQ-clear path really matters.
	 */
	reg = readl(w + WDT_MODE);
	writel((reg & ~WDT_MODE_EN) | WDT_MODE_KEY, w + WDT_MODE);
	pr_info("DOOV: TOPRGU after disable mode=%08x\n", readl(w + WDT_MODE));

	kthread_run(doov_wdt_thread, w, "doov-wdt");
	return 0;
}
late_initcall(doov_wdt_pet_init);
