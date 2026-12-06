// SPDX-License-Identifier: GPL-2.0
/*
 * DOOV R77 bring-up framebuffer console.
 *
 * LK initialises the R61318 DSI panel and leaves the display controller
 * scanning out its framebuffer.  Rather than re-initialise MMSYS/DSI, wrap
 * that buffer and let fbcon draw on it.  Registration happens from a
 * late_initcall (not a platform device) so it cannot be skipped by the
 * device-tree population path.
 *
 * The boot command line must include pd_ignore_unused, otherwise genpd
 * powers off the DISP domain before this runs and the panel freezes on the
 * LK splash.
 */

#include <linux/fb.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>

/* Set to 1 to re-enable the on-screen console (see logbook). */
#define DOOV_FB_ENABLE		1

#define DOOV_FB_DEFAULT_PHYS	0x7efe0000UL
#define DOOV_FB_DEFAULT_SIZE	0x12c000UL	/* 480 * 640 * 4 */
#define DOOV_FB_DEFAULT_W	480
#define DOOV_FB_DEFAULT_H	640

#if DOOV_FB_ENABLE

struct doov_fb_par {
	u32 palette[16];
};

static int doov_fb_setcolreg(unsigned int regno, unsigned int red,
			     unsigned int green, unsigned int blue,
			     unsigned int transp, struct fb_info *info)
{
	struct doov_fb_par *par = info->par;
	u32 val;

	if (regno >= ARRAY_SIZE(par->palette))
		return 1;

	val = ((red & 0xff) << info->var.red.offset) |
	      ((green & 0xff) << info->var.green.offset) |
	      ((blue & 0xff) << info->var.blue.offset) |
	      ((transp & 0xff) << info->var.transp.offset);
	par->palette[regno] = val;
	return 0;
}

static const struct fb_ops doov_fb_ops = {
	.owner		= THIS_MODULE,
	FB_DEFAULT_IOMEM_OPS,
	.fb_setcolreg	= doov_fb_setcolreg,
};

static int __init doov_fb_register(phys_addr_t phys, resource_size_t size,
				   u32 width, u32 height, u32 stride)
{
	struct fb_info *info;
	struct doov_fb_par *par;
	int ret;

	info = framebuffer_alloc(sizeof(*par), NULL);
	if (!info)
		return -ENOMEM;
	par = info->par;

	info->screen_base = ioremap_wc(phys, size);
	if (!info->screen_base) {
		ret = -ENOMEM;
		goto err_release;
	}
	info->screen_size = size;

	strscpy((char *)info->fix.id, "doov-fb", sizeof(info->fix.id));
	info->fix.smem_start = phys;
	info->fix.smem_len = size;
	info->fix.type = FB_TYPE_PACKED_PIXELS;
	info->fix.visual = FB_VISUAL_TRUECOLOR;
	info->fix.line_length = stride;
	info->fix.accel = FB_ACCEL_NONE;

	info->var.xres = width;
	info->var.yres = height;
	info->var.xres_virtual = width;
	info->var.yres_virtual = height;
	info->var.bits_per_pixel = 32;
	info->var.red.offset = 16;
	info->var.red.length = 8;
	info->var.green.offset = 8;
	info->var.green.length = 8;
	info->var.blue.offset = 0;
	info->var.blue.length = 8;
	info->var.transp.offset = 24;
	info->var.transp.length = 8;
	info->var.activate = FB_ACTIVATE_NOW;
	info->var.vmode = FB_VMODE_NONINTERLACED;
	info->var.height = -1;
	info->var.width = -1;

	info->fbops = &doov_fb_ops;
	info->pseudo_palette = par->palette;

	ret = register_framebuffer(info);
	if (ret) {
		pr_err("doov-fb: register_framebuffer failed: %d\n", ret);
		goto err_unmap;
	}

	pr_info("doov-fb: fb%d %ux%u %ubpp stride %u at %pa\n",
		info->node, width, height, 32, stride, &phys);
	return 0;

err_unmap:
	iounmap(info->screen_base);
err_release:
	framebuffer_release(info);
	return ret;
}

static int __init doov_fb_init(void)
{
	struct device_node *np;
	struct resource res;
	phys_addr_t phys = DOOV_FB_DEFAULT_PHYS;
	resource_size_t size = DOOV_FB_DEFAULT_SIZE;
	u32 width = DOOV_FB_DEFAULT_W;
	u32 height = DOOV_FB_DEFAULT_H;
	u32 stride = DOOV_FB_DEFAULT_W * 4;

	np = of_find_compatible_node(NULL, NULL, "doov,r77-framebuffer");
	if (np) {
		if (of_address_to_resource(np, 0, &res) == 0) {
			phys = res.start;
			size = resource_size(&res);
		}
		of_property_read_u32(np, "width", &width);
		of_property_read_u32(np, "height", &height);
		stride = width * 4;
		of_property_read_u32(np, "stride", &stride);
		of_node_put(np);
	}

	return doov_fb_register(phys, size, width, height, stride);
}
late_initcall(doov_fb_init);

#endif /* DOOV_FB_ENABLE */

MODULE_DESCRIPTION("DOOV R77 LK framebuffer console");
MODULE_LICENSE("GPL");
