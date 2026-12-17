#include "UsbHost/Src/ps_app_usbhost_impl_internal.h"
#include "UsbHost/Src/ps_app_usbhost_internal.h"

#include <string.h>

#include "Input/Inc/ps_app_input.h"
#include "Input/Inc/ps_app_input_driver.h"
#include "Common/Inc/ps_app_time.h"
#include "Gamepad/pad_service.h"

#include "ps_log.h"
#include "xil_io.h"

#include "usb_errno.h"
#include "usb_osal.h"

static void PsAppUsbHost_IntInResubmit(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class);

static void PsAppUsbHost_LogFirstInputReport(PsAppUsbHostImplContext *impl_ctx,
                                                  const u8 *report,
                                                  u32 report_len)
{
    u32 dump_len;
    u32 idx;
    size_t flags;

    if ((impl_ctx == NULL) || (report == NULL) || (report_len == 0U)) {
        return;
    }

    dump_len = (report_len > sizeof(impl_ctx->sticky_first_report)) ?
               (u32)sizeof(impl_ctx->sticky_first_report) : report_len;
    flags = usb_osal_enter_critical_section();
    impl_ctx->sticky_first_report_valid = 1U;
    impl_ctx->sticky_first_report_len =
        (u8)((report_len > 255U) ? 255U : report_len);
    impl_ctx->sticky_first_report_dump_len = (u8)dump_len;
    for (idx = 0U; idx < dump_len; ++idx) {
        impl_ctx->sticky_first_report[idx] = report[idx];
    }
    for (; idx < sizeof(impl_ctx->sticky_first_report); ++idx) {
        impl_ctx->sticky_first_report[idx] = 0U;
    }
    impl_ctx->first_report_log_pending = 1U;
    usb_osal_leave_critical_section(flags);
}

XStatus PsAppUsbHost_SubmitInterruptOut(PsAppUsbHostImplContext *impl_ctx,
                                        struct usbh_xbox *xbox_class,
                                        const u8 *payload,
                                        u32 payload_len,
                                        u32 timeout_ms)
{
    PsAppUsbHostState *state;
    int ret;

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (impl_ctx == NULL) || (xbox_class == NULL) || (payload == NULL) ||
        (payload_len == 0U) || (payload_len > impl_ctx->int_out_report_buffer_size) ||
        (xbox_class->hport == NULL) || (xbox_class->intout == NULL) ||
        (impl_ctx->int_out_report_buffer_ptr == NULL)) {
        return XST_INVALID_PARAM;
    }

    if (impl_ctx->active_xbox_ptr != xbox_class || !xbox_class->hport->connected ||
        payload_len > USB_GET_MAXPACKETSIZE(xbox_class->intout->wMaxPacketSize)) return XST_FAILURE;
    if (payload != impl_ctx->int_out_report_buffer_ptr)
        memcpy(impl_ctx->int_out_report_buffer_ptr, payload, payload_len);
    usbh_int_urb_fill(&xbox_class->intout_urb,
                      xbox_class->hport,
                      xbox_class->intout,
                      impl_ctx->int_out_report_buffer_ptr,
                      payload_len,
                      timeout_ms,
                      NULL,
                      NULL);

    ret = usbh_submit_urb(&xbox_class->intout_urb);
    if (ret < 0) {
        state->out_report_error_count++;
        return XST_FAILURE;
    }

    state->out_report_count++;
    return XST_SUCCESS;
}

XStatus PsAppUsbHost_Send8BitDoStartupSequence(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    static const u8 s_ps_app_usbhost_8bitdo_sideband_packet_0[3] = { 0x01U, 0x03U, 0x02U };
    static const u8 s_ps_app_usbhost_8bitdo_sideband_packet_1[3] = { 0x02U, 0x08U, 0x03U };
    XStatus status;

    status = PsAppUsbHost_SubmitInterruptOut(impl_ctx,
                                             xbox_class,
                                             s_ps_app_usbhost_8bitdo_sideband_packet_0,
                                             sizeof(s_ps_app_usbhost_8bitdo_sideband_packet_0),
                                             100U);
    if (status != XST_SUCCESS) {
        return status;
    }
    status = PsAppUsbHost_SubmitInterruptOut(impl_ctx,
                                             xbox_class,
                                             s_ps_app_usbhost_8bitdo_sideband_packet_1,
                                             sizeof(s_ps_app_usbhost_8bitdo_sideband_packet_1),
                                             100U);
    if (status != XST_SUCCESS) {
        return status;
    }
    status = PsAppUsbHost_SubmitInterruptOut(impl_ctx,
                                             xbox_class,
                                             s_ps_app_usbhost_8bitdo_sideband_packet_0,
                                             sizeof(s_ps_app_usbhost_8bitdo_sideband_packet_0),
                                             100U);
    if (status != XST_SUCCESS) {
        return status;
    }

    if ((impl_ctx != NULL) &&
        ((impl_ctx->startup_sideband_log_count < 3U) ||
         ((impl_ctx->startup_sideband_log_count % 64U) == 0U))) {
        PsLog_Event("usb", PS_LOG_INFO, "[USBH] 8BitDo startup sideband sent\r\n");
    }
    if ((impl_ctx != NULL) && (impl_ctx->startup_sideband_log_count < 0xFFFFFFFFU)) {
        impl_ctx->startup_sideband_log_count++;
    }
    return XST_SUCCESS;
}

