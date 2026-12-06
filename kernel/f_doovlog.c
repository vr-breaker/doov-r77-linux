// SPDX-License-Identifier: GPL-2.0
/*
 * DOOV R77 bring-up: USB vendor function exposing the live kernel log.
 *
 * The MT6765 MUSB gadget data path in mainline can wedge the CPU when bulk
 * endpoints carry traffic, while EP0 enumeration is reliable.  This
 * function therefore has *no* endpoints: the host fetches the kernel log
 * ring with vendor control requests on EP0 only.
 *
 * Protocol (bmRequestType = 0xc1, vendor, interface, wIndex = bInterface):
 *   0x01 INFO  wValue=0, wLength>=36 -> struct doovlog_info
 *   0x02 READ  wValue=chunk index (relative to info.base),
 *              wLength<=4096       -> raw log bytes
 *
 * The chunk index is relative to info.base so it never wraps while the
 * 512 KiB ring is being followed.
 */

#include <linux/export.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/sizes.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/unaligned.h>
#include <linux/usb/composite.h>
#include <linux/usb/gadget.h>

#define DOOVLOG_MAGIC		0x31474c44	/* "DLG1" */
/*
 * Big EP0 transfers: the controller wedges after a limited number of
 * control transactions, so fetch 4 KiB per setup instead of 64 bytes.
 * The composite EP0 buffer is 4 KiB and MUSB PIO handles the packets.
 */
#define DOOVLOG_CHUNK		SZ_4K
#define DOOVLOG_INFO_LEN	36

#define DOOVLOG_REQ_INFO	0x01
#define DOOVLOG_REQ_READ	0x02

extern u64 doov_log_head_get(void);
extern size_t doov_log_read(u64 pos, void *dst, size_t len);

struct f_doovlog_opts {
	struct usb_function_instance func_inst;
	struct mutex lock;
	int refcnt;
};

struct f_doovlog {
	struct usb_function func;
};

static struct usb_interface_descriptor doovlog_intf = {
	.bLength =		USB_DT_INTERFACE_SIZE,
	.bDescriptorType =	USB_DT_INTERFACE,
	.bNumEndpoints =	0,
	.bInterfaceClass =	USB_CLASS_VENDOR_SPEC,
	.bInterfaceSubClass =	0,
	.bInterfaceProtocol =	0,
};

static struct usb_descriptor_header *doovlog_descs[] = {
	(struct usb_descriptor_header *)&doovlog_intf,
	NULL,
};

static inline struct f_doovlog *func_to_doovlog(struct usb_function *f)
{
	return container_of(f, struct f_doovlog, func);
}

static void doovlog_complete(struct usb_ep *ep, struct usb_request *req)
{
}

static int doovlog_setup(struct usb_function *f,
			 const struct usb_ctrlrequest *ctrl)
{
	struct usb_composite_dev *cdev = f->config->cdev;
	struct usb_request *req = cdev->req;
	u16 w_index = le16_to_cpu(ctrl->wIndex);
	u16 w_value = le16_to_cpu(ctrl->wValue);
	u16 w_length = le16_to_cpu(ctrl->wLength);
	int value = -EOPNOTSUPP;

	if ((ctrl->bRequestType & USB_TYPE_MASK) != USB_TYPE_VENDOR)
		return -EOPNOTSUPP;
	if ((ctrl->bRequestType & USB_RECIP_MASK) != USB_RECIP_INTERFACE)
		return -EOPNOTSUPP;
	if (w_index != doovlog_intf.bInterfaceNumber)
		return -EOPNOTSUPP;
	if (!(ctrl->bRequestType & USB_DIR_IN))
		return -EOPNOTSUPP;

	switch (ctrl->bRequest) {
	case DOOVLOG_REQ_INFO: {
		u64 head = doov_log_head_get();
		u64 tail = head > SZ_512K ? head - SZ_512K : 0;
		u64 base = tail & ~(u64)(DOOVLOG_CHUNK - 1);

		put_unaligned_le32(DOOVLOG_MAGIC, req->buf + 0);
		put_unaligned_le32(DOOVLOG_CHUNK, req->buf + 4);
		put_unaligned_le64(head, req->buf + 8);
		put_unaligned_le64(tail, req->buf + 16);
		put_unaligned_le64(base, req->buf + 24);
		put_unaligned_le32(SZ_512K, req->buf + 32);
		value = min_t(u16, w_length, DOOVLOG_INFO_LEN);
		break;
	}
	case DOOVLOG_REQ_READ: {
		u64 head = doov_log_head_get();
		u64 tail = head > SZ_512K ? head - SZ_512K : 0;
		u64 base = tail & ~(u64)(DOOVLOG_CHUNK - 1);
		u64 pos = base + (u64)w_value * DOOVLOG_CHUNK;
		size_t len = min_t(u16, w_length, DOOVLOG_CHUNK);

		value = doov_log_read(pos, req->buf, len);
		break;
	}
	default:
		return -EOPNOTSUPP;
	}

	req->zero = 0;
	req->length = value;
	req->complete = doovlog_complete;
	value = usb_ep_queue(cdev->gadget->ep0, req, GFP_ATOMIC);
	if (value < 0)
		ERROR(cdev, "doovlog: ep0 queue failed %d\n", value);
	return value;
}

