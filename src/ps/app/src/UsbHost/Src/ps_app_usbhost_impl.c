#include "UsbHost/Inc/ps_app_usbhost.h"
#include "UsbHost/Src/ps_app_usbhost_impl_internal.h"
#include "UsbHost/Src/ps_app_usbhost_internal.h"

#include <stdint.h>
#include <string.h>

#include "xil_io.h"
#include "ps_log.h"

#include "Input/Inc/ps_app_input.h"
#include "Input/Inc/ps_app_input_driver.h"

#include "usb_osal.h"

#include "Gamepad/pad_service.h"

static PsAppUsbHostImplContext *s_ps_app_usbhost_impl_context_ptr = NULL;
static USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX u8 s_ps_app_usbhost_int_in_report_buffer[PS_APP_USBHOST_INTIN_BUFFER_SIZE];
static USB_NOCACHE_RAM_SECTION USB_MEM_ALIGNX u8 s_ps_app_usbhost_int_out_report_buffer[PS_APP_USBHOST_INTOUT_BUFFER_SIZE];
/* 每次调整恢复状态机后递增该标签，便于现场日志确认是否跑到最新固件。 */
#define PS_APP_USBH_RECOVERY_BUILD_TAG "2026-04-22-r6"
/*
 * 说明：
 * - int_in/out 缓冲放在 non-cache 区，避免 DMA/USB 访问与 CPU cache 不一致。
 * - 下面这些计数字段不是“统计装饰”，而是恢复状态机的关键输入：
 *   no_report_ticks / enum_observe_ticks / stale_detach_ticks / recover_*。
 */
static PsAppUsbHostImplContext s_ps_app_usbhost_impl_context = {
    .public_context_ptr = NULL,
    .active_xbox_ptr = NULL,
    .int_in_report_buffer_ptr = s_ps_app_usbhost_int_in_report_buffer,
    .int_out_report_buffer_ptr = s_ps_app_usbhost_int_out_report_buffer,
    .int_in_report_buffer_size = PS_APP_USBHOST_INTIN_BUFFER_SIZE,
    .int_out_report_buffer_size = PS_APP_USBHOST_INTOUT_BUFFER_SIZE,
    .last_portsc = 0U,
    .force_scan_pending = 0U,
    .recover_cooldown_ticks = 0U,
    .recover_attempts = 0U,
    .ulpi_recovering = 0U,
    .no_report_ticks = 0U,
    .startup_sideband_log_count = 0U,
    .retry_sideband_log_count = 0U,
    .phy_connected = 0U,
    .phy_raw_ccs = 0U,
    .phy_stable_ticks = 0U,
    .enum_observe_ticks = 0U,
    .stale_detach_ticks = 0U,
    .waiting_first_input_after_attach = 0U,
    .detach_defer_active = 0U,
    .detach_defer_ticks = 0U,
    .sideband_attempted_this_attach = 0U
};

static const char *PsAppUsbHost_BindModeName(u8 bind_mode)
{
    switch (bind_mode) {
        case PS_APP_USBHOST_BIND_MODE_KNOWN_8BITDO:
            return "known-8bitdo";
        case PS_APP_USBHOST_BIND_MODE_STANDARD_XINPUT:
            return "standard-xinput";
        case PS_APP_USBHOST_BIND_MODE_VENDOR_FALLBACK:
            return "vendor-fallback";
        case PS_APP_USBHOST_BIND_MODE_SWITCH_HID:
            return "switch-hid";
        case PS_APP_USBHOST_BIND_MODE_HID:
            return "gamepad-hid";
        case PS_APP_USBHOST_BIND_MODE_GIP:
            return "xbox-gip";
        case PS_APP_USBHOST_BIND_MODE_NONE:
        default:
            return "none";
    }
}

static const char *PsAppUsbHost_EventName(u8 event)
{
    switch (event) {
        case USBH_EVENT_DEVICE_CONNECTED:
            return "device-connected";
        case USBH_EVENT_DEVICE_DISCONNECTED:
            return "device-disconnected";
        case USBH_EVENT_DEVICE_CONFIGURED:
            return "device-configured";
        case USBH_EVENT_INTERFACE_UNSUPPORTED:
            return "interface-unsupported";
        case USBH_EVENT_INTERFACE_START:
            return "interface-start";
        case USBH_EVENT_INTERFACE_STOP:
            return "interface-stop";
        default:
            return "unknown";
    }
}

PsAppUsbHostImplContext *PsAppUsbHost_ImplGetContext(void)
{
    return s_ps_app_usbhost_impl_context_ptr;
}

void PsAppUsbHost_ImplSetContext(PsAppUsbHostImplContext *impl_ctx)
{
    s_ps_app_usbhost_impl_context_ptr = impl_ctx;
}

static PsAppUsbHostImplContext *PsAppUsbHost_GetOrInitImplContext(void)
{
    if (s_ps_app_usbhost_impl_context_ptr == NULL) {
        PsAppUsbHost_ImplSetContext(&s_ps_app_usbhost_impl_context);
    }
    return s_ps_app_usbhost_impl_context_ptr;
}

static void PsAppUsbHost_BindPublicContext(PsAppUsbHostImplContext *impl_ctx, PsAppUsbHostContext *ctx)
{
    if ((impl_ctx != NULL) && (ctx != NULL)) {
        impl_ctx->public_context_ptr = ctx;
    }
}

void usb_hc_low_level_init(struct usbh_bus *bus)
{
    PsAppUsbHost_LowLevelInit(PsAppUsbHost_GetOrInitImplContext(), bus);
}

void usb_hc_low_level2_init(struct usbh_bus *bus)
{
    PsAppUsbHost_LowLevelPostInit(PsAppUsbHost_GetOrInitImplContext(), bus);
}

void usb_hc_low_level_deinit(struct usbh_bus *bus)
{
    PsAppUsbHost_LowLevelDeinit(PsAppUsbHost_GetOrInitImplContext(), bus);
}