static XStatus PsAppUsbHost_SendSwitchUsbCommand(PsAppUsbHostImplContext *impl_ctx,
                                                 struct usbh_xbox *xbox_class,
                                                 u8 command)
{
    u8 packet[2];

    packet[0] = 0x80U;
    packet[1] = command;
    return PsAppUsbHost_SubmitInterruptOut(impl_ctx, xbox_class, packet, sizeof(packet), 100U);
}

static XStatus PsAppUsbHost_SendSwitchSubcommand(PsAppUsbHostImplContext *impl_ctx,
                                                 struct usbh_xbox *xbox_class,
                                                 u8 packet_no,
                                                 u8 subcommand,
                                                 const u8 *data,
                                                 u32 data_len)
{
    static const u8 neutral_rumble[8] = {
        0x00U, 0x01U, 0x40U, 0x40U,
        0x00U, 0x01U, 0x40U, 0x40U
    };
    u8 packet[32];
    u32 idx;

    if (data_len > 20U) {
        return XST_INVALID_PARAM;
    }

    memset(packet, 0, sizeof(packet));
    packet[0] = 0x01U;
    packet[1] = packet_no & 0x0FU;
    memcpy(&packet[2], neutral_rumble, sizeof(neutral_rumble));
    packet[10] = subcommand;
    for (idx = 0U; idx < data_len; ++idx) {
        packet[11U + idx] = data[idx];
    }

    return PsAppUsbHost_SubmitInterruptOut(impl_ctx,
                                           xbox_class,
                                           packet,
                                           11U + data_len,
                                           100U);
}

XStatus PsAppUsbHost_SendSwitchHidStartupSequence(PsAppUsbHostImplContext *impl_ctx,
                                                  struct usbh_xbox *xbox_class)
{
    static const u8 full_report_mode[1] = { 0x30U };
    XStatus status;

    if ((impl_ctx == NULL) || (xbox_class == NULL) || (xbox_class->intout == NULL)) {
        return XST_INVALID_PARAM;
    }

    /*
     * Switch Pro compatible USB devices do not always stream input immediately.
     * The lightweight sequence follows the public hid-nintendo flow:
     * USB handshake, keep USB link alive, then request standard full reports.
     */
    status = PsAppUsbHost_SendSwitchUsbCommand(impl_ctx, xbox_class, 0x02U);
    if (status != XST_SUCCESS) {
        return status;
    }
    usb_osal_msleep(10U);

    status = PsAppUsbHost_SendSwitchUsbCommand(impl_ctx, xbox_class, 0x03U);
    if (status != XST_SUCCESS) {
        return status;
    }
    usb_osal_msleep(10U);

    status = PsAppUsbHost_SendSwitchUsbCommand(impl_ctx, xbox_class, 0x02U);
    if (status != XST_SUCCESS) {
        return status;
    }
    usb_osal_msleep(10U);

    status = PsAppUsbHost_SendSwitchUsbCommand(impl_ctx, xbox_class, 0x04U);
    if (status != XST_SUCCESS) {
        return status;
    }
    usb_osal_msleep(10U);

    status = PsAppUsbHost_SendSwitchSubcommand(impl_ctx,
                                               xbox_class,
                                               0U,
                                               0x03U,
                                               full_report_mode,
                                               sizeof(full_report_mode));
    if (status == XST_SUCCESS) {
        PsLog_Event("usb", PS_LOG_INFO, "[USBH] switch-hid startup sequence sent\r\n");
    }
    return status;
}

static void PsAppUsbHost_IncrementCounter(volatile u32 *counter)
{
    if ((counter != NULL) && (*counter < 0xFFFFFFFFU)) {
        (*counter)++;
    }
}

static void PsAppUsbHost_RecordIntInError(PsAppUsbHostImplContext *impl_ctx,
                                         struct usbh_xbox *xbox_class,
                                         int error_code)
{
    PsAppUsbHostState *state;
    size_t flags;
    u8 streak;

    if ((impl_ctx == NULL) || (xbox_class == NULL) ||
        (error_code == -USB_ERR_SHUTDOWN) ||
        (error_code == -USB_ERR_NOTCONN) ||
        (error_code == -USB_ERR_NODEV) ||
        (error_code == -USB_ERR_BUSY)) {
        return;
    }

    state = PsAppUsbHost_GetState(impl_ctx);
    flags = usb_osal_enter_critical_section();
    if ((impl_ctx->active_xbox_ptr != xbox_class) ||
        (impl_ctx->intin_recovery_in_progress != 0U) ||
        (impl_ctx->intin_waiting_enumeration != 0U) ||
        (impl_ctx->intin_quarantined != 0U)) {
        usb_osal_leave_critical_section(flags);
        return;
    }

    if (state != NULL) {
        PsAppUsbHost_IncrementCounter(&state->in_report_error_count);
    }
    impl_ctx->intin_last_error = (s32)error_code;
    if (impl_ctx->intin_error_streak < 0xFFU) {
        impl_ctx->intin_error_streak++;
    }
    if (impl_ctx->intin_retry_pending == 0U) {
        impl_ctx->intin_retry_pending = 1U;
        impl_ctx->intin_retry_ticks = PS_APP_USBHOST_INTIN_RETRY_BACKOFF_TICKS;
    }
    streak = impl_ctx->intin_error_streak;
    if ((streak == 1U) ||
        (streak == PS_APP_USBHOST_INTIN_ERROR_RESET_THRESHOLD)) {
        impl_ctx->intin_error_log_pending = 1U;
    }
    usb_osal_leave_critical_section(flags);
}

