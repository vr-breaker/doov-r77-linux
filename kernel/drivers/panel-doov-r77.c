// SPDX-License-Identifier: GPL-2.0-only
/*
 * DOOV R77 480x640 MIPI DSI panel (R61318 / ST7703-class controller).
 *
 * First bring-up strategy: the stock LK already initialised the panel and
 * keeps the splash on screen.  If the reset line is deasserted at probe, the
 * driver takes the DSI link over without resetting or re-initialising the
 * panel (property "doov,lk-handoff").  A cold reset path is provided for later
 * once the real stock init sequence is extracted.
 *
 * The visible mode is 480x640 @ 60 Hz, 2 DSI lanes.  This is deliberately a
 * board driver, not panel-simple: panel-simple would reset the panel and lose
 * the LK image before the mainline display pipeline is ready.
 */

#include <linux/delay.h>
#include <linux/device.h>
#include <linux/kernel.h>
#include <linux/gpio/consumer.h>
#include <linux/mod_devicetable.h>
#include <linux/module.h>
#include <linux/property.h>

#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_panel.h>

struct doov_panel {
	struct drm_panel panel;
	struct mipi_dsi_device *dsi;
	struct gpio_desc *reset;
	bool lk_handoff;
	bool from_lk;
};

static const struct drm_display_mode doov_panel_mode = {
	/* 540 * 682 * 60 / 1000 = 22096 kHz */
	.clock = 22096,
	.hdisplay = 480,
	.hsync_start = 500,
	.hsync_end = 520,
	.htotal = 540,
	.vdisplay = 640,
	.vsync_start = 666,
	.vsync_end = 668,
	.vtotal = 682,
};

/*
 * Fallback only.  The actual R61318 sequence must be extracted from the stock
 * 4.19 LCM driver before cold boot is expected to work.  These are the common
 * Raydium power/format commands; they are not a substitute for the real
 * gamma/porch table.
 */
static const u8 doov_panel_init[] = {
	0xb0, 0x00,
	0xb3, 0x00,
	0xb6, 0x32,
	0x3a, 0x77,		/* 24 bpp */
	0x36, 0x0a,		/* MADCTL */
};

static int doov_panel_write(struct doov_panel *ctx, const u8 *buf, size_t len)
{
	ssize_t ret;

	if (buf[0] < 0xb0)
		ret = mipi_dsi_dcs_write_buffer(ctx->dsi, buf, len);
	else
		ret = mipi_dsi_generic_write(ctx->dsi, buf, len);

	if (ret < 0)
		return ret;
	return ret == len ? 0 : -EIO;
}

static int doov_panel_prepare(struct drm_panel *panel)
{
	struct doov_panel *ctx = container_of(panel, struct doov_panel, panel);
	int ret;
	size_t i;

	ctx->from_lk = ctx->lk_handoff &&
		       gpiod_get_value_cansleep(ctx->reset) == 1;
	if (ctx->from_lk) {
		dev_info(&ctx->dsi->dev,
			 "taking over LK-initialised panel without reset\n");
		return 0;
	}

	/* Cold path: assert reset (active low), then release. */
	ret = gpiod_direction_output(ctx->reset, 0);
	if (ret)
		return ret;
	msleep(20);
	gpiod_set_value_cansleep(ctx->reset, 1);
	msleep(150);

	for (i = 0; i < ARRAY_SIZE(doov_panel_init); i += 2) {
		u8 cmd[2] = { doov_panel_init[i], doov_panel_init[i + 1] };

		ret = doov_panel_write(ctx, cmd, sizeof(cmd));
		if (ret)
			return ret;
	}

	ret = mipi_dsi_dcs_exit_sleep_mode(ctx->dsi);
	if (ret)
		return ret;
	msleep(120);
	ret = mipi_dsi_dcs_set_display_on(ctx->dsi);
	if (ret)
		return ret;
	msleep(20);

	return 0;
}