u8 usbh_get_port_speed(struct usbh_bus *bus, const u8 port)
{
    return PsAppUsbHost_GetPortSpeed(PsAppUsbHost_GetOrInitImplContext(), bus, port);
}

void usbh_xbox_run(struct usbh_xbox *xbox_class)
{
    PsAppUsbHost_OnXboxRun(PsAppUsbHost_GetOrInitImplContext(), xbox_class);
}

void usbh_xbox_stop(struct usbh_xbox *xbox_class)
{
    PsAppUsbHost_OnXboxStop(PsAppUsbHost_GetOrInitImplContext(), xbox_class);
}

XStatus PsAppUsbHost_InitImpl(PsAppUsbHostContext *ctx)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;
    int ret;

    if ((ctx == NULL) || (ctx->state == NULL) || (ctx->input == NULL)) {
        return XST_INVALID_PARAM;
    }

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);
    state = ctx->state;

    if (state->enabled == 0U) {
        PsLog_Event("usb", PS_LOG_INFO, "[USBH] disabled by configuration\r\n");
        return XST_SUCCESS;
    }
    if (state->initialized != 0U) {
        return XST_SUCCESS;
    }

    state->bus_id = PS_APP_USBHOST_BUS_ID;
    state->irq_count = 0U;
    state->event_count = 0U;
    state->attach_count = 0U;
    state->detach_count = 0U;
    state->in_report_count = 0U;
    state->in_report_error_count = 0U;
    state->out_report_count = 0U;
    state->out_report_error_count = 0U;
    state->device_present = 0U;
    state->xbox_interface_active = 0U;
    PsAppUsbHost_ResetDeviceIdentity(state);

    impl_ctx->active_xbox_ptr = NULL;
    impl_ctx->int_in_report_buffer_ptr = s_ps_app_usbhost_int_in_report_buffer;
    impl_ctx->int_out_report_buffer_ptr = s_ps_app_usbhost_int_out_report_buffer;
    impl_ctx->int_in_report_buffer_size = PS_APP_USBHOST_INTIN_BUFFER_SIZE;
    impl_ctx->int_out_report_buffer_size = PS_APP_USBHOST_INTOUT_BUFFER_SIZE;
    impl_ctx->no_report_ticks = 0U;
    impl_ctx->startup_sideband_log_count = 0U;
    impl_ctx->retry_sideband_log_count = 0U;
    impl_ctx->phy_connected = 0U;
    impl_ctx->phy_raw_ccs = 0U;
    impl_ctx->phy_stable_ticks = 0U;
    impl_ctx->enum_observe_ticks = 0U;
    impl_ctx->stale_detach_ticks = 0U;
    impl_ctx->waiting_first_input_after_attach = 0U;
    impl_ctx->detach_defer_active = 0U;
    impl_ctx->detach_defer_ticks = 0U;
    impl_ctx->sideband_attempted_this_attach = 0U;
    impl_ctx->sticky_last_vid = 0U;
    impl_ctx->sticky_last_pid = 0U;
    impl_ctx->sticky_last_intf = 0U;
    impl_ctx->sticky_last_class = 0U;
    impl_ctx->sticky_last_subclass = 0U;
    impl_ctx->sticky_last_protocol = 0U;
    impl_ctx->sticky_last_ep_in = 0U;
    impl_ctx->sticky_last_ep_out = 0U;
    impl_ctx->sticky_last_bind_mode = PS_APP_USBHOST_BIND_MODE_NONE;
    impl_ctx->sticky_last_speed = 0U;
    impl_ctx->sticky_last_event = 0U;
    impl_ctx->sticky_last_event_hub = 0U;
    impl_ctx->sticky_last_event_port = 0U;
    impl_ctx->sticky_last_event_intf = 0U;
    impl_ctx->sticky_last_event_phy_ccs = 0U;
    impl_ctx->sticky_first_report_valid = 0U;
    impl_ctx->sticky_first_report_len = 0U;
    impl_ctx->sticky_first_report_dump_len = 0U;
    memset(impl_ctx->sticky_first_report, 0, sizeof(impl_ctx->sticky_first_report));
    impl_ctx->intin_retry_pending = 0U;
    impl_ctx->intin_error_streak = 0U;
    impl_ctx->intin_recovery_in_progress = 0U;
    impl_ctx->intin_waiting_enumeration = 0U;
    impl_ctx->intin_retry_ticks = 0U;
    impl_ctx->intin_recovery_attempts = 0U;
    impl_ctx->intin_quarantined = 0U;
    impl_ctx->intin_success_streak = 0U;
    impl_ctx->intin_reenum_wait_ticks = 0U;
    impl_ctx->intin_last_error = 0;
    impl_ctx->intin_error_log_pending = 0U;
    impl_ctx->first_report_log_pending = 0U;
    impl_ctx->port_recovery_in_progress = 0U;
    impl_ctx->intin_recovery_generation = 0U;
    impl_ctx->active_device_generation = 0U;
    impl_ctx->unsupported_input_interface = 0U;
    impl_ctx->unsupported_input_intf = 0U;
    impl_ctx->unsupported_input_vid = 0U;
    impl_ctx->unsupported_input_pid = 0U;

    PsAppUsbHost_ForceSlcrUsb0Config();
    PsAppUsbHost_PulsePhyReset();

    ret = usbh_initialize(PS_APP_USBHOST_BUS_ID,
                          (uintptr_t)PS_APP_USBHOST_BASE_ADDR,
                          PsAppUsbHost_OnEvent);
    if (ret < 0) {
        PsLog_Event("usb", PS_LOG_ERROR, "[USBH] usbh_initialize failed: %d\r\n", ret);
        return XST_FAILURE;
    }

    state->initialized = 1U;
    PsAppUsbHost_ApplyPortKick((UINTPTR)PS_APP_USBHOST_BASE_ADDR);
    (void)PsAppUsbHost_SetVbusDriveByBase(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, 1U);
    impl_ctx->last_portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    impl_ctx->phy_raw_ccs = ((impl_ctx->last_portsc & XUSBPS_PORTSCR_CCS_MASK) != 0U) ? 1U : 0U;
    impl_ctx->phy_connected = impl_ctx->phy_raw_ccs;
    impl_ctx->force_scan_pending = 1U;
    /*
     * 关键：即使上电前接收器已插入，也要在初始化后主动触发一次 root-hub 扫描。
     * 否则可能没有新的“连接沿”事件，导致上层迟迟不进入枚举流程。
     */
    impl_ctx->recover_cooldown_ticks = 0U;
    impl_ctx->recover_attempts = 0U;
    PsLog_Event("usb", PS_LOG_INFO, "[USBH] init ok: bus=%u base=0x%08x\r\n",
               (unsigned int)state->bus_id,
               (unsigned int)PS_APP_USBHOST_BASE_ADDR);
    PsLog_Event("usb", PS_LOG_DEBUG, "[USBH] recovery build=%s\r\n", PS_APP_USBH_RECOVERY_BUILD_TAG);
    return XST_SUCCESS;
}