static void PsAppUsbHost_IntInComplete(void *arg, int nbytes)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;
    struct usbh_xbox *xbox_class;
    u8 first_report_after_attach;
    u32 device_generation;
    size_t flags;

    impl_ctx = PsAppUsbHost_ImplGetContext();
    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (impl_ctx == NULL)) {
        return;
    }

    flags = usb_osal_enter_critical_section();
    /* A class object may be recycled at the same address on replug. */
    xbox_class = impl_ctx->active_xbox_ptr;
    if (!xbox_class || impl_ctx->active_device_generation != (u32)(UINTPTR)arg ||
        (impl_ctx->intin_recovery_in_progress != 0U) ||
        (impl_ctx->intin_waiting_enumeration != 0U) ||
        (impl_ctx->intin_quarantined != 0U) ||
        (xbox_class->hport == NULL) ||
        (xbox_class->hport->connected == false)) {
        usb_osal_leave_critical_section(flags);
        return;
    }

    if (nbytes < 0) {
        usb_osal_leave_critical_section(flags);
        PsAppUsbHost_RecordIntInError(impl_ctx, xbox_class, nbytes);
        return;
    }

    impl_ctx->intin_error_streak = 0U;
    impl_ctx->intin_retry_pending = 0U;
    impl_ctx->intin_retry_ticks = 0U;
    if (impl_ctx->intin_success_streak < 0xFFFFU) {
        impl_ctx->intin_success_streak++;
    }
    first_report_after_attach = impl_ctx->waiting_first_input_after_attach;
    if (nbytes > 0) {
        PsAppUsbHost_IncrementCounter(&state->in_report_count);
        impl_ctx->no_report_ticks = 0U;
        impl_ctx->waiting_first_input_after_attach = 0U;
        if (impl_ctx->protocol_id == PAD_GIP && nbytes >= 4) {
            const u8 *r = impl_ctx->int_in_report_buffer_ptr;
            if (r[0] == 0x07 && r[1] == 0x30 && r[3] == 2 && nbytes >= 6) {
                impl_ctx->gip_ack_seq = r[2];
                impl_ctx->gip_ack_pending = 1;
            }
            if (r[0] == 0x02 && impl_ctx->gip_power_retry == 0)
                impl_ctx->gip_power_retry = 1;
        }
    }
    device_generation = impl_ctx->active_device_generation;
    usb_osal_leave_critical_section(flags);

    if (nbytes > 0) {
        if ((u32)nbytes > impl_ctx->int_in_report_buffer_size) {
            PsAppUsbHost_RecordIntInError(impl_ctx, xbox_class, -USB_ERR_RANGE);
            return;
        }

        if (first_report_after_attach != 0U) {
            PsAppUsbHost_LogFirstInputReport(impl_ctx,
                                             impl_ctx->int_in_report_buffer_ptr,
                                             (u32)nbytes);
        }
        if ((impl_ctx->public_context_ptr != NULL) &&
            (impl_ctx->public_context_ptr->input != NULL) &&
            (PsAppInput_OnTransportReport(impl_ctx->public_context_ptr->input,
                                          device_generation,
                                          impl_ctx->int_in_report_buffer_ptr,
                                          (u32)nbytes) != XST_SUCCESS)) {
            flags = usb_osal_enter_critical_section();
            PsAppUsbHost_IncrementCounter(&state->in_report_error_count);
            usb_osal_leave_critical_section(flags);
        }
    }

    /* There is exactly one outstanding IN transfer. Stop posting new IN
     * tokens before the software FIFO fills. Keep lifecycle slots free. */
    if (impl_ctx->public_context_ptr && impl_ctx->public_context_ptr->input &&
        impl_ctx->public_context_ptr->input->event_queue) {
        unsigned queued=uxQueueMessagesWaitingFromISR(impl_ctx->public_context_ptr->input->event_queue);
        if (queued>impl_ctx->high_water) impl_ctx->high_water=queued;
        if (queued>=PS_APP_INPUT_EVENT_QUEUE_DEPTH-8U) {
            impl_ctx->poll_deferred=1U;
            ++impl_ctx->deferrals;
            return;
        }
    }
    PsAppUsbHost_IntInResubmit(impl_ctx, xbox_class);
}

static void PsAppUsbHost_IntInResubmit(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    PsAppUsbHostState *state;
    size_t flags;
    int ret;

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (impl_ctx == NULL) || (xbox_class == NULL) ||
        (xbox_class->hport == NULL) || (xbox_class->intin == NULL) ||
        (impl_ctx->int_in_report_buffer_ptr == NULL)) {
        return;
    }

    flags = usb_osal_enter_critical_section();
    if ((impl_ctx->active_xbox_ptr != xbox_class) ||
        (impl_ctx->intin_recovery_in_progress != 0U) ||
        (impl_ctx->intin_waiting_enumeration != 0U) ||
        (impl_ctx->intin_quarantined != 0U) ||
        (xbox_class->hport == NULL) || (xbox_class->intin == NULL) ||
        (xbox_class->intin_urb.errorcode == -USB_ERR_BUSY) ||
        (xbox_class->hport->connected == false)) {
        usb_osal_leave_critical_section(flags);
        return;
    }
    /* Submit exactly one endpoint packet. An 8-byte controller sending
     * full packets could otherwise be coalesced into one 64-byte report.
     * Keep disconnect out of fill/submit; timeout zero never blocks. */
    usbh_int_urb_fill(&xbox_class->intin_urb,
                      xbox_class->hport,
                      xbox_class->intin,
                      impl_ctx->int_in_report_buffer_ptr,
                      USB_GET_MAXPACKETSIZE(xbox_class->intin->wMaxPacketSize),
                      0U,
                      PsAppUsbHost_IntInComplete,
                      (void *)(UINTPTR)impl_ctx->active_device_generation);

    ret = usbh_submit_urb(&xbox_class->intin_urb);
    usb_osal_leave_critical_section(flags);
    if (ret < 0) {
        PsAppUsbHost_RecordIntInError(impl_ctx, xbox_class, ret);
    }
}

