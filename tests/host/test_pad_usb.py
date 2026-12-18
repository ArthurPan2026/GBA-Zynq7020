"""Exercise real host descriptor and pad transport code against a fake USB bus."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src/ps/app/src"
USB = SRC / "third-party/CherryUSB"
PS = ROOT / "tests/host/ps"


BUS = r"""
#include <assert.h>
static unsigned mock_depth;
#define uxQueueMessagesWaitingFromISR(q) mock_depth
#define uxQueueMessagesWaiting(q) mock_depth
#include <stdio.h>
#include "UsbHost/Src/ps_app_usbhost_report_channel.c"
#define DESC_bLength 0
#define DESC_bDescriptorType 1
static PsAppUsbHostImplContext ctx;
static PsAppUsbHostContext pub;
static PsAppInputContext input;
static PsAppUsbHostState state;
static u8 rx[64], tx[64];
static unsigned depth, submissions, deliveries, outs, descriptor_reads, detaches;
static int short_read;
void PsAppUsbHost_ForceLogicalDetachIfGeneration(PsAppUsbHostImplContext *c,u32 g,const char *r) {assert(0);}
XStatus PsAppUsbHost_PortResetImplForGeneration(PsAppUsbHostContext *c,u32 g) {assert(0); return XST_FAILURE;}
u32 Xil_In32(UINTPTR address) {assert(0);return 0;}

size_t usb_osal_enter_critical_section(void) { return ++depth; }
void usb_osal_leave_critical_section(size_t old) { assert(depth == old && depth); --depth; }
void usb_osal_msleep(uint32_t ms) { assert(!depth); }
PsAppUsbHostImplContext *PsAppUsbHost_ImplGetContext(void) { return &ctx; }
PsAppUsbHostState *PsAppUsbHost_GetState(PsAppUsbHostImplContext *c) { return &state; }
void PsAppUsbHost_ResetDeviceIdentity(PsAppUsbHostState *s) {}
void PsAppUsbHost_UpdateStateFromXbox(PsAppUsbHostImplContext *c, struct usbh_xbox *pad) {
    state.xbox_interface_active = 1;
}
TickType_t PsAppTime_MsToTicksCeil(uint32_t ms) { return (ms + 9) / 10; }
const PsAppInputDriver *PsAppInputDriver_Select(const PsAppInputUsbDeviceInfo *info) {
    return NULL;
}
int usbh_submit_urb(struct usbh_urb *u) {
    assert(u->hport->connected);
    if (u->ep->bEndpointAddress & 0x80) {
        assert(!u->timeout && u->transfer_buffer == rx && u->complete);
        assert(u->ep->wMaxPacketSize == u->transfer_buffer_length);
        u->errorcode = -USB_ERR_BUSY;
        ++submissions;
    } else {
        assert(ctx.protocol_id == PAD_GIP && u->transfer_buffer == tx);
        ++outs;
    }
    return 0;
}
int usbh_kill_urb(struct usbh_urb *u) {
    if (u->complete) u->complete(u->arg, -USB_ERR_SHUTDOWN);
    return 0;
}
int usbh_control_transfer(struct usbh_hubport *port, struct usb_setup_packet *s, uint8_t *buffer) {
    assert(!depth && s->bmRequestType == 0x81 && s->bRequest == 6 && s->wValue == 0x2200);
    assert(s->wIndex == 1 && s->wLength == 300);
    ++descriptor_reads;
    buffer[0] = 5;
    return 300 - short_read;
}
int PadService_Probe(PsAppInputUsbDeviceInfo *info, const uint8_t *data, size_t len) {
    assert(!depth);
    if (data) {
        assert(len == 300 && data[0] == 5 && info->ep_in_mps == 8);
        info->protocol_id = PAD_HID;
        info->probe_token = 77;
        info->descriptor_crc = 0x1248;
    } else info->protocol_id = PAD_GIP;
    return 1;
}
XStatus PsAppInput_QueueUsbAttach(PsAppInputContext *c, const PsAppInputUsbDeviceInfo *info,
                                u8 *driver, u32 *policy) {
    assert(!depth && info->device_generation != 0);
    if (info->protocol_id == PAD_HID)
        assert(info->probe_token == 77 && info->descriptor_crc == 0x1248);
    c->producer_generation = c->active_device_generation = info->device_generation;
    *driver = PS_APP_INPUT_DRIVER_ID_GAMEPAD;
    *policy = 0;
    return XST_SUCCESS;
}
XStatus PsAppInput_OnTransportReport(PsAppInputContext *c, u32 gen, const u8 *d, u32 len) {
    assert(gen == c->active_device_generation && d == rx && len <= 64);
    ++deliveries;
    return XST_SUCCESS;
}
XStatus PsAppInput_OnUsbDetachedGeneration(PsAppInputContext *c, u32 gen) {
    assert(gen == c->active_device_generation);
    ++detaches;
    return XST_SUCCESS;
}
"""

TEST = r"""
static struct usbh_hubport port;
static struct usb_setup_packet setup;
static u8 multi[] = {
    9,2,62,0,2,1,0,128,50,
    9,4,0,0,1,3,1,1,0, 9,0x21,17,1,0,1,0x22,60,0, 7,5,0x81,3,8,0,10,
    9,4,1,0,1,3,0,0,0, 12,0x21,17,1,0,2,0x23,2,0,0x22,44,1, 7,5,0x82,3,8,0,1
};
static u8 gip[] = {
    9,2,32,0,1,1,0,128,50,
    9,4,0,0,2,255,0x47,0xd0,0, 7,5,0x81,3,64,0,1, 7,5,2,3,64,0,1
};

