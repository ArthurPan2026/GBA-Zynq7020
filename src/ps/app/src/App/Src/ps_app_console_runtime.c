#include "App/Src/ps_app_console_internal.h"

#include <string.h>
#include "FreeRTOS.h"
#include "task.h"
#include "Input/Inc/ps_app_input.h"
#include "Common/Inc/ps_app_time.h"

#include "App/Inc/ps_log.h"

#include "Gba/Inc/ps_gba_regs.h"

static int PsAppConsole_KeyBitFromName(const char *name) {
    if (name == NULL) return -1;
    if (strcmp(name, "a") == 0) return 0;
    if (strcmp(name, "b") == 0) return 1;
    if (strcmp(name, "select") == 0) return 2;
    if (strcmp(name, "start") == 0) return 3;
    if (strcmp(name, "right") == 0) return 4;
    if (strcmp(name, "left") == 0) return 5;
    if (strcmp(name, "up") == 0) return 6;
    if (strcmp(name, "down") == 0) return 7;
    if (strcmp(name, "r") == 0) return 8;
    if (strcmp(name, "l") == 0) return 9;
    return -1;
}

void PsAppConsole_PrintRuntimeHelp(void) {
    PsLog_Printf("  core on|off\r\n");
    PsLog_Printf("  turbo on|off\r\n");
    PsLog_Printf("  lock on|off\r\n");
    PsLog_Printf("  remap on|off\r\n");
    PsLog_Printf("  unsafe on|off\r\n");
    PsLog_Printf("  romsafe on|off      (force ROM DDR single-beat/no-prefetch)\r\n");
    PsLog_Printf("  key <name> on|off   (a/b/select/start/right/left/up/down/r/l)\r\n");
    PsLog_Printf("  vpad open|ping|close   (500 ms lease, heartbeat every 100 ms)\r\n");
    PsLog_Printf("  keymask <hex>\r\n");
    PsLog_Printf("  btn status           (PS-side BTN4/BTN5 on MIO50/51)\r\n");
    PsLog_Printf("  rtc status | rtc sync <unix> [uncert_s] | rtc <unix>\r\n");
    PsLog_Printf("  cycle <dec>\r\n");
    PsLog_Printf("  maxpak <hex>\r\n");
    PsLog_Printf("  commit\r\n");
    PsLog_Printf("  irqen <hex>          (bit0=vsync, bit1=error)\r\n");
    PsLog_Printf("  irqclr <hex>\r\n");
    PsLog_Printf("  errclr\r\n");
    PsLog_Printf("  reset <0|1>\r\n");
    PsLog_Printf("  savestate slot <0..3>|save|load\r\n");
    PsLog_Printf("  rewind on|off\r\n");
    PsLog_Printf("  cheat on|off|clear|list\r\n");
    PsLog_Printf("  cheat add always <addr> <value> [mask]\r\n");
    PsLog_Printf("  cheat add if <op> <addr> <compare> then <value> [mask]\r\n");
}