/* GIP acknowledgements are scheduled from the interrupt but submitted
 * by the service task. No OUT transfer waits in the game input path. */
static void PsAppUsbHost_ServiceGip(PsAppUsbHostImplContext *ctx)
{
    size_t flags = usb_osal_enter_critical_section();
    struct usbh_xbox *pad = ctx->active_xbox_ptr;
    if (ctx->protocol_id == PAD_GIP && pad && pad->hport && pad->hport->connected &&
        pad->intout && !ctx->intin_quarantined && !ctx->intin_recovery_in_progress &&
        pad->intout_urb.errorcode != -USB_ERR_BUSY) {
        if (ctx->gip_ack_pending) {
            const u8 ack[13] = { 1, 0x20, ctx->gip_ack_seq, 9, 0, 7, 0x20, 2 };
            ctx->gip_ack_pending = 0;
            (void)PsAppUsbHost_SubmitInterruptOut(ctx, pad, ack, sizeof(ack), 0);
        } else if (ctx->gip_power_retry == 1) {
            const u8 power[] = { 5, 0x20, 2, 1, 0 };
            ctx->gip_power_retry = 2;
            (void)PsAppUsbHost_SubmitInterruptOut(ctx, pad, power, sizeof(power), 0);
        }
    }
    usb_osal_leave_critical_section(flags);
}

