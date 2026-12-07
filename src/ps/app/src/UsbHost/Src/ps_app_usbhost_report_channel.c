#include "UsbHost/Src/ps_app_usbhost_impl_internal.h"
#include "UsbHost/Src/ps_app_usbhost_internal.h"

#include <string.h>

#include "Input/Inc/ps_app_input.h"
#include "Input/Inc/ps_app_input_driver.h"
#include "Common/Inc/ps_app_time.h"

#include "xil_printf.h"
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
        xil_printf("[USBH] 8BitDo startup sideband sent\r\n");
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
        xil_printf("[USBH] switch-hid startup sequence sent\r\n");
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
    xbox_class = (struct usbh_xbox *)arg;

    if ((xbox_class == NULL) || (state == NULL) || (impl_ctx == NULL)) {
        return;
    }

    flags = usb_osal_enter_critical_section();
    if ((impl_ctx->active_xbox_ptr != xbox_class) ||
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
        (xbox_class->hport->connected == false)) {
        usb_osal_leave_critical_section(flags);
        return;
    }
    usb_osal_leave_critical_section(flags);

    usbh_int_urb_fill(&xbox_class->intin_urb,
                      xbox_class->hport,
                      xbox_class->intin,
                      impl_ctx->int_in_report_buffer_ptr,
                      impl_ctx->int_in_report_buffer_size,
                      0U,
                      PsAppUsbHost_IntInComplete,
                      xbox_class);

    ret = usbh_submit_urb(&xbox_class->intin_urb);
    if (ret < 0) {
        PsAppUsbHost_RecordIntInError(impl_ctx, xbox_class, ret);
    }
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

    if (print_error != 0U) {
        xil_printf("[USBH] intin error=%d streak=%u; deferred recovery\r\n",
                   (int)log_error,
                   (unsigned int)log_streak);
    }
    if (print_first_report != 0U) {
        xil_printf("[USBH] first input report len=%u raw=",
                   (unsigned int)log_report_len);
        for (log_idx = 0U; log_idx < log_report_dump_len; ++log_idx) {
            xil_printf("%s%02x",
                       (log_idx == 0U) ? "" : " ",
                       (unsigned int)log_report[log_idx]);
        }
        if (log_report_len > log_report_dump_len) {
            xil_printf(" ...");
        }
        xil_printf("\r\n");
    }

    if (wait_expired != 0U) {
        xil_printf("[USBH] intin re-enumeration timed out; input quarantined\r\n");
    }

    if (reset_port != 0U) {
        portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
        if (((portsc & XUSBPS_PORTSCR_CCS_MASK) == 0U) ||
            ((portsc & XUSBPS_PORTSCR_PR_MASK) != 0U)) {
            reset_status = XST_FAILURE;
        } else {
            xil_printf("[USBH] intin error threshold reached; one bounded port reset (portsc=0x%08x)\r\n",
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
                xil_printf("[USBH] intin recovery failed; input quarantined\r\n");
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

void PsAppUsbHost_OnXboxRun(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    PsAppInputUsbDeviceInfo info;
    PsAppUsbHostState *state;
    u32 host_init_policy;
    const PsAppInputDeviceProfile *device_profile;
    u8 driver_id;
    XStatus attach_status;
    size_t flags;

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (impl_ctx == NULL) || (xbox_class == NULL) || (xbox_class->hport == NULL)) {
        return;
    }

    memset(&info, 0, sizeof(info));
    flags = usb_osal_enter_critical_section();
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
    impl_ctx->active_device_generation++;
    if (impl_ctx->active_device_generation == 0U) impl_ctx->active_device_generation = 1U;
    impl_ctx->intin_recovery_generation = impl_ctx->active_device_generation;
    usb_osal_leave_critical_section(flags);
    xil_printf("[USBH] xbox run minor=%u ptr=0x%08x hport_conn=%u\r\n",
               (unsigned int)xbox_class->minor,
               (unsigned int)(UINTPTR)xbox_class,
               (unsigned int)((xbox_class->hport != NULL) ? (xbox_class->hport->connected ? 1U : 0U) : 0U));

    PsAppUsbHost_UpdateStateFromXbox(impl_ctx, xbox_class);

    info.vendor_id = xbox_class->hport->device_desc.idVendor;
    info.product_id = xbox_class->hport->device_desc.idProduct;
    info.interface_number = xbox_class->intf;
    info.interface_class = state->interface_class;
    info.interface_subclass = state->interface_subclass;
    info.interface_protocol = state->interface_protocol;
    info.ep_in_addr = state->ep_in_addr;
    info.ep_out_addr = state->ep_out_addr;
    info.ep_in_interval_ms = (xbox_class->intin != NULL) ? xbox_class->intin->bInterval : 0U;
    info.ep_out_interval_ms = (xbox_class->intout != NULL) ? xbox_class->intout->bInterval : 0U;
    info.device_generation = impl_ctx->active_device_generation;
    device_profile = PsAppInputProfile_FindForDevice(&info);
    driver_id = (u8)PS_APP_INPUT_DRIVER_ID_NONE;
    host_init_policy = PS_APP_INPUT_HOST_INIT_NONE;
    if ((impl_ctx->public_context_ptr != NULL) &&
        (impl_ctx->public_context_ptr->input != NULL)) {
        attach_status = PsAppInput_QueueUsbAttach(impl_ctx->public_context_ptr->input,
                                                  &info,
                                                  &driver_id,
                                                  &host_init_policy);
        if (attach_status == PS_APP_INPUT_DRIVER_STATUS_UNSUPPORTED) {
            xil_printf("[USBH] unsupported input profile vid=0x%04x pid=0x%04x intf=%u\r\n",
                       (unsigned int)info.vendor_id,
                       (unsigned int)info.product_id,
                       (unsigned int)info.interface_number);
        } else if (attach_status != XST_SUCCESS) {
            xil_printf("[USBH] input attach event queue busy\r\n");
            driver_id = (u8)PS_APP_INPUT_DRIVER_ID_NONE;
            host_init_policy = PS_APP_INPUT_HOST_INIT_NONE;
        }
    }
    impl_ctx->active_input_driver_id = driver_id;
    impl_ctx->active_input_host_init_policy = host_init_policy;
    impl_ctx->active_input_first_report_fallback_timeout_ticks = 0U;
    if ((device_profile != NULL) &&
        (driver_id == (u8)device_profile->driver_id) &&
        (device_profile->first_report_fallback_timeout_ms != 0U)) {
        impl_ctx->active_input_first_report_fallback_timeout_ticks =
            (u32)PsAppTime_MsToTicksCeil(
                device_profile->first_report_fallback_timeout_ms);
    }

    if (driver_id == (u8)PS_APP_INPUT_DRIVER_ID_8BITDO) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_KNOWN_8BITDO;
    } else if (driver_id == (u8)PS_APP_INPUT_DRIVER_ID_SWITCH_HID) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_SWITCH_HID;
    } else if (driver_id == (u8)PS_APP_INPUT_DRIVER_ID_GENERIC_XINPUT) {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_STANDARD_XINPUT;
    } else {
        impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_VENDOR_FALLBACK;
    }

    if ((host_init_policy & PS_APP_INPUT_HOST_INIT_SWITCH_REPORT_MODE) != 0U) {
        if (PsAppUsbHost_SendSwitchHidStartupSequence(impl_ctx, xbox_class) != XST_SUCCESS) {
            xil_printf("[USBH] switch-hid startup sequence failed\r\n");
        }
    }

    if ((host_init_policy & PS_APP_INPUT_HOST_INIT_SIDEBAND) != 0U) {
        if ((host_init_policy & PS_APP_INPUT_HOST_INIT_SIDEBAND_ONE_SHOT) != 0U) {
            /*
             * This profile uses a native XInput interface. Some receiver firmware
             * resets on startup sideband, so defer its one-shot fallback until
             * the first input report times out.
             */
            xil_printf("[USBH] sideband deferred (one-shot fallback)\r\n");
        } else {
        /*
         * 防抖策略：
         * 8BitDo 在部分固件上“刚 attach 立即 sideband”会触发重枚举/短断连。
         * 因此改为延迟触发：仅当 attach 后长时间收不到首包输入，再在 Service() 中发送。
         */
            xil_printf("[USBH] sideband deferred until no-first-input timeout\r\n");
        }
    }

    PsAppUsbHost_IntInResubmit(impl_ctx, xbox_class);
}

void PsAppUsbHost_OnXboxStop(PsAppUsbHostImplContext *impl_ctx, struct usbh_xbox *xbox_class)
{
    PsAppUsbHostState *state;
    u8 is_active_stop;

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (impl_ctx == NULL)) {
        return;
    }

    is_active_stop = ((impl_ctx->active_xbox_ptr == xbox_class) ||
                      (impl_ctx->active_xbox_ptr == NULL)) ? 1U : 0U;
    xil_printf("[USBH] xbox stop minor=%u ptr=0x%08x active_ptr=0x%08x match=%u hport_conn=%u dev_present=%u\r\n",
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