static int parse(u8 *buf, size_t len) {
    port.raw_config_desc = buf;
    return parse_config_descriptor(&port, (struct usb_configuration_descriptor*)buf, len);
}

int main(void) {
    ctx.int_in_report_buffer_ptr = rx;
    ctx.int_out_report_buffer_ptr = tx;
    ctx.int_in_report_buffer_size = sizeof(rx);
    ctx.int_out_report_buffer_size = sizeof(tx);
    ctx.public_context_ptr = &pub;
    pub.input = &input;
    port.setup = &setup;
    port.connected = true;
    port.speed = USB_SPEED_FULL;
    assert(sizeof(multi) == multi[2]);
    assert(PsAppUsbHost_ReportLength(multi, sizeof(multi), 0) == 60);
    assert(PsAppUsbHost_ReportLength(multi, sizeof(multi), 1) == 300);
    assert(PsAppUsbHost_ReportLength(multi, sizeof(multi), 2) == 0);
    for (unsigned i = 0; i < 55; i++)
        assert(PsAppUsbHost_ReportLength(multi, i, 1) == 0);
    /* Truncation, endpoint before interface, count mismatches, missing
       alternate setting zero, invalid endpoint numbers and intervals. */
    for (unsigned i = 10; i < sizeof(multi); ++i) {
        multi[2] = i;
        assert(parse(multi, i) < 0);
    }
    multi[2] = sizeof(multi);
    const u8 bad[][2] = {{4,9},{9,0},{10,5},{13,0},{13,9},{27,6},{29,0x80},
                         {36,0},{37,1},{38,2},{55,8},{59,0},{61,0}};
    for (unsigned i = 0; i < sizeof(bad)/sizeof(*bad); ++i) {
        unsigned at = bad[i][0];
        u8 saved = multi[at];
        multi[at] = bad[i][1];
        assert(parse(multi, sizeof(multi)) < 0);
        multi[at] = saved;
    }
    assert(parse(multi, sizeof(multi)) == 0);
    assert(s_pad_hid.class_driver->connect(&port,0) < 0 && !descriptor_reads);
    short_read = 1;
    assert(s_pad_driver.connect(&port,1) < 0 && !ctx.active_xbox_ptr);
    short_read = 0;
    /* An earlier UART injection advanced the consumer past the producer. */
    input.producer_generation = 1;
    input.active_device_generation = 3;
    struct usbh_urb old = {0};
    for (unsigned j = 0; j < 100; ++j) {
        assert(s_pad_driver.connect(&port,1) == 0 && ctx.active_device_generation == 4+j);
        assert(s_pad_driver.connect(&port,0) < 0);
        struct usbh_urb *urb = &ctx.active_xbox_ptr->intin_urb;
        assert(urb->errorcode == -USB_ERR_BUSY);
        if (j) {
            assert(old.transfer_buffer == urb->transfer_buffer && old.arg != urb->arg);
            unsigned baseline = submissions;
            old.complete(old.arg, 8);
            old.complete(old.arg, -USB_ERR_IO);
            assert(deliveries == j && submissions == baseline && !ctx.intin_retry_pending);
            assert(ctx.waiting_first_input_after_attach && !ctx.first_report_log_pending);
        }
        old = *urb;
        rx[0] = j;
        urb->errorcode = 0;
        urb->complete(urb->arg, 8);
        assert(ctx.sticky_first_report[0] == j && deliveries == j+1);
        assert(!s_pad_driver.disconnect(&port,1) && !ctx.active_xbox_ptr);
    }
    assert(detaches == 100 && !outs && submissions == 200);
    assert(parse(gip, sizeof(gip)) == 0);
    port.device_desc.idVendor = 0x045e;
    port.device_desc.idProduct = 0xdead;
    assert(s_pad_gip.class_driver->connect(&port,0) < 0 && !outs);
    port.device_desc.idProduct = 0x0b12;
    ctx.active_device_generation = input.producer_generation = input.active_device_generation = UINT32_MAX;
    assert(s_pad_driver.connect(&port,0) == 0 && ctx.active_device_generation == 1);
    assert(outs == 1 && tx[0] == 5 && tx[1] == 0x20);
    struct usbh_urb *g = &ctx.active_xbox_ptr->intin_urb;
    memcpy(rx, (u8[]){7,0x30,9,2,1,0}, 6);
    old.complete(old.arg, 6);
    assert(!ctx.gip_ack_pending);
    input.event_queue=(void*)1;
    mock_depth=PS_APP_INPUT_EVENT_QUEUE_DEPTH-8;
    unsigned pre=submissions;
    g->errorcode = 0;
    g->complete(g->arg, 6);
    assert(ctx.poll_deferred && ctx.high_water==mock_depth && submissions==pre);
    assert(outs == 1 && ctx.gip_ack_pending);
    PsAppUsbHost_ServiceIntInRecovery(&ctx);
    assert(ctx.poll_deferred && submissions==pre);
    mock_depth=0;
    PsAppUsbHost_ServiceIntInRecovery(&ctx);
    assert(!ctx.poll_deferred && submissions==pre+1);
    assert(outs == 2 && tx[0] == 1 && tx[2] == 9 && tx[5] == 7 && !ctx.gip_ack_pending);
    assert(!s_pad_driver.disconnect(&port,0) && depth == 0);
    puts("USB mock: 100 reconnects, 99 stale callback pairs, composite HID, short transfer and GIP ACK passed");
}
"""


class UsbTransport(unittest.TestCase):
    def test_host(self):
        core = (USB / "core/usbh_core.c").read_text(encoding="utf-8")
        parser = core[core.index("static int parse_config_descriptor"):core.index("static void usbh_print_setup")]
        drivers = (SRC / "Input/Drivers/ps_app_input_driver.c").read_text(encoding="utf-8")
        generation = drivers[drivers.index("u8 PsAppInputDriver_IsGenerationValid"):
                             drivers.index("u8 PsAppInputDriver_IsReportGenerationCurrent")]
        with tempfile.TemporaryDirectory() as work:
            tmp = Path(work)
            (tmp / "xparameters.h").write_text("#define XPAR_USB0_BASEADDR 0\n")
            (tmp / "xusbps_hw.h").write_text(
                "#define XUSBPS_PORTSCR1_OFFSET 0\n#define XUSBPS_PORTSCR_CCS_MASK 1\n"
                "#define XUSBPS_PORTSCR_PR_MASK 2\n")
            model = tmp / "pad_usb.c"
            model.write_text(BUS + parser + generation + TEST, encoding="utf-8")
            exe = tmp / "pad_usb.exe"
            paths = [tmp, PS / "handoff", PS / "stubs", SRC, ROOT / "src/generated/ps", USB, USB / "core",
                     USB / "class/vendor/xbox", USB / "class/hub", USB / "common"]
            subprocess.run(["gcc", "-std=gnu11", "-O2", "-ffunction-sections", "-Wl,--gc-sections",
                            *[f"-I{p}" for p in paths], model,
                            SRC / "Input/Drivers/ps_app_input_profile.c", "-o", exe], check=True)
            subprocess.run([exe], check=True, timeout=10)