void PsAppUsbHost_ServiceIntInRecovery(PsAppUsbHostImplContext *impl_ctx)
{
    PsAppUsbHostState *state;
    struct usbh_xbox *retry_xbox;
    size_t flags;
    u8 retry;
    u8 reset_port;
    u8 detach_input;
    u8 wait_expired;
    u8 print_error;
    u8 print_first_report;
    u8 log_streak;
    u8 log_report_len;
    s32 log_error;
    u8 log_report[16];
    u32 log_report_dump_len;
    u32 log_idx;
    u32 portsc;
    u32 detach_generation;
    XStatus reset_status;

    if (impl_ctx == NULL) {
        return;
    }

    state = PsAppUsbHost_GetState(impl_ctx);
    if (state == NULL) {
        return;
    }

    if (impl_ctx->protocol_id == PAD_GIP)
        PsAppUsbHost_ServiceGip(impl_ctx);
    retry_xbox = NULL;
    retry = 0U;
    reset_port = 0U;
    detach_input = 0U;
    wait_expired = 0U;
    detach_generation = 0U;
    print_error = 0U;
    print_first_report = 0U;
    log_streak = 0U;
    log_error = 0;
    log_report_len = 0U;
    log_report_dump_len = 0U;

    flags = usb_osal_enter_critical_section();
    if (impl_ctx->intin_error_log_pending != 0U) {
        impl_ctx->intin_error_log_pending = 0U;
        print_error = 1U;
        log_error = impl_ctx->intin_last_error;
        log_streak = impl_ctx->intin_error_streak;
    }
    if (impl_ctx->first_report_log_pending != 0U) {
        impl_ctx->first_report_log_pending = 0U;
        print_first_report = 1U;
        log_report_len = impl_ctx->sticky_first_report_len;
        log_report_dump_len = impl_ctx->sticky_first_report_dump_len;
        for (log_idx = 0U; log_idx < sizeof(log_report); ++log_idx) {
            log_report[log_idx] = impl_ctx->sticky_first_report[log_idx];
        }
    }
    if (impl_ctx->intin_waiting_enumeration != 0U) {
        if (impl_ctx->intin_reenum_wait_ticks > 0U) {
            impl_ctx->intin_reenum_wait_ticks--;
        }
        if (impl_ctx->intin_reenum_wait_ticks == 0U) {
            impl_ctx->intin_waiting_enumeration = 0U;
            impl_ctx->intin_recovery_in_progress = 0U;
            impl_ctx->intin_quarantined = 1U;
            impl_ctx->intin_retry_pending = 0U;
            impl_ctx->intin_retry_ticks = 0U;
            wait_expired = 1U;
            detach_generation = impl_ctx->intin_recovery_generation;
            detach_input = 1U;
        }
    } else if ((impl_ctx->intin_retry_pending != 0U) &&
               (impl_ctx->intin_recovery_in_progress == 0U) &&
               (impl_ctx->intin_quarantined == 0U)) {
        if (impl_ctx->intin_retry_ticks > 0U) {
            impl_ctx->intin_retry_ticks--;
        }
        if (impl_ctx->intin_retry_ticks == 0U) {
            impl_ctx->intin_retry_pending = 0U;
            if ((impl_ctx->active_xbox_ptr == NULL) ||
                (impl_ctx->phy_connected == 0U) ||
                (state->xbox_interface_active == 0U)) {
                impl_ctx->intin_error_streak = 0U;
            } else if (impl_ctx->intin_error_streak >=
                       PS_APP_USBHOST_INTIN_ERROR_RESET_THRESHOLD) {
                if (impl_ctx->intin_recovery_attempts == 0U) {
                    impl_ctx->intin_recovery_attempts++;
                    impl_ctx->intin_recovery_in_progress = 1U;
                    impl_ctx->intin_waiting_enumeration = 1U;
                    impl_ctx->intin_reenum_wait_ticks =
                        PS_APP_USBHOST_INTIN_REENUM_WAIT_TICKS;
                    impl_ctx->intin_recovery_generation =
                        impl_ctx->active_device_generation;
                    detach_generation = impl_ctx->active_device_generation;
                    impl_ctx->intin_error_streak = 0U;
                    reset_port = 1U;
                } else {
                    impl_ctx->intin_quarantined = 1U;
                    impl_ctx->intin_error_streak = 0U;
                    detach_generation = impl_ctx->active_device_generation;
                    detach_input = 1U;
                }
            } else {
                retry_xbox = impl_ctx->active_xbox_ptr;
                retry = 1U;
            }
        }
    }
    usb_osal_leave_critical_section(flags);

    if (impl_ctx->poll_deferred && impl_ctx->public_context_ptr &&
        impl_ctx->public_context_ptr->input &&
        uxQueueMessagesWaiting(impl_ctx->public_context_ptr->input->event_queue)
             <= PS_APP_INPUT_EVENT_QUEUE_DEPTH/4U) {
        flags=usb_osal_enter_critical_section();
        if (impl_ctx->poll_deferred) {
            impl_ctx->poll_deferred=0;
            retry_xbox=impl_ctx->active_xbox_ptr;
            retry=(retry_xbox!=NULL);
        }
        usb_osal_leave_critical_section(flags);
    }
    if (print_error != 0U) {
        PsLog_Event("usb", PS_LOG_WARN, "[USBH] intin error=%d streak=%u; deferred recovery\r\n",
                   (int)log_error,
                   (unsigned int)log_streak);
    }
    if (print_first_report != 0U) {
        PsLog_Event("usb", PS_LOG_INFO, "[USBH] first input report len=%u raw=",
                   (unsigned int)log_report_len);
        for (log_idx = 0U; log_idx < log_report_dump_len; ++log_idx) {
            PsLog_Event("usb", PS_LOG_INFO, "%s%02x",
                       (log_idx == 0U) ? "" : " ",
                       (unsigned int)log_report[log_idx]);
        }
        if (log_report_len > log_report_dump_len) {
            PsLog_Event("usb", PS_LOG_INFO, " ...");
        }
        PsLog_Event("usb", PS_LOG_INFO, "\r\n");
    }

    if (wait_expired != 0U) {
        PsLog_Event("usb", PS_LOG_ERROR, "[USBH] intin re-enumeration timed out; input quarantined\r\n");
    }

    if (reset_port != 0U) {
        portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
        if (((portsc & XUSBPS_PORTSCR_CCS_MASK) == 0U) ||
            ((portsc & XUSBPS_PORTSCR_PR_MASK) != 0U)) {
            reset_status = XST_FAILURE;
        } else {
            PsLog_Event("usb", PS_LOG_WARN, "[USBH] intin error threshold reached; one bounded port reset (portsc=0x%08x)\r\n",
                       (unsigned int)portsc);
            reset_status = PsAppUsbHost_PortResetImplForGeneration(
                impl_ctx->public_context_ptr,
                detach_generation);
        }

        if (reset_status != XST_SUCCESS) {
            flags = usb_osal_enter_critical_section();
            if ((impl_ctx->intin_waiting_enumeration != 0U) &&
                (impl_ctx->active_device_generation == detach_generation) &&
                (impl_ctx->intin_recovery_generation == detach_generation)) {
                impl_ctx->intin_recovery_in_progress = 0U;
                impl_ctx->intin_waiting_enumeration = 0U;
                impl_ctx->intin_reenum_wait_ticks = 0U;
                impl_ctx->intin_quarantined = 1U;
                detach_generation = impl_ctx->intin_recovery_generation;
                detach_input = 1U;
            }
            usb_osal_leave_critical_section(flags);
            if (detach_input != 0U) {
                PsLog_Event("usb", PS_LOG_ERROR, "[USBH] intin recovery failed; input quarantined\r\n");
            }
        }
        retry = 0U;
    }

    if (detach_input != 0U) {
        PsAppUsbHost_ForceLogicalDetachIfGeneration(
            impl_ctx,
            detach_generation,
            (wait_expired != 0U) ?
            "intin-reenum-timeout" : "intin-recovery-failed");
    } else if ((retry != 0U) && (retry_xbox != NULL)) {
        PsAppUsbHost_IntInResubmit(impl_ctx, retry_xbox);
    }
}

/* CherryUSB frees raw_config_desc after CLASS_CONNECT. Select only the
 * requested interface at alternate setting zero while it is still valid. */
static u16 PsAppUsbHost_ReportLength(const u8 *p, size_t length, u8 intf)
{
    int selected = 0;
    while (p && length >= 2 && p[0] >= 2 && p[0] <= length) {
        if (p[1] == USB_DESCRIPTOR_TYPE_INTERFACE) {
            selected = p[0] >= 9 && p[2] == intf && p[3] == 0 &&
                       p[5] == USB_DEVICE_CLASS_HID;
        } else if (selected && p[1] == 0x21 && p[0] >= 9) {
            if (6U + 3U * p[5] > p[0]) return 0;
            for (unsigned i = 0; i < p[5]; ++i) {
                const u8 *desc = p + 6 + 3 * i;
                if (desc[0] == 0x22)
                    return (u16)(desc[1] | ((u16)desc[2] << 8));
            }
        }
        length -= p[0];
        p += p[0];
    }
    return 0;
}

static USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX u8 s_report_descriptor[2048];