void PsAppUsbHost_ServiceImpl(PsAppUsbHostContext *ctx)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;
    u32 portsc;
    u32 changed_bits;
    u8 raw_ccs;
    u32 debounce_ticks;
    u8 logical_present;
    u8 logical_active;
    u32 enum_observe_threshold;
    u32 stale_detach_threshold;
    u32 scan_retry_ticks;

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (state->enabled == 0U) || (state->initialized == 0U)) {
        return;
    }

    if (impl_ctx->force_scan_pending != 0U) {
        PsAppUsbHost_RequestRootHubScan();
        impl_ctx->force_scan_pending = 0U;
    }

    if (impl_ctx->recover_cooldown_ticks > 0U) {
        impl_ctx->recover_cooldown_ticks--;
    }

    enum_observe_threshold = PS_APP_USBHOST_ENUM_OBSERVE_TICKS;
    if (enum_observe_threshold == 0U) {
        enum_observe_threshold = 1U;
    }
    stale_detach_threshold = PS_APP_USBHOST_STALE_DETACH_TICKS;
    if (stale_detach_threshold == 0U) {
        stale_detach_threshold = 1U;
    }
    scan_retry_ticks = PS_APP_USBHOST_SCAN_RETRY_TICKS;
    if (scan_retry_ticks == 0U) {
        scan_retry_ticks = 1U;
    }

    portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    if ((portsc & XUSBPS_PORTSCR_PHCD_MASK) != 0U) {
        PsAppUsbHost_ApplyPortKick((UINTPTR)PS_APP_USBHOST_BASE_ADDR);
        (void)PsAppUsbHost_SetVbusDriveByBase(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, 1U);
        portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    }
    /* 只关心“连接状态相关”变化位，避免无关位抖动导致过度唤醒。 */
    changed_bits = (portsc ^ impl_ctx->last_portsc) &
                   (XUSBPS_PORTSCR_CSC_MASK | XUSBPS_PORTSCR_CCS_MASK);
    if (changed_bits != 0U) {
        PsAppUsbHost_RequestRootHubScan();
    }

    raw_ccs = ((portsc & XUSBPS_PORTSCR_CCS_MASK) != 0U) ? 1U : 0U;
    if (raw_ccs == impl_ctx->phy_raw_ccs) {
        if (impl_ctx->phy_stable_ticks < 0xFFFFFFFFU) {
            impl_ctx->phy_stable_ticks++;
        }
    } else {
        impl_ctx->phy_raw_ccs = raw_ccs;
        impl_ctx->phy_stable_ticks = 0U;
    }

    /* 连接与断开使用不同去抖窗口，降低误判概率。 */
    debounce_ticks = (raw_ccs != 0U) ?
                     (u32)PS_APP_USBHOST_CONNECT_DEBOUNCE_TICKS :
                     (u32)PS_APP_USBHOST_DISCONNECT_DEBOUNCE_TICKS;
    if (debounce_ticks == 0U) {
        debounce_ticks = 1U;
    }

    if ((impl_ctx->phy_connected != raw_ccs) &&
        (impl_ctx->phy_stable_ticks >= debounce_ticks)) {
        {
            size_t flags = usb_osal_enter_critical_section();
            impl_ctx->phy_connected = raw_ccs;
            impl_ctx->intin_retry_pending = 0U;
            impl_ctx->intin_retry_ticks = 0U;
            impl_ctx->intin_error_streak = 0U;
            impl_ctx->intin_recovery_attempts = 0U;
            impl_ctx->intin_recovery_in_progress = 0U;
            impl_ctx->intin_waiting_enumeration = 0U;
            impl_ctx->intin_reenum_wait_ticks = 0U;
            impl_ctx->intin_quarantined = 0U;
            impl_ctx->intin_success_streak = 0U;
            impl_ctx->intin_last_error = 0;
            impl_ctx->hid_report_descriptor_dumped = 0U;
            if (raw_ccs == 0U) {
                impl_ctx->unsupported_input_interface = 0U;
                impl_ctx->unsupported_input_intf = 0U;
                impl_ctx->unsupported_input_vid = 0U;
                impl_ctx->unsupported_input_pid = 0U;
            }
            usb_osal_leave_critical_section(flags);
        }
        impl_ctx->enum_observe_ticks = 0U;
        impl_ctx->stale_detach_ticks = 0U;
        /*
         * A VBUS bounce initiated by the recovery state machine creates its
         * own disconnect/connect edges. Keep the escalation count through that
         * reconnect while cooldown is active; otherwise every retry restarts
         * at port-reset and VBUS-bounce never advances beyond attempt two.
         */
        if (impl_ctx->recover_cooldown_ticks == 0U) {
            impl_ctx->recover_attempts = 0U;
        }
        PsAppUsbHost_RequestRootHubScan();
        PsLog_Event("usb", PS_LOG_INFO, "[USBH] physical %s stable (debounce=%u)\r\n",
                   (raw_ccs != 0U) ? "connect" : "disconnect",
                   (unsigned int)debounce_ticks);
    }

    logical_present = (state->device_present != 0U) ? 1U : 0U;
    logical_active = ((state->xbox_interface_active != 0U) ||
                      (impl_ctx->active_xbox_ptr != NULL)) ? 1U : 0U;

    if (impl_ctx->phy_connected != 0U) {
        impl_ctx->stale_detach_ticks = 0U;

        /*
         * 防坑说明：
         * 仅有 device_present=1 并不代表输入链路可用。
         * 现场曾出现“接收器物理在位，但 xbox class 未激活（active=0）”导致后续
         * 不再触发恢复的卡死路径。这里统一要求 logical_active 才视作“枚举成功”。
         */
        if (logical_active != 0U) {
            impl_ctx->enum_observe_ticks = 0U;
        } else if ((impl_ctx->intin_waiting_enumeration != 0U) ||
                   (impl_ctx->intin_quarantined != 0U)) {
            /* A bounded input-URB recovery owns this re-enumeration window. */
            impl_ctx->enum_observe_ticks = 0U;
        } else if ((impl_ctx->unsupported_input_interface != 0U) &&
                   (state->device_present != 0U) &&
                   (state->vendor_id == impl_ctx->unsupported_input_vid) &&
                   (state->product_id == impl_ctx->unsupported_input_pid)) {
            /* Port reset cannot add a missing HID driver; wait for a replug. */
            impl_ctx->enum_observe_ticks = 0U;
        } else {
            XStatus rst_status;
            u8 use_vbus_bounce = 0U;

            if (impl_ctx->enum_observe_ticks < 0xFFFFFFFFU) {
                impl_ctx->enum_observe_ticks++;
            }

            /*
             * “观察阶段”内持续唤醒 root hub 线程，覆盖偶发漏事件和枚举线程竞态。
             * 这样可避免必须手动 replug 才恢复的情况。
             */
            if ((impl_ctx->enum_observe_ticks % scan_retry_ticks) == 0U) {
                PsAppUsbHost_RequestRootHubScan();
            }

            if ((impl_ctx->enum_observe_ticks >= enum_observe_threshold) &&
                (impl_ctx->recover_cooldown_ticks == 0U) &&
                (impl_ctx->recover_attempts < PS_APP_USBHOST_ENUM_MAX_RETRY)) {
                u8 live_present;
                u8 live_active;

                /*
                 * 防竞态：
                 * Service() 与 Hub 线程并行，逻辑状态可能在本周期内已从 inactive -> active。
                 * 恢复动作执行前必须二次采样，避免“刚连上又被恢复动作打断”。
                 */
                live_present = (state->device_present != 0U) ? 1U : 0U;
                live_active = ((state->xbox_interface_active != 0U) ||
                               (impl_ctx->active_xbox_ptr != NULL)) ? 1U : 0U;
                if (live_active != 0U) {
                    impl_ctx->enum_observe_ticks = 0U;
                    impl_ctx->recover_attempts = 0U;
                    impl_ctx->recover_cooldown_ticks = 0U;
                } else {
                /*
                 * 防坑说明：
                 * 这里不要在“present=1, active=0”时提前 ForceLogicalDetach。
                 * 原因是 ForceLogicalDetach 只改本地状态，不会同步改变 Hub 子端口状态；
                 * 若此时又没有新的 C_CONNECTION 事件，后续可能长期卡在 present=0/active=0。
                 */
                logical_present = live_present;
                logical_active = live_active;
                if ((logical_active == 0U) && (impl_ctx->recover_attempts >= 1U)) {
                    /*
                     * 统一策略：
                     * - 第一次恢复先做 port-reset（成本低）。
                     * - 从第二次恢复起统一切 vbus-bounce（强制制造断开/连接沿），
                     *   不再区分 present=0/1，避免“在位但不激活”长期卡死。
                     */
                    use_vbus_bounce = 1U;
                }

                if (use_vbus_bounce != 0U) {
                    /*
                     * 当已经进入“物理在位但逻辑空洞”阶段，优先做一次 VBUS 断电重枚举，
                     * 主动制造断开/连接沿，避免仅靠 PortReset 无法触发 Hub 重建流程。
                     */
                    rst_status = PsAppUsbHost_VbusBounceRecover(impl_ctx);
                } else {
                    /* 端口复位是第一层恢复手段：先于更重的 VBUS bounce。 */
                    rst_status = PsAppUsbHost_PortResetImpl(impl_ctx->public_context_ptr);
                }
                PsLog_Event("usb", PS_LOG_DEBUG, "[USBH] recovery decision attempt_prev=%u present=%u active=%u mode=%s\r\n",
                           (unsigned int)impl_ctx->recover_attempts,
                           (unsigned int)logical_present,
                           (unsigned int)logical_active,
                           (use_vbus_bounce != 0U) ? "vbus-bounce" : "port-reset");
                if (rst_status != XST_SUCCESS) {
                    PsAppUsbHost_RequestRootHubScan();
                }
                impl_ctx->recover_attempts++;
                impl_ctx->recover_cooldown_ticks =
                    PsAppUsbHost_GetRecoverCooldownTicks(impl_ctx->recover_attempts);
                impl_ctx->enum_observe_ticks = 0U;
                PsLog_Event("usb", PS_LOG_WARN, "[USBH] enumerate/bind recovery retry=%u present=%u active=%u status=%d cooldown=%u mode=%s\r\n",
                           (unsigned int)impl_ctx->recover_attempts,
                           (unsigned int)logical_present,
                           (unsigned int)logical_active,
                           (int)rst_status,
                           (unsigned int)impl_ctx->recover_cooldown_ticks,
                           (use_vbus_bounce != 0U) ? "vbus-bounce" : "port-reset");
                }
            }
        }
    } else {
        impl_ctx->enum_observe_ticks = 0U;
        if ((logical_present != 0U) || (logical_active != 0U)) {
            if (impl_ctx->stale_detach_ticks < 0xFFFFFFFFU) {
                impl_ctx->stale_detach_ticks++;
            }
            if (impl_ctx->stale_detach_ticks >= stale_detach_threshold) {
                PsAppUsbHost_ForceLogicalDetach(impl_ctx, "physical disconnect watchdog");
                impl_ctx->stale_detach_ticks = 0U;
                PsAppUsbHost_RequestRootHubScan();
            }
        } else {
            impl_ctx->stale_detach_ticks = 0U;
        }
    }

    if ((state->xbox_interface_active != 0U) &&
        (impl_ctx->active_xbox_ptr != NULL) &&
        ((impl_ctx->active_input_host_init_policy &
          PS_APP_INPUT_HOST_INIT_SIDEBAND) != 0U)) {
        if (impl_ctx->waiting_first_input_after_attach != 0U) {
            u32 report_timeout_ticks = PS_APP_USBHOST_NO_INPUT_RECOVERY_TIMEOUT_TICKS;
            u8 one_shot = (u8)((impl_ctx->active_input_host_init_policy &
                                PS_APP_INPUT_HOST_INIT_SIDEBAND_ONE_SHOT) != 0U);

            if ((one_shot != 0U) &&
                ((impl_ctx->active_input_host_init_policy &
                  PS_APP_INPUT_HOST_INIT_SHORT_FIRST_REPORT_FALLBACK) != 0U) &&
                (impl_ctx->sideband_attempted_this_attach == 0U) &&
                (impl_ctx->active_input_first_report_fallback_timeout_ticks != 0U)) {
                report_timeout_ticks =
                    impl_ctx->active_input_first_report_fallback_timeout_ticks;
            }
            impl_ctx->no_report_ticks++;
            if (impl_ctx->no_report_ticks >= report_timeout_ticks) {
                if (impl_ctx->waiting_first_input_after_attach == 0U) {
                    impl_ctx->no_report_ticks = 0U;
                } else if ((one_shot != 0U) &&
                           (impl_ctx->sideband_attempted_this_attach != 0U)) {
                    impl_ctx->waiting_first_input_after_attach = 0U;
                    impl_ctx->no_report_ticks = 0U;
                } else if (PsAppUsbHost_Send8BitDoStartupSequence(impl_ctx,
                                                                  impl_ctx->active_xbox_ptr) == XST_SUCCESS) {
                    impl_ctx->sideband_attempted_this_attach = 1U;
                    if ((impl_ctx->retry_sideband_log_count < 3U) ||
                        ((impl_ctx->retry_sideband_log_count % 32U) == 0U)) {
                        if (one_shot != 0U) {
                            PsLog_Event("usb", PS_LOG_WARN, "[USBH] sideband one-shot fallback after attach timeout\r\n");
                        } else {
                            PsLog_Event("usb", PS_LOG_WARN, "[USBH] sideband retry after attach-timeout(no first input)\r\n");
                        }
                    }
                    if (impl_ctx->retry_sideband_log_count < 0xFFFFFFFFU) {
                        impl_ctx->retry_sideband_log_count++;
                    }
                }
                /* Preserve the existing bounded retry interval even when OUT
                 * submission fails, rather than spinning on every service tick. */
                impl_ctx->no_report_ticks = 0U;
            }
        } else {
            impl_ctx->no_report_ticks = 0U;
        }
    } else {
        impl_ctx->no_report_ticks = 0U;
    }

    /*
     * INTERFACE_STOP 发生时不立即认定“输入链路断开”，而是给一个确认窗口。
     * 这能规避“接收器已连上，但 stop/disconnect 事件瞬态抖动导致 UI 反复掉线”的问题。
     */
    if (impl_ctx->detach_defer_active != 0U) {
        if ((state->xbox_interface_active != 0U) || (impl_ctx->active_xbox_ptr != NULL)) {
            impl_ctx->detach_defer_active = 0U;
            impl_ctx->detach_defer_ticks = 0U;
        } else if ((state->device_present == 0U) || (impl_ctx->phy_connected == 0U)) {
            if ((impl_ctx->public_context_ptr != NULL) && (impl_ctx->public_context_ptr->input != NULL)) {
                PsAppInput_OnUsbDetachedGeneration(impl_ctx->public_context_ptr->input, impl_ctx->active_device_generation);
            }
            impl_ctx->active_input_driver_id = (u8)PS_APP_INPUT_DRIVER_ID_NONE;
            impl_ctx->active_input_host_init_policy = PS_APP_INPUT_HOST_INIT_NONE;
            impl_ctx->detach_defer_active = 0U;
            impl_ctx->detach_defer_ticks = 0U;
        } else {
            if (impl_ctx->detach_defer_ticks > 0U) {
                impl_ctx->detach_defer_ticks--;
            } else {
                if ((impl_ctx->public_context_ptr != NULL) && (impl_ctx->public_context_ptr->input != NULL)) {
                    PsAppInput_OnUsbDetachedGeneration(impl_ctx->public_context_ptr->input, impl_ctx->active_device_generation);
                }
                impl_ctx->active_input_driver_id = (u8)PS_APP_INPUT_DRIVER_ID_NONE;
                impl_ctx->active_input_host_init_policy = PS_APP_INPUT_HOST_INIT_NONE;
                impl_ctx->detach_defer_active = 0U;
                impl_ctx->detach_defer_ticks = 0U;
            }
        }
    }

    PsAppUsbHost_ServiceIntInRecovery(impl_ctx);
    impl_ctx->last_portsc = portsc;
}