static int doov_panel_enable(struct drm_panel *panel)
{
	return 0;
}

static int doov_panel_disable(struct drm_panel *panel)
{
	return 0;
}

static int doov_panel_unprepare(struct drm_panel *panel)
{
	struct doov_panel *ctx = container_of(panel, struct doov_panel, panel);

	if (ctx->from_lk) {
		/* Leave the panel as LK left it; do not sleep it during handoff. */
		return 0;
	}

	mipi_dsi_dcs_set_display_off(ctx->dsi);
	mipi_dsi_dcs_enter_sleep_mode(ctx->dsi);
	msleep(120);
	gpiod_set_value_cansleep(ctx->reset, 0);
	msleep(120);
	return 0;
}

static int doov_panel_get_modes(struct drm_panel *panel,
				struct drm_connector *connector)
{
	struct drm_display_mode *mode;

	mode = drm_mode_duplicate(connector->dev, &doov_panel_mode);
	if (!mode)
		return 0;
	mode->type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED;
	drm_mode_set_name(mode);
	drm_mode_probed_add(connector, mode);
	connector->display_info.bpc = 8;
	connector->display_info.width_mm = 47;
	connector->display_info.height_mm = 63;
	return 1;
}

static const struct drm_panel_funcs doov_panel_funcs = {
	.prepare = doov_panel_prepare,
	.enable = doov_panel_enable,
	.disable = doov_panel_disable,
	.unprepare = doov_panel_unprepare,
	.get_modes = doov_panel_get_modes,
};

static int doov_panel_probe(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct doov_panel *ctx;
	int ret;

	ctx = devm_drm_panel_alloc(dev, struct doov_panel, panel,
				   &doov_panel_funcs, DRM_MODE_CONNECTOR_DSI);
	if (IS_ERR(ctx))
		return PTR_ERR(ctx);

	ctx->reset = devm_gpiod_get(dev, "reset", GPIOD_ASIS);
	if (IS_ERR(ctx->reset))
		return dev_err_probe(dev, PTR_ERR(ctx->reset),
				     "cannot get panel reset\n");

	ctx->lk_handoff = device_property_read_bool(dev, "doov,lk-handoff");
	ctx->dsi = dsi;
	ctx->panel.prepare_prev_first = true;

	dsi->lanes = 2;
	dsi->format = MIPI_DSI_FMT_RGB888;
	dsi->mode_flags = MIPI_DSI_MODE_VIDEO |
			  MIPI_DSI_MODE_VIDEO_SYNC_PULSE |
			  MIPI_DSI_MODE_LPM |
			  MIPI_DSI_CLOCK_NON_CONTINUOUS;
	mipi_dsi_set_drvdata(dsi, ctx);

	ret = drm_panel_of_backlight(&ctx->panel);
	if (ret)
		return ret;

	drm_panel_add(&ctx->panel);
	ret = mipi_dsi_attach(dsi);
	if (ret) {
		drm_panel_remove(&ctx->panel);
		return dev_err_probe(dev, ret, "cannot attach panel to DSI\n");
	}

	return 0;
}

static void doov_panel_remove(struct mipi_dsi_device *dsi)
{
	struct doov_panel *ctx = mipi_dsi_get_drvdata(dsi);

	mipi_dsi_detach(dsi);
	drm_panel_remove(&ctx->panel);
}

static const struct of_device_id doov_panel_of_match[] = {
	{ .compatible = "doov,r77-panel" },
	{ }
};
MODULE_DEVICE_TABLE(of, doov_panel_of_match);

static struct mipi_dsi_driver doov_panel_driver = {
	.probe = doov_panel_probe,
	.remove = doov_panel_remove,
	.driver = {
		.name = "panel-doov-r77",
		.of_match_table = doov_panel_of_match,
	},
};
module_mipi_dsi_driver(doov_panel_driver);

MODULE_DESCRIPTION("DOOV R77 R61318 480x640 MIPI DSI panel");
MODULE_LICENSE("GPL");