static int PsAppUsbHost_ProbePad(PsAppInputUsbDeviceInfo *info, struct usbh_hubport *port)
{
    if (info->interface_class == USB_DEVICE_CLASS_HID) {
        if (info->interface_subclass == 1) return 0; /* Boot keyboard/mouse. */
        if (!info->interface_number &&
            ((info->vendor_id == 0x057e && info->product_id == 0x2009) ||
             (info->vendor_id == 0x2dc8 && info->product_id == 0x6013)))
            return 1;
        u16 len = PsAppUsbHost_ReportLength(port->raw_config_desc,
            port->config.config_desc.wTotalLength, info->interface_number);
        if (!len || len > sizeof(s_report_descriptor)) return 0;
        struct usb_setup_packet *setup = port->setup;
        setup->bmRequestType = USB_REQUEST_DIR_IN | USB_REQUEST_STANDARD | USB_REQUEST_RECIPIENT_INTERFACE;
        setup->bRequest = USB_REQUEST_GET_DESCRIPTOR;
        setup->wValue = 0x2200;
        setup->wIndex = info->interface_number;
        setup->wLength = len;
        if (usbh_control_transfer(port, setup, s_report_descriptor) != len)
            return 0;
        return PadService_Probe(info, s_report_descriptor, len) == 1 &&
               (info->protocol_id == PAD_HID || info->protocol_id == PAD_DS4 ||
                info->protocol_id == PAD_DUALSENSE);
    }
    if (info->interface_class == 0xff && info->interface_subclass == 0x47 &&
        info->interface_protocol == 0xd0) {
        if (info->interface_number || !info->ep_out_addr || info->vendor_id != 0x045e)
            return 0;
        switch (info->product_id) {
        case 0x02d1: case 0x02dd: case 0x02e3: case 0x02ea: case 0x0b00: case 0x0b12:
            return PadService_Probe(info, NULL, 0) == 1 && info->protocol_id == PAD_GIP;
        default:
            return 0;
        }
    }
    return PsAppInputDriver_Select(info) != NULL;
}