u8 PsAppConsole_HandleRuntimeCommands(PsAppConsoleContext *ctx, const char *cmd) {
    PsAppRuntimeContext *app;
    char *arg1;
    char *arg2;
    u32 value;
    XStatus status;

    if ((ctx == NULL) || (ctx->runtime == NULL) || (cmd == NULL)) {
        return 0U;
    }

    app = ctx->runtime;

    if (PsAppRuntimeFeature_HandleConsole(app, cmd) != 0U) {
        return 1U;
    }

    if (strcmp(cmd, "commit") == 0) {
        status = PsAppRuntime_ApplyShadowConfig(app);
        if (status != XST_SUCCESS) {
            PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] config commit failed status=%d\r\n", status);
            return 1U;
        }
        PsLog_Printf("[CMD] config committed\r\n");
        return 1U;
    }

    if (!strcmp(cmd,"keymask") || !strcmp(cmd,"key") || !strcmp(cmd,"vpad")) {
        const int lease=!strcmp(cmd,"vpad");
        const int single=!strcmp(cmd,"key");
        arg1=strtok(NULL," \t");
        arg2=strtok(NULL," \t");
        int bit=single ? PsAppConsole_KeyBitFromName(arg1) : -1;
        if (!app->input_ctx || !arg1 ||
            (lease && strcmp(arg1,"open") && strcmp(arg1,"ping") && strcmp(arg1,"close")) ||
            (single && (bit<0 || !arg2 || PsAppConsole_ParseOnOff(arg2,&value))) ||
            (!single && !lease && PsAppConsole_ParseU32Value(arg1,&value))) {
            PS_CMD_ERROR(PS_CMD_INVALID,"[CMD] key <name> on|off, keymask <mask>, vpad open|ping|close\r\n");
            return 1U;
        }
        VirtualPad *v=&app->input_ctx->serial_pad;
        int expired=0;
        taskENTER_CRITICAL();
        u32 now=PsAppTime_GetNowMs();
        VirtualExpire(v,now);
        if (lease) {
            if (!strcmp(arg1,"close")) *v=(VirtualPad){0};
            else if (!strcmp(arg1,"open")) *v=(VirtualPad){.session=1,.heartbeat=now};
            else if (v->session) v->heartbeat=now;
            else expired=1;
        } else {
            if (!single) v->keys=value&1023u;
            else if (value) v->keys|=1u<<bit;
            else v->keys&=~(1u<<bit);
            v->key_at=now;
        }
        if ((lease && strcmp(arg1,"ping")) || (!lease && v->keys!=12u))
            app->input_ctx->serial_epoch++;
        VirtualPad copy=*v;
        taskEXIT_CRITICAL();
        if (expired) {
            PS_CMD_ERROR(PS_CMD_FAILED,"[CMD] vpad expired, open required\r\n");
        } else PsLog_Printf("[CMD] vpad session=%u keys=0x%03x\r\n",copy.session,(unsigned)copy.keys);
        return 1U;
    }

    if ((strcmp(cmd, "btn") == 0) || (strcmp(cmd, "button") == 0)) {
        u32 ps_btn_mask;
        u32 btn4_raw;
        u32 btn5_raw;
        u32 bank1_data;
        u32 bank1_dir;
        u32 bank1_outen;
        u32 mio50_cfg;
        u32 mio51_cfg;

        arg1 = strtok(NULL, " \t");

        if ((arg1 == NULL) || (strcmp(arg1, "status") == 0)) {
            ps_btn_mask = PsAppRuntime_ReadPsButtonMask(app);
            PsAppRuntime_ReadPsButtonRawLevels(app,
                                               &btn4_raw,
                                               &btn5_raw,
                                               &bank1_data,
                                               &bank1_dir,
                                               &bank1_outen,
                                               &mio50_cfg,
                                               &mio51_cfg);
            PsLog_Printf("[CMD] ps_gpio_ready=%u BTN4=%u BTN5=%u mask=0x%02x raw50=%u raw51=%u bank1=0x%08x dir1=0x%08x outen1=0x%08x mio50=0x%08x mio51=0x%08x\r\n",
                       (unsigned int)app->ps_gpio_ready,
                       (unsigned int)((ps_btn_mask & PS_APP_BTN4_MASK) != 0U),
                       (unsigned int)((ps_btn_mask & PS_APP_BTN5_MASK) != 0U),
                       (unsigned int)(ps_btn_mask & (PS_APP_BTN4_MASK | PS_APP_BTN5_MASK)),
                       (unsigned int)btn4_raw,
                       (unsigned int)btn5_raw,
                       (unsigned int)bank1_data,
                       (unsigned int)bank1_dir,
                       (unsigned int)bank1_outen,
                       (unsigned int)mio50_cfg,
                       (unsigned int)mio51_cfg);
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: btn status\r\n");
        return 1U;
    }

    if ((strcmp(cmd, "core") == 0) || (strcmp(cmd, "turbo") == 0) ||
        (strcmp(cmd, "lock") == 0) || (strcmp(cmd, "remap") == 0) ||
        (strcmp(cmd, "unsafe") == 0) || (strcmp(cmd, "romsafe") == 0)) {
        u32 bit;

        arg1 = strtok(NULL, " \t");
        if (PsAppConsole_ParseOnOff(arg1, &value) != 0) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: %s on|off\r\n", cmd);
            return 1U;
        }

        if (strcmp(cmd, "core") == 0) {
            bit = 0U;
        } else if (strcmp(cmd, "lock") == 0) {
            bit = 1U;
        } else if (strcmp(cmd, "turbo") == 0) {
            bit = 2U;
        } else if (strcmp(cmd, "remap") == 0) {
            bit = 5U;
        } else if (strcmp(cmd, "romsafe") == 0) {
            bit = 14U;
        } else {
            bit = 13U;
        }

        if (value != 0U) {
            app->config->ctrl |= (1UL << bit);
        } else {
            app->config->ctrl &= ~(1UL << bit);
        }
        status = PsAppRuntime_ApplyShadowConfig(app);
            if (status != XST_SUCCESS) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] config commit failed status=%d\r\n", status);
                return 1U;
            }
        PsLog_Printf("[CMD] %s=%u ctrl=0x%08x\r\n",
                   cmd,
                   (unsigned int)value,
                   (unsigned int)app->config->ctrl);
        return 1U;
    }

    if (strcmp(cmd, "rtc") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &value) == 0)) {
            app->config->rtc_timestamp = value;
            status = PsAppRuntime_ApplyShadowConfig(app);
            if (status != XST_SUCCESS) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] config commit failed status=%d\r\n", status);
                return 1U;
            }
            PsLog_Printf("[CMD] rtc=0x%08x\r\n", (unsigned int)app->config->rtc_timestamp);
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: rtc <hex>\r\n");
        return 1U;
    }

    if (strcmp(cmd, "cycle") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &value) == 0)) {
            app->config->cycle_precalc = value & 0xFFFFU;
            status = PsAppRuntime_ApplyShadowConfig(app);
            if (status != XST_SUCCESS) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] config commit failed status=%d\r\n", status);
                return 1U;
            }
            PsLog_Printf("[CMD] cycle=%u\r\n", (unsigned int)app->config->cycle_precalc);
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: cycle <dec>\r\n");
        return 1U;
    }

    if (strcmp(cmd, "maxpak") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &value) == 0)) {
            app->config->max_pak_addr = value & 0x1FFFFFFU;
            status = PsAppRuntime_ApplyShadowConfig(app);
            if (status != XST_SUCCESS) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] config commit failed status=%d\r\n", status);
                return 1U;
            }
            PsLog_Printf("[CMD] maxpak=0x%08x\r\n", (unsigned int)app->config->max_pak_addr);
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: maxpak <hex>\r\n");
        return 1U;
    }

    if (strcmp(cmd, "irqen") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &value) == 0)) {
            app->config->irq_enable = value & 0x3U;
            PsGbaRegs_SetIrqEnable(app->regs, app->config->irq_enable);
            PsGbaRegs_ClearIrqStatus(app->regs, PS_APP_IRQ_MASK_VSYNC | PS_APP_IRQ_MASK_ERROR);
            app->diag->last_runtime_irq_sts = 0U;
            PsLog_Printf("[CMD] irqen=0x%x\r\n", (unsigned int)app->config->irq_enable);
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: irqen <hex>\r\n");
        return 1U;
    }

    if (strcmp(cmd, "irqclr") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &value) == 0)) {
            PsGbaRegs_ClearIrqStatus(app->regs, value & 0x3U);
            PsLog_Printf("[CMD] irq status cleared: 0x%x\r\n", (unsigned int)(value & 0x3U));
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: irqclr <hex>\r\n");
        return 1U;
    }

    if (strcmp(cmd, "errclr") == 0) {
        PsGbaRegs_ClearErrorLatch(app->regs);
        PsLog_Printf("[CMD] error latch clear requested\r\n");
        return 1U;
    }

    if (strcmp(cmd, "reset") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &value) == 0)) {
            PsGbaRegs_SetSwReset(app->regs, value & 0x1U);
            PsLog_Printf("[CMD] sw_reset=%u\r\n", (unsigned int)(value & 0x1U));
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: reset <0|1>\r\n");
        return 1U;
    }

    return 0U;
}