void PsAppUsbHost_PrintStatusImpl(const PsAppUsbHostContext *ctx)
{
    const PsAppUsbHostImplContext *impl_ctx;
    const PsAppUsbHostContext *effective_ctx;
    const PsAppUsbHostState *state;
    u32 cmd;
    u32 mode;
    u32 isr;
    u32 ier;
    u32 portsc;
    u32 hcsparams;
    u32 otgcsr;
    u32 ulpiview;
    u32 line_status;
    u32 port_speed;

    impl_ctx = PsAppUsbHost_ImplGetContext();
    effective_ctx = ctx;
    if ((effective_ctx == NULL) && (impl_ctx != NULL)) {
        effective_ctx = impl_ctx->public_context_ptr;
    }

    if ((effective_ctx == NULL) || (effective_ctx->state == NULL)) {
        PsLog_Printf("[USBH] status unavailable\r\n");
        return;
    }

    state = effective_ctx->state;
    PsLog_Printf("[USBH] en=%u init=%u irq=%u dev=%u xbox=%u bus=%u speed=%u\r\n",
               (unsigned int)state->enabled,
               (unsigned int)state->initialized,
               (unsigned int)state->irq_connected,
               (unsigned int)state->device_present,
               (unsigned int)state->xbox_interface_active,
               (unsigned int)state->bus_id,
               (unsigned int)state->port_speed);
    PsLog_Printf("[USBH] vid=0x%04x pid=0x%04x intf=%u cls=%02x/%02x/%02x ep_in=0x%02x ep_out=0x%02x\r\n",
               (unsigned int)state->vendor_id,
               (unsigned int)state->product_id,
               (unsigned int)state->interface_number,
               (unsigned int)state->interface_class,
               (unsigned int)state->interface_subclass,
               (unsigned int)state->interface_protocol,
               (unsigned int)state->ep_in_addr,
               (unsigned int)state->ep_out_addr);
    PsLog_Printf("[USBH] irq_cnt=%u events=%u attach=%u detach=%u in_ok=%u in_err=%u out_ok=%u out_err=%u\r\n",
               (unsigned int)state->irq_count,
               (unsigned int)state->event_count,
               (unsigned int)state->attach_count,
               (unsigned int)state->detach_count,
               (unsigned int)state->in_report_count,
               (unsigned int)state->in_report_error_count,
               (unsigned int)state->out_report_count,
               (unsigned int)state->out_report_error_count);
    if (impl_ctx) PsLog_Printf("[USBH] input_queue high=%u depth=%u deferred=%u pauses=%u\r\n",
        (unsigned)impl_ctx->high_water,PS_APP_INPUT_EVENT_QUEUE_DEPTH,
        (unsigned)impl_ctx->poll_deferred,(unsigned)impl_ctx->deferrals);
    PsLog_Printf("[USBH] intin pending=%u streak=%u last_error=%d recovery=%u quarantined=%u\r\n",
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->intin_retry_pending : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->intin_error_streak : 0U),
               (int)((impl_ctx != NULL) ? impl_ctx->intin_last_error : 0),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->intin_recovery_attempts : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->intin_quarantined : 0U));
    PsLog_Printf("[USBH] phy debounced=%u raw=%u stable=%u enum_wait=%u detach_wait=%u retry=%u cooldown=%u\r\n",
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->phy_connected : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->phy_raw_ccs : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->phy_stable_ticks : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->enum_observe_ticks : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->stale_detach_ticks : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->recover_attempts : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->recover_cooldown_ticks : 0U));
    PsLog_Printf("[USBH] sticky dev vid=0x%04x pid=0x%04x intf=%u cls=%02x/%02x/%02x ep_in=0x%02x ep_out=0x%02x speed=%u bind=%s\r\n",
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_vid : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_pid : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_intf : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_class : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_subclass : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_protocol : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_ep_in : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_ep_out : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_speed : 0U),
               PsAppUsbHost_BindModeName((impl_ctx != NULL) ? impl_ctx->sticky_last_bind_mode : 0U));
    PsLog_Printf("[USBH] sticky event=%s hub=%u port=%u intf=%u phy_ccs=%u\r\n",
               PsAppUsbHost_EventName((impl_ctx != NULL) ? impl_ctx->sticky_last_event : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_event_hub : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_event_port : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_event_intf : 0U),
               (unsigned int)((impl_ctx != NULL) ? impl_ctx->sticky_last_event_phy_ccs : 0U));
    if ((impl_ctx != NULL) && (impl_ctx->sticky_first_report_valid != 0U)) {
        u32 i;
        PsLog_Printf("[USBH] sticky first_report len=%u raw=",
                   (unsigned int)impl_ctx->sticky_first_report_len);
        for (i = 0U; i < (u32)impl_ctx->sticky_first_report_dump_len; ++i) {
            PsLog_Printf("%s%02x",
                       (i == 0U) ? "" : " ",
                       (unsigned int)impl_ctx->sticky_first_report[i]);
        }
        if (impl_ctx->sticky_first_report_len > impl_ctx->sticky_first_report_dump_len) {
            PsLog_Printf(" ...");
        }
        PsLog_Printf("\r\n");
    } else {
        PsLog_Printf("[USBH] sticky first_report none\r\n");
    }

    if (state->initialized != 0U) {
        PsAppUsbHost_PrintSlcrSummary();

        cmd = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_CMD_OFFSET);
        mode = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_MODE_OFFSET);
        isr = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_ISR_OFFSET);
        ier = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_IER_OFFSET);
        portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
        hcsparams = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_HCSPARAMS_OFFSET);
        otgcsr = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_OTGCSR_OFFSET);
        ulpiview = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_ULPIVIEW_OFFSET);
        line_status = (portsc & XUSBPS_PORTSCR_LS_MASK) >> 10;
        port_speed = (portsc & XUSBPS_PORTSCR_PSPD_MASK) >> 26;

        PsLog_Printf("[USBH] reg cmd=0x%08x mode=0x%08x isr=0x%08x ier=0x%08x hcs=0x%08x\r\n",
                   (unsigned int)cmd,
                   (unsigned int)mode,
                   (unsigned int)isr,
                   (unsigned int)ier,
                   (unsigned int)hcsparams);
        PsLog_Printf("[USBH] reg portsc=0x%08x otg=0x%08x ulpi=0x%08x\r\n",
                   (unsigned int)portsc,
                   (unsigned int)otgcsr,
                   (unsigned int)ulpiview);
        PsLog_Printf("[USBH] port1 ccs=%u csc=%u pe=%u pec=%u oca=%u occ=%u susp=%u pr=%u pp=%u owner=%u phcd=%u ls=%u pspd=%u\r\n",
                   (unsigned int)((portsc & XUSBPS_PORTSCR_CCS_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_CSC_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_PE_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_PEC_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_OCA_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_OCC_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_SUSP_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_PR_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_PP_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_PO_MASK) != 0U),
                   (unsigned int)((portsc & XUSBPS_PORTSCR_PHCD_MASK) != 0U),
                   (unsigned int)line_status,
                   (unsigned int)port_speed);
        PsLog_Printf("[USBH] intr ui=%u ue=%u pc=%u aa=%u hch=%u ps=%u as=%u ulpi=%u\r\n",
                   (unsigned int)((isr & XUSBPS_IXR_UI_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_UE_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_PC_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_AA_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_HCH_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_PS_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_AS_MASK) != 0U),
                   (unsigned int)((isr & XUSBPS_IXR_ULPI_MASK) != 0U));
    }
}

