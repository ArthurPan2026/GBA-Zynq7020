#include "App/Src/ps_app_console_internal.h"

#include <string.h>

#include "Input/Inc/ps_app_input.h"
#include "Gamepad/pad_service.h"
#include "UsbHost/Inc/ps_app_usbhost.h"
#include "App/Inc/ps_log.h"

static void PsAppConsole_PrintXinputDiag(PsAppRuntimeContext *app) {
    const PsAppUsbHostState *usb_state;
    const PsAppInputState *input_state;

    if (app == NULL) {
        return;
    }

    usb_state = app->usb_host;
    input_state = app->input;

    PsLog_Printf("[XDIAG] ===== BEGIN =====\r\n");
    PsLog_Printf("[XDIAG] build=%s %s\r\n", __DATE__, __TIME__);
    if (usb_state != NULL) {
        PsLog_Printf("[XDIAG] usb quick present=%u active=%u vid=0x%04x pid=0x%04x intf=%u cls=%02x/%02x/%02x in=0x%02x out=0x%02x\r\n",
                   (unsigned int)usb_state->device_present,
                   (unsigned int)usb_state->xbox_interface_active,
                   (unsigned int)usb_state->vendor_id,
                   (unsigned int)usb_state->product_id,
                   (unsigned int)usb_state->interface_number,
                   (unsigned int)usb_state->interface_class,
                   (unsigned int)usb_state->interface_subclass,
                   (unsigned int)usb_state->interface_protocol,
                   (unsigned int)usb_state->ep_in_addr,
                   (unsigned int)usb_state->ep_out_addr);
    }
    if (input_state != NULL) {
        PsLog_Printf("[XDIAG] input quick active=%u valid=%u reports=%u parse_err=%u unsupported=%u last_len=%u queue_overflow=%u queue_reset=%u\r\n",
                   (unsigned int)input_state->active,
                   (unsigned int)input_state->report_valid,
                   (unsigned int)input_state->report_count,
                   (unsigned int)input_state->parse_error_count,
                   (unsigned int)input_state->unsupported_report_count,
                   (unsigned int)input_state->last_report_len,
                   (unsigned int)input_state->event_queue_overflow_count,
                   (unsigned int)input_state->event_queue_reset_count);
    }

    if (PsAppUsbHost_PrintStatusChecked(app->usb_host_ctx) != XST_SUCCESS) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[XDIAG] usb status unavailable\r\n");
    }
    PsAppInput_PrintStatus(app->input_ctx);
    if ((usb_state == NULL) || (usb_state->device_present == 0U)) {
        PsLog_Printf("[XDIAG] status: USB device is not enumerated yet; inspect port state and root-hub scan\r\n");
    } else if (usb_state->xbox_interface_active == 0U) {
        PsLog_Printf("[XDIAG] status: device enumerated, but controller interface is not active; inspect class binding\r\n");
    } else if ((input_state == NULL) || (input_state->active == 0U)) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[XDIAG] status: controller interface active, but input adapter is not ready; inspect profile and attach queue\r\n");
    } else if (input_state->report_valid == 0U) {
        PsLog_Printf("[XDIAG] status: input adapter ready, but no valid input report received yet; inspect interrupt-IN and first-report logs\r\n");
    } else {
        PsLog_Printf("[XDIAG] status: a valid input report has been received\r\n");
    }
    PsLog_Printf("[XDIAG] ===== END =====\r\n");
}