static int PsAppUsbHost_OpenPad(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    PsAppInputUsbDeviceInfo info;
    PsAppUsbHostState *state;
    u32 host_init_policy;
    const PsAppInputDeviceProfile *device_profile;
    u8 driver_id;
    XStatus attach_status;
    size_t flags;

    state = PsAppUsbHost_GetState(impl_ctx);
    if (!state || !impl_ctx || !xbox_class || !xbox_class->hport ||
        !xbox_class->intin || impl_ctx->active_xbox_ptr || !impl_ctx->public_context_ptr ||
        !impl_ctx->public_context_ptr->input) return -USB_ERR_INVAL;
    PsAppInputContext *input = impl_ctx->public_context_ptr->input;
    struct usbh_hubport *port = xbox_class->hport;
    const struct usb_interface_descriptor *id =
        &port->config.intf[xbox_class->intf].altsetting[0].intf_desc;
    memset(&info, 0, sizeof(info));
    info.vendor_id = port->device_desc.idVendor;
    info.product_id = port->device_desc.idProduct;
    info.device_version = port->device_desc.bcdDevice;
    info.interface_number = id->bInterfaceNumber;
    info.interface_class = id->bInterfaceClass;
    info.interface_subclass = id->bInterfaceSubClass;
    info.interface_protocol = id->bInterfaceProtocol;
    info.ep_in_addr = xbox_class->intin->bEndpointAddress;
    info.ep_in_interval_ms = xbox_class->intin->bInterval;
    info.ep_in_mps = USB_GET_MAXPACKETSIZE(xbox_class->intin->wMaxPacketSize);
    if (!info.ep_in_mps || info.ep_in_mps > impl_ctx->int_in_report_buffer_size)
        return -USB_ERR_RANGE;
    if (xbox_class->intout) {
        info.ep_out_addr = xbox_class->intout->bEndpointAddress;
        info.ep_out_interval_ms = xbox_class->intout->bInterval;
    }
    if (!PsAppUsbHost_ProbePad(&info, port) || !port->connected) return -USB_ERR_INVAL;
    flags = usb_osal_enter_critical_section();
    u32 gen = impl_ctx->active_device_generation;
    if (!gen || PsAppInputDriver_IsNewerGeneration(input->producer_generation, gen))
        gen = input->producer_generation;
    if (!gen || PsAppInputDriver_IsNewerGeneration(input->active_device_generation, gen))
        gen = input->active_device_generation;
    info.device_generation = gen == 0xffffffffU ? 1U : gen + 1U;
    usb_osal_leave_critical_section(flags);
    attach_status = PsAppInput_QueueUsbAttach(input, &info, &driver_id, &host_init_policy);
    if (attach_status != XST_SUCCESS) {
        PsLog_Event("usb", PS_LOG_WARN, "[USBH] attach rejected status=%d interface=%u\r\n",
                    (int)attach_status, (unsigned)info.interface_number);
        return -USB_ERR_INVAL;
    }
    if (info.protocol_id != PAD_LEGACY)
        host_init_policy = PS_APP_INPUT_HOST_INIT_NONE;
    flags = usb_osal_enter_critical_section();
    impl_ctx->protocol_id = info.protocol_id;
    impl_ctx->poll_deferred=0;
    impl_ctx->gip_ack_pending = 0;
    impl_ctx->gip_power_retry = 0;
    impl_ctx->unsupported_input_interface = 0;
    impl_ctx->active_input_driver_id = driver_id;
    impl_ctx->active_input_host_init_policy = host_init_policy;
    impl_ctx->active_xbox_ptr = xbox_class;
    impl_ctx->no_report_ticks = 0U;
    impl_ctx->waiting_first_input_after_attach = 1U;
    impl_ctx->detach_defer_active = 0U;
    impl_ctx->detach_defer_ticks = 0U;
    impl_ctx->sideband_attempted_this_attach = 0U;
    impl_ctx->intin_retry_pending = 0U;
    impl_ctx->intin_retry_ticks = 0U;
    impl_ctx->intin_error_streak = 0U;
    impl_ctx->intin_recovery_in_progress = 0U;
    impl_ctx->intin_waiting_enumeration = 0U;
    impl_ctx->intin_reenum_wait_ticks = 0U;
    impl_ctx->intin_quarantined = 0U;
    impl_ctx->intin_success_streak = 0U;
    impl_ctx->intin_last_error = 0;
    impl_ctx->intin_error_log_pending = 0U;
    impl_ctx->first_report_log_pending = 0U;
    impl_ctx->active_device_generation = info.device_generation;
    impl_ctx->intin_recovery_generation = impl_ctx->active_device_generation;
    usb_osal_leave_critical_section(flags);
    PsLog_Event("usb", PS_LOG_DEBUG, "[USBH] pad run minor=%u ptr=0x%08x hport_conn=%u\r\n",
               (unsigned int)xbox_class->minor,
               (unsigned int)(UINTPTR)xbox_class,
               (unsigned int)((xbox_class->hport != NULL) ? (xbox_class->hport->connected ? 1U : 0U) : 0U));

    PsAppUsbHost_UpdateStateFromXbox(impl_ctx, xbox_class);

    device_profile = PsAppInputProfile_FindForDevice(&info);
    impl_ctx->active_input_first_report_fallback_timeout_ticks = 0U;
    if ((device_profile != NULL) &&
        (driver_id == (u8)device_profile->driver_id) &&
        (device_profile->first_report_fallback_timeout_ms != 0U)) {
        impl_ctx->active_input_first_report_fallback_timeout_ticks =
            (u32)PsAppTime_MsToTicksCeil(
                device_profile->first_report_fallback_timeout_ms);
    }

    if (info.protocol_id == PAD_GIP) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_GIP;
        const u8 power[] = { 5, 0x20, 1, 1, 0 };
        if (PsAppUsbHost_SubmitInterruptOut(impl_ctx, xbox_class, power, sizeof(power), 100) != XST_SUCCESS)
            PsLog_Event("usb", PS_LOG_WARN, "[USBH] GIP activation failed\r\n");
    } else if (info.protocol_id != PAD_LEGACY) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_HID;
    } else if (driver_id == (u8)PS_APP_INPUT_DRIVER_ID_8BITDO ||
               driver_id == (u8)PS_APP_INPUT_DRIVER_ID_8BITDO_HID) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_KNOWN_8BITDO;
    } else if (driver_id == (u8)PS_APP_INPUT_DRIVER_ID_SWITCH_HID) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_SWITCH_HID;
    } else if (driver_id == (u8)PS_APP_INPUT_DRIVER_ID_GENERIC_XINPUT) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_STANDARD_XINPUT;
    } else {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_VENDOR_FALLBACK;
    }

    PsLog_Event("usb", PS_LOG_INFO, "[USBH] pad gen=%u intf=%u protocol=%u mps=%u desc=%08x\r\n",
        (unsigned)info.device_generation, (unsigned)info.interface_number, (unsigned)info.protocol_id,
        (unsigned)info.ep_in_mps, (unsigned)info.descriptor_crc);
    if ((host_init_policy & PS_APP_INPUT_HOST_INIT_SWITCH_REPORT_MODE) != 0U) {
        if (PsAppUsbHost_SendSwitchHidStartupSequence(impl_ctx, xbox_class) != XST_SUCCESS) {
            PsLog_Event("usb", PS_LOG_ERROR, "[USBH] switch-hid startup sequence failed\r\n");
        }
    }

    if ((host_init_policy & PS_APP_INPUT_HOST_INIT_SIDEBAND) != 0U) {
        if ((host_init_policy & PS_APP_INPUT_HOST_INIT_SIDEBAND_ONE_SHOT) != 0U) {
            /*
             * This profile uses a native XInput interface. Some receiver firmware
             * resets on startup sideband, so defer its one-shot fallback until
             * the first input report times out.
             */
            PsLog_Event("usb", PS_LOG_INFO, "[USBH] sideband deferred (one-shot fallback)\r\n");
        } else {
        /*
         * 防抖策略：
         * 8BitDo 在部分固件上“刚 attach 立即 sideband”会触发重枚举/短断连。
         * 因此改为延迟触发：仅当 attach 后长时间收不到首包输入，再在 Service() 中发送。
         */
            PsLog_Event("usb", PS_LOG_INFO, "[USBH] sideband deferred until no-first-input timeout\r\n");
        }
    }

    PsAppUsbHost_IntInResubmit(impl_ctx, xbox_class);
    return 0;
}

void PsAppUsbHost_OnXboxRun(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    (void)PsAppUsbHost_OpenPad(impl_ctx, xbox_class);
}

/* A single wired channel owns the two transfer buffers. Match every HID
 * interface independently, but publish only the first game controller.
 * The CherryUSB Xbox endpoint pair is used solely as an URB container. */
static struct usbh_xbox s_pad_channel;