void PsAppUsbHost_ForceRootHubScanImpl(PsAppUsbHostContext *ctx)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);

    state = PsAppUsbHost_GetState(impl_ctx);
    if ((state == NULL) || (state->enabled == 0U) || (state->initialized == 0U)) {
        return;
    }

    impl_ctx->force_scan_pending = 1U;
    PsAppUsbHost_RequestRootHubScan();
}

XStatus PsAppUsbHost_SetVbusDriveImpl(PsAppUsbHostContext *ctx, u8 enable)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return XST_INVALID_PARAM;
    }

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);
    state = ctx->state;
    if ((state->enabled == 0U) || (state->initialized == 0U)) {
        return XST_FAILURE;
    }

    if (enable != 0U) {
        PsAppUsbHost_ApplyPortKick((UINTPTR)PS_APP_USBHOST_BASE_ADDR);
    }

    if (PsAppUsbHost_SetVbusDriveByBase(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, enable) != XST_SUCCESS) {
        return XST_FAILURE;
    }

    impl_ctx->last_portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    PsAppUsbHost_ForceRootHubScanImpl(ctx);
    return XST_SUCCESS;
}

XStatus PsAppUsbHost_DumpUlpiImpl(PsAppUsbHostContext *ctx)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;
    u8 vid_low;
    u8 vid_high;
    u8 pid_low;
    u8 pid_high;
    u8 otg_ctrl;
    u8 func_ctrl;
    u8 iface_ctrl;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return XST_INVALID_PARAM;
    }

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);
    state = ctx->state;
    if ((state->enabled == 0U) || (state->initialized == 0U)) {
        return XST_FAILURE;
    }

    if ((PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_VENDOR_ID_LOW, &vid_low) != XST_SUCCESS) ||
        (PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_VENDOR_ID_HIGH, &vid_high) != XST_SUCCESS) ||
        (PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_PRODUCT_ID_LOW, &pid_low) != XST_SUCCESS) ||
        (PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_PRODUCT_ID_HIGH, &pid_high) != XST_SUCCESS) ||
        (PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_OTG_CTRL, &otg_ctrl) != XST_SUCCESS) ||
        (PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_FUNC_CTRL, &func_ctrl) != XST_SUCCESS) ||
        (PsAppUsbHost_UlpiRead(impl_ctx, (UINTPTR)PS_APP_USBHOST_BASE_ADDR, PS_APP_USBHOST_ULPI_REG_IFACE_CTRL, &iface_ctrl) != XST_SUCCESS)) {
        PsLog_Printf("[USBH] ulpi dump failed (viewport timeout)\r\n");
        return XST_FAILURE;
    }

    PsLog_Printf("[USBH] ulpi phy vid=0x%02x%02x pid=0x%02x%02x otg=0x%02x func=0x%02x iface=0x%02x\r\n",
               (unsigned int)vid_high,
               (unsigned int)vid_low,
               (unsigned int)pid_high,
               (unsigned int)pid_low,
               (unsigned int)otg_ctrl,
               (unsigned int)func_ctrl,
               (unsigned int)iface_ctrl);
    return XST_SUCCESS;
}