static int doovlog_bind(struct usb_configuration *c, struct usb_function *f)
{
	struct usb_composite_dev *cdev = c->cdev;
	int id;

	id = usb_interface_id(c, f);
	if (id < 0)
		return id;
	doovlog_intf.bInterfaceNumber = id;
	DBG(cdev, "doovlog: interface %d\n", id);

	return usb_assign_descriptors(f, doovlog_descs, doovlog_descs,
				      NULL, NULL);
}

static void doovlog_unbind(struct usb_configuration *c, struct usb_function *f)
{
	usb_free_all_descriptors(f);
}

static int doovlog_set_alt(struct usb_function *f, unsigned int intf,
			   unsigned int alt)
{
	return 0;
}

static void doovlog_disable(struct usb_function *f)
{
}

static void doovlog_free_func(struct usb_function *f)
{
	struct f_doovlog_opts *opts;

	opts = container_of(f->fi, struct f_doovlog_opts, func_inst);
	mutex_lock(&opts->lock);
	opts->refcnt--;
	mutex_unlock(&opts->lock);
	kfree(func_to_doovlog(f));
}

static struct usb_function *doovlog_alloc(struct usb_function_instance *fi)
{
	struct f_doovlog_opts *opts;
	struct f_doovlog *dl;

	dl = kzalloc_obj(*dl);
	if (!dl)
		return ERR_PTR(-ENOMEM);

	opts = container_of(fi, struct f_doovlog_opts, func_inst);
	mutex_lock(&opts->lock);
	opts->refcnt++;
	mutex_unlock(&opts->lock);

	dl->func.name = "doovlog";
	dl->func.bind = doovlog_bind;
	dl->func.unbind = doovlog_unbind;
	dl->func.set_alt = doovlog_set_alt;
	dl->func.disable = doovlog_disable;
	dl->func.setup = doovlog_setup;
	dl->func.free_func = doovlog_free_func;

	return &dl->func;
}

static void doovlog_free_instance(struct usb_function_instance *fi)
{
	struct f_doovlog_opts *opts;

	opts = container_of(fi, struct f_doovlog_opts, func_inst);
	mutex_destroy(&opts->lock);
	kfree(opts);
}

static const struct config_item_type doovlog_func_type = {
	.ct_owner = THIS_MODULE,
};

static struct usb_function_instance *doovlog_alloc_instance(void)
{
	struct f_doovlog_opts *opts;

	opts = kzalloc_obj(*opts);
	if (!opts)
		return ERR_PTR(-ENOMEM);
	mutex_init(&opts->lock);
	opts->func_inst.free_func_inst = doovlog_free_instance;
	config_group_init_type_name(&opts->func_inst.group, "",
				    &doovlog_func_type);
	return &opts->func_inst;
}

DECLARE_USB_FUNCTION_INIT(doovlog, doovlog_alloc_instance, doovlog_alloc);
MODULE_DESCRIPTION("DOOV R77 EP0 kernel-log function");
MODULE_LICENSE("GPL");