static int PsAppUsbHost_ConnectPad(struct usbh_hubport *port, uint8_t intf)
{
    PsAppUsbHostImplContext *ctx = PsAppUsbHost_ImplGetContext();
    struct usbh_xbox *pad = &s_pad_channel;
    if (!ctx || ctx->active_xbox_ptr || pad->hport || !port || !port->connected ||
        intf >= port->config.config_desc.bNumInterfaces) return -USB_ERR_INVAL;
    const struct usb_interface_descriptor *id = &port->config.intf[intf].altsetting[0].intf_desc;
    memset(pad, 0, sizeof(*pad));
    pad->hport = port;
    pad->intf = intf;
    for (uint8_t i = 0; i < id->bNumEndpoints; ++i) {
        struct usb_endpoint_descriptor *ep = &port->config.intf[intf].altsetting[0].ep[i].ep_desc;
        if (USB_GET_ENDPOINT_TYPE(ep->bmAttributes) != USB_ENDPOINT_TYPE_INTERRUPT) continue;
        if (ep->bEndpointAddress & 0x80) {
            if (!pad->intin) pad->intin = ep;
        } else if (!pad->intout) pad->intout = ep;
    }
    int ret = PsAppUsbHost_OpenPad(ctx, pad);
    if (ret < 0) {
        memset(pad, 0, sizeof(*pad));
        return ret;
    }
    port->config.intf[intf].priv = pad;
    return 0;
}

static int PsAppUsbHost_DisconnectPad(struct usbh_hubport *port, uint8_t intf)
{
    struct usbh_xbox *pad = port->config.intf[intf].priv;
    if (pad == &s_pad_channel && pad->hport == port && pad->intf == intf) {
        port->config.intf[intf].priv = NULL;
        PsAppUsbHost_OnXboxStop(PsAppUsbHost_ImplGetContext(), pad);
        usbh_kill_urb(&pad->intin_urb);
        if (pad->intout) usbh_kill_urb(&pad->intout_urb);
        memset(pad, 0, sizeof(*pad));
    }
    return 0;
}

static const struct usbh_class_driver s_pad_driver = {
    .driver_name = "gamepad",
    .connect = PsAppUsbHost_ConnectPad,
    .disconnect = PsAppUsbHost_DisconnectPad
};

CLASS_INFO_DEFINE const struct usbh_class_info s_pad_hid = {
    .match_flags = USB_CLASS_MATCH_INTF_CLASS,
    .bInterfaceClass = USB_DEVICE_CLASS_HID,
    .class_driver = &s_pad_driver
};

CLASS_INFO_DEFINE const struct usbh_class_info s_pad_gip = {
    .match_flags = USB_CLASS_MATCH_INTF_CLASS | USB_CLASS_MATCH_INTF_SUBCLASS |
                   USB_CLASS_MATCH_INTF_PROTOCOL | USB_CLASS_MATCH_INTF_NUM,
    .bInterfaceClass = USB_DEVICE_CLASS_VEND_SPECIFIC,
    .bInterfaceSubClass = 0x47,
    .bInterfaceProtocol = 0xd0,
    .bInterfaceNumber = 0,
    .class_driver = &s_pad_driver
};

void PsAppUsbHost_OnXboxStop(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    PsAppUsbHostState *state;
    u8 is_active_stop;

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (impl_ctx == NULL)) {
        return;
    }

    is_active_stop = (xbox_class != NULL && impl_ctx->active_xbox_ptr == xbox_class);
    PsLog_Event("usb", PS_LOG_DEBUG, "[USBH] pad stop minor=%u ptr=0x%08x active_ptr=0x%08x match=%u hport_conn=%u dev_present=%u\r\n",
               (unsigned int)((xbox_class != NULL) ? xbox_class->minor : 0U),
               (unsigned int)(UINTPTR)xbox_class,
               (unsigned int)(UINTPTR)impl_ctx->active_xbox_ptr,
               (unsigned int)is_active_stop,
               (unsigned int)((xbox_class != NULL) && (xbox_class->hport != NULL) ? (xbox_class->hport->connected ? 1U : 0U) : 0U),
               (unsigned int)state->device_present);

    if (is_active_stop == 0U) {
        /*
         * 防坑：
         * 多次重枚举时，旧实例的 stop 事件可能晚到。
         * 旧 stop 不应打断当前 active 实例，否则会出现“刚 attached 就 detached”的假掉线。
         */
        return;
    }

    state->xbox_interface_active = 0U;
    if (state->device_present == 0U) {
        PsAppUsbHost_ResetDeviceIdentity(state);
    }
    impl_ctx->no_report_ticks = 0U;
    impl_ctx->waiting_first_input_after_attach = 0U;
    impl_ctx->enum_observe_ticks = 0U;
    impl_ctx->stale_detach_ticks = 0U;
    impl_ctx->sideband_attempted_this_attach = 0U;

    if (impl_ctx->active_xbox_ptr == xbox_class) {
        impl_ctx->poll_deferred = 0;
        impl_ctx->active_xbox_ptr = NULL;
    }

    if ((state->device_present != 0U) && (impl_ctx->phy_connected != 0U)) {
        /*
         * 关键防抖：
         * stop 事件可能先于“真实断开事实”到达，不能立刻把输入层标成 detached。
         * 进入延迟确认窗口，交由 Service() + DEVICE_DISCONNECTED 共同裁决。
         */
        impl_ctx->detach_defer_active = 1U;
        impl_ctx->detach_defer_ticks = PS_APP_USBHOST_DETACH_DEFER_TICKS;
    } else if ((impl_ctx->public_context_ptr != NULL) && (impl_ctx->public_context_ptr->input != NULL)) {
        PsAppInput_OnUsbDetachedGeneration(impl_ctx->public_context_ptr->input,
                                           impl_ctx->active_device_generation);
        impl_ctx->active_input_driver_id = (u8)PS_APP_INPUT_DRIVER_ID_NONE;
        impl_ctx->active_input_host_init_policy = PS_APP_INPUT_HOST_INIT_NONE;
        impl_ctx->active_input_first_report_fallback_timeout_ticks = 0U;
    }
}