static XStatus PsAppUsbHost_PortResetImplExpected(PsAppUsbHostContext *ctx,
                                                        u32 expected_generation)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;
    size_t flags;
    u32 portsc;
    u32 timeout_ms;
    XStatus reset_status;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return XST_INVALID_PARAM;
    }

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);
    state = ctx->state;
    if ((state->enabled == 0U) || (state->initialized == 0U)) {
        return XST_FAILURE;
    }

    flags = usb_osal_enter_critical_section();
    if ((impl_ctx->port_recovery_in_progress != 0U) ||
        ((expected_generation != 0U) &&
         ((impl_ctx->active_device_generation != expected_generation) ||
          (impl_ctx->intin_waiting_enumeration == 0U) ||
          (impl_ctx->intin_recovery_generation != expected_generation)))) {
        usb_osal_leave_critical_section(flags);
        return XST_FAILURE;
    }
    impl_ctx->port_recovery_in_progress = 1U;
    /*
     * Only an existing XInput stream owns interrupt-IN recovery. A root-hub
     * reset during first enumeration must remain under the root-hub retry
     * state machine; physical CCS alone must not start an INT-IN wait that
     * later quarantines and blocks VBUS-bounce escalation.
     */
    if ((expected_generation == 0U) &&
        ((impl_ctx->active_xbox_ptr != NULL) ||
         (state->xbox_interface_active != 0U))) {
        impl_ctx->intin_retry_pending = 0U;
        impl_ctx->intin_retry_ticks = 0U;
        impl_ctx->intin_error_streak = 0U;
        impl_ctx->intin_recovery_in_progress = 1U;
        impl_ctx->intin_waiting_enumeration = 1U;
        impl_ctx->intin_reenum_wait_ticks =
            PS_APP_USBHOST_INTIN_REENUM_WAIT_TICKS;
        impl_ctx->intin_quarantined = 0U;
        impl_ctx->intin_recovery_generation =
            impl_ctx->active_device_generation;
    }
    usb_osal_leave_critical_section(flags);

    PsAppUsbHost_ApplyPortKick((UINTPTR)PS_APP_USBHOST_BASE_ADDR);
    if (PsAppUsbHost_SetVbusDriveByBase(impl_ctx,
                                        (UINTPTR)PS_APP_USBHOST_BASE_ADDR,
                                        1U) != XST_SUCCESS) {
        reset_status = XST_FAILURE;
        goto done;
    }

    if (expected_generation != 0U) {
        u8 recovery_still_owned;
        flags = usb_osal_enter_critical_section();
        recovery_still_owned =
            ((impl_ctx->active_device_generation == expected_generation) &&
             (impl_ctx->intin_waiting_enumeration != 0U) &&
             (impl_ctx->intin_recovery_generation == expected_generation)) ? 1U : 0U;
        usb_osal_leave_critical_section(flags);
        if (recovery_still_owned == 0U) {
            reset_status = XST_SUCCESS;
            goto done;
        }
    }

    portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    portsc &= ~XUSBPS_PORTSCR_PE_MASK;
    portsc |= (XUSBPS_PORTSCR_PR_MASK | XUSBPS_PORTSCR_PP_MASK | PS_APP_USBHOST_PORTSC_CHANGE_BITS);
    Xil_Out32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET, portsc);

    usb_osal_msleep(55U);

    portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    portsc &= ~XUSBPS_PORTSCR_PR_MASK;
    portsc |= (XUSBPS_PORTSCR_PP_MASK | PS_APP_USBHOST_PORTSC_CHANGE_BITS);
    Xil_Out32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET, portsc);

    timeout_ms = 0U;
    while (timeout_ms < PS_APP_USBHOST_PORT_RESET_TIMEOUT_MS) {
        portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
        if ((portsc & XUSBPS_PORTSCR_PR_MASK) == 0U) {
            break;
        }
        usb_osal_msleep(1U);
        timeout_ms++;
    }

    impl_ctx->last_portsc = Xil_In32((UINTPTR)PS_APP_USBHOST_BASE_ADDR + XUSBPS_PORTSCR1_OFFSET);
    PsAppUsbHost_ForceRootHubScanImpl(ctx);
    reset_status = (timeout_ms >= PS_APP_USBHOST_PORT_RESET_TIMEOUT_MS) ?
                   XST_FAILURE : XST_SUCCESS;