u8 PsAppConsole_HandleIoCommands(PsAppConsoleContext *ctx, const char *cmd) {
    PsAppRuntimeContext *app;
    char *arg1;
    char *arg2;
    char *arg3;

    if ((ctx == NULL) || (ctx->runtime == NULL) || (cmd == NULL)) {
        return 0U;
    }

    app = ctx->runtime;

    if ((strcmp(cmd, "xdiag") == 0) || (strcmp(cmd, "xinputdiag") == 0)) {
        PsAppConsole_PrintXinputDiag(app);
        return 1U;
    }

    if (strcmp(cmd, "input") == 0) {
        u8 report[PS_XINPUT_MAX_REPORT_BYTES];
        u32 report_len;

        arg1 = strtok(NULL, " \t");
        if (arg1 && !strcmp(arg1,"pad")) {
            PadService_Dump();
            return 1U;
        }
        if (arg1 && (!strcmp(arg1,"export-profile") || !strcmp(arg1,"export-diag"))) {
            if (!PadService_Command(!strcmp(arg1,"export-profile") ? PAD_EXPORT_PROFILE : PAD_EXPORT_DIAG,0)) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] controller unavailable or busy\r\n");
            } else PsLog_Printf("[CMD] export queued\r\n");
            return 1U;
        }
        if ((arg1 == NULL) || (strcmp(arg1, "status") == 0)) {
            PsAppInput_PrintStatus(app->input_ctx);
            return 1U;
        }

        if (strcmp(arg1, "detach") == 0) {
            if (app->input->active && !app->input_ctx->active_device.synthetic) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] physical device owns input\r\n");
                return 1U;
            }
            PsAppInput_OnUsbDetached(app->input_ctx);
            PsLog_Printf("[CMD] input detached\r\n");
            return 1U;
        }

        if (strcmp(arg1, "inject") == 0) {
            arg2 = strtok(NULL, "\r\n");
            if ((arg2 == NULL) ||
                (PsAppConsole_ParseHexBytes(arg2,
                                            report,
                                            sizeof(report),
                                            &report_len) != 0)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: input inject <hex>\r\n");
                PsLog_Printf("[CMD] eg: input inject 0014000000000000000000000000000000000000\r\n");
                return 1U;
            }

            if (PsAppInput_InjectRawReport(app->input_ctx, report, report_len) == XST_SUCCESS) {
                PsLog_Printf("[CMD] input inject ok, bytes=%u\r\n", (unsigned int)report_len);
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] input inject failed\r\n");
            }
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: input status|pad|export-profile|export-diag|inject <hex>|detach\r\n");
        return 1U;
    }

    if (strcmp(cmd, "usb") == 0) {
        u32 on_off;

        arg1 = strtok(NULL, " \t");

        if ((arg1 == NULL) || (strcmp(arg1, "status") == 0)) {
            if (PsAppUsbHost_PrintStatusChecked(app->usb_host_ctx) != XST_SUCCESS) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] usb status unavailable\r\n");
            }
            return 1U;
        }

        if (strcmp(arg1, "diag") == 0) {
            PsAppConsole_PrintXinputDiag(app);
            return 1U;
        }

        if (strcmp(arg1, "kick") == 0) {
            if (PsAppUsbHost_ForceRootHubScanChecked(app->usb_host_ctx) == XST_SUCCESS) {
                PsLog_Printf("[CMD] usb kick requested\r\n");
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] usb kick failed\r\n");
            }
            return 1U;
        }

        if (strcmp(arg1, "portreset") == 0) {
            if (PsAppUsbHost_PortReset(app->usb_host_ctx) == XST_SUCCESS) {
                PsLog_Printf("[CMD] usb portreset ok\r\n");
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] usb portreset failed\r\n");
            }
            return 1U;
        }

        if (strcmp(arg1, "ulpi") == 0) {
            if (PsAppUsbHost_DumpUlpi(app->usb_host_ctx) == XST_SUCCESS) {
                PsLog_Printf("[CMD] usb ulpi ok\r\n");
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] usb ulpi failed\r\n");
            }
            return 1U;
        }

        if (strcmp(arg1, "vbus") == 0) {
            arg2 = strtok(NULL, " \t");
            if (PsAppConsole_ParseOnOff(arg2, &on_off) != 0) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: usb vbus on|off\r\n");
                return 1U;
            }
            if (PsAppUsbHost_SetVbusDrive(app->usb_host_ctx, (u8)on_off) == XST_SUCCESS) {
                PsLog_Printf("[CMD] usb vbus=%u\r\n", (unsigned int)on_off);
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] usb vbus set failed\r\n");
            }
            return 1U;
        }

        if (strcmp(arg1, "rumble") == 0) {
            u32 large_motor;
            u32 small_motor;

            arg2 = strtok(NULL, " \t");
            arg3 = strtok(NULL, " \t");
            if ((arg2 == NULL) || (arg3 == NULL) ||
                (PsAppConsole_ParseU32Value(arg2, &large_motor) != 0) ||
                (PsAppConsole_ParseU32Value(arg3, &small_motor) != 0) ||
                (large_motor > 255U) || (small_motor > 255U)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: usb rumble <large 0-255> <small 0-255>\r\n");
                return 1U;
            }

            if (PsAppUsbHost_SetRumble(app->usb_host_ctx, (u8)large_motor, (u8)small_motor) == XST_SUCCESS) {
                PsLog_Printf("[CMD] usb rumble ok L=%u S=%u\r\n",
                           (unsigned int)large_motor,
                           (unsigned int)small_motor);
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] usb rumble failed\r\n");
            }
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: usb status|diag|kick|portreset|ulpi|vbus on|off|rumble <large 0-255> <small 0-255>\r\n");
        return 1U;
    }

    return 0U;
}