done:
    flags = usb_osal_enter_critical_section();
    impl_ctx->port_recovery_in_progress = 0U;
    usb_osal_leave_critical_section(flags);
    return reset_status;
}

XStatus PsAppUsbHost_PortResetImpl(PsAppUsbHostContext *ctx)
{
    return PsAppUsbHost_PortResetImplExpected(ctx, 0U);
}

XStatus PsAppUsbHost_PortResetImplForGeneration(PsAppUsbHostContext *ctx,
                                                u32 expected_generation)
{
    if (expected_generation == 0U) {
        return XST_INVALID_PARAM;
    }
    return PsAppUsbHost_PortResetImplExpected(ctx, expected_generation);
}

XStatus PsAppUsbHost_SetRumbleImpl(PsAppUsbHostContext *ctx, u8 large_motor, u8 small_motor)
{
    PsAppUsbHostImplContext *impl_ctx;
    PsAppUsbHostState *state;
    XStatus status;

    if ((ctx == NULL) || (ctx->state == NULL) || (ctx->input == NULL)) {
        return XST_INVALID_PARAM;
    }

    impl_ctx = PsAppUsbHost_GetOrInitImplContext();
    PsAppUsbHost_BindPublicContext(impl_ctx, ctx);
    state = ctx->state;
    if ((state->enabled == 0U) || (state->initialized == 0U) ||
        (state->xbox_interface_active == 0U) ||
        (impl_ctx->active_xbox_ptr == NULL) ||
        (impl_ctx->active_xbox_ptr->hport == NULL) ||
        (impl_ctx->active_xbox_ptr->intout == NULL) ||
        (impl_ctx->int_out_report_buffer_ptr == NULL)) {
        return XST_FAILURE;
    }

    /* Legacy 8-byte motor commands are never valid for generic HID or GIP. */
    if (impl_ctx->protocol_id != PAD_LEGACY) return XST_FAILURE;
    if ((large_motor || small_motor) && !PadService_RumbleEnabled()) {
        large_motor = 0U;
        small_motor = 0U;
    }
    status = PsAppInput_BuildRumbleReportForDriver(impl_ctx->active_input_driver_id,
                                                     NULL,
                                                     large_motor,
                                                     small_motor,
                                                     impl_ctx->int_out_report_buffer_ptr);
    if (status != XST_SUCCESS) return XST_FAILURE;
    status = PsAppUsbHost_SubmitInterruptOut(impl_ctx,
                                             impl_ctx->active_xbox_ptr,
                                             impl_ctx->int_out_report_buffer_ptr,
                                             PS_XINPUT_REPORT_SIZE_OUTPUT,
                                             100U);
    if (status != XST_SUCCESS) {
        return XST_FAILURE;
    }

    return XST_SUCCESS;
}
