#include "App/Inc/ps_app_runtime.h"
#include "Common/Inc/ps_settings.h"
#include "Common/Inc/ps_app_time.h"
#include "Led/Inc/ps_volume_keys.h"
#include "App/Inc/ps_app_runtime_command.h"

#include <string.h>

#include "FreeRTOS.h"
#include "task.h"
#include "xil_io.h"
#include "xparameters.h"
#include "xuartps.h"
#include "ps_log.h"

#include "Audio/Inc/ps_audio_codec.h"
#include "Diagnostics/Inc/ps_app_diag.h"
#include "Gba/Inc/ps_gba_regs.h"
#include "Vdma/Inc/ps_hdmi_vdma.h"
#include "ps_pl_contract_generated.h"
#include "Input/Inc/ps_app_input.h"
#include "Save/Inc/ps_app_save.h"
#include "Video/Inc/ps_app_video.h"
#include "Hdmi/Inc/ps_app_hdmi_link.h"
#include "UsbHost/Inc/ps_app_usbhost.h"

/*
 * 这里显式保留 MIO50/MIO51 的 SLCR 地址，是为了在应用启动阶段兜底覆盖
 * 旧 platform/ps7_init 残留的错误配置。实测错误配置会把 BTN4/BTN5 钉死，
 * 导致 raw50/raw51 始终不变，UART 侧也看不到按键边沿。
 */
#define PS_APP_SLCR_LOCK_ADDR          0xF8000004U
#define PS_APP_SLCR_UNLOCK_ADDR        0xF8000008U
#define PS_APP_SLCR_LOCK_CODE          0x0000767BU
#define PS_APP_SLCR_UNLOCK_CODE        0x0000DF0DU
#define PS_APP_MIO50_CFG_ADDR          0xF80007C8U
#define PS_APP_MIO51_CFG_ADDR          0xF80007CCU
#define PS_APP_MIO_GPIO_INPUT_CFG      0x00000200U
#if defined(XPAR_HDMI_VIDEO_PIPELINE_S_AXI_BASEADDR)
#define PS_APP_VIDEO_CORE_REG_BASE XPAR_HDMI_VIDEO_PIPELINE_S_AXI_BASEADDR
#elif defined(XPAR_HDMI_VIDEO_PIPELINE_BASEADDR)
#define PS_APP_VIDEO_CORE_REG_BASE XPAR_HDMI_VIDEO_PIPELINE_BASEADDR
#elif defined(XPAR_HDMI_VIDEO_PIPELINE_0_S_AXI_BASEADDR)
#define PS_APP_VIDEO_CORE_REG_BASE XPAR_HDMI_VIDEO_PIPELINE_0_S_AXI_BASEADDR
#elif defined(XPAR_VIDEO_PIPELINE_0_S_AXI_BASEADDR)
#define PS_APP_VIDEO_CORE_REG_BASE XPAR_VIDEO_PIPELINE_0_S_AXI_BASEADDR
#elif defined(XPAR_VIDEO_PIPELINE_0_BASEADDR)
#define PS_APP_VIDEO_CORE_REG_BASE XPAR_VIDEO_PIPELINE_0_BASEADDR
#else
#error "EmbeddedVideoIP S_AXI base address is missing; export the updated hardware platform."
#endif
/* UI 音量参数（百分比域）：0..100，按键步进 5，I2S 默认音量恢复为 45。 */
#define PS_APP_AUDIO_VOLUME_MAX        100U
#define PS_APP_AUDIO_VOLUME_STEP       5U
static void PsAppRuntime_PrintPsButtons(u32 ps_btn_mask) {
    PsLog_Event("input", PS_LOG_INFO, "[BTN] ps BTN4=%u BTN5=%u mask=0x%02x\r\n",
               (unsigned int)((ps_btn_mask & PS_APP_BTN4_MASK) != 0U),
               (unsigned int)((ps_btn_mask & PS_APP_BTN5_MASK) != 0U),
               (unsigned int)(ps_btn_mask & (PS_APP_BTN4_MASK | PS_APP_BTN5_MASK)));
}

static u8 PsAppRuntime_ClampAudioVolumePercent(u32 volume_percent) {
    /* 所有外部入口统一钳制到 0..100，避免异常值进入 codec 映射。 */
    if (volume_percent > PS_APP_AUDIO_VOLUME_MAX) {
        return (u8)PS_APP_AUDIO_VOLUME_MAX;
    }
    return (u8)volume_percent;
}


/*
 * Zybo Z7-20 上这两个 PS 按键最终应工作在 0x00000200 配置下。
 * 如果启动后仍保留旧的 0x00001201，按钮输入会被内部上拉扰乱，
 * 所以这里在 XGpioPs 初始化完成后再强制写一次，确保应用层读到真实电平。
 */
static void PsAppRuntime_ForcePsButtonMioConfig(void) {
    Xil_Out32(PS_APP_SLCR_UNLOCK_ADDR, PS_APP_SLCR_UNLOCK_CODE);
    Xil_Out32(PS_APP_MIO50_CFG_ADDR, PS_APP_MIO_GPIO_INPUT_CFG);
    Xil_Out32(PS_APP_MIO51_CFG_ADDR, PS_APP_MIO_GPIO_INPUT_CFG);
    Xil_Out32(PS_APP_SLCR_LOCK_ADDR, PS_APP_SLCR_LOCK_CODE);
}

/*
 * 这个调试接口保留 raw50/raw51、bank1、dir1、outen1 和 mio50/mio51，
 * 是为了以后再次遇到“按键没反应”时，能够一步区分：
 * 1) 应用逻辑问题；
 * 2) GPIO 方向/输出使能问题；
 * 3) MIO/SLCR 配置残留问题。
 */
void PsAppRuntime_ReadPsButtonRawLevels(PsAppRuntimeContext *ctx,
                                        u32 *btn4_level,
                                        u32 *btn5_level,
                                        u32 *bank1_data,
                                        u32 *bank1_dir,
                                        u32 *bank1_outen,
                                        u32 *mio50_cfg,
                                        u32 *mio51_cfg) {
    if (btn4_level != NULL) {
        *btn4_level = 0U;
    }
    if (btn5_level != NULL) {
        *btn5_level = 0U;
    }
    if (bank1_data != NULL) {
        *bank1_data = 0U;
    }
    if (bank1_dir != NULL) {
        *bank1_dir = 0U;
    }
    if (bank1_outen != NULL) {
        *bank1_outen = 0U;
    }
    if (mio50_cfg != NULL) {
        *mio50_cfg = 0U;
    }
    if (mio51_cfg != NULL) {
        *mio51_cfg = 0U;
    }

    if ((ctx == NULL) || (ctx->ps_gpio == NULL) || (ctx->ps_gpio_ready == 0U)) {
        return;
    }

#if defined(XPAR_XGPIOPS_0_BASEADDR) || defined(XPAR_XGPIOPS_0_DEVICE_ID)
    if (btn4_level != NULL) {
        *btn4_level = XGpioPs_ReadPin(ctx->ps_gpio, PS_APP_BTN4_MIO_PIN);
    }
    if (btn5_level != NULL) {
        *btn5_level = XGpioPs_ReadPin(ctx->ps_gpio, PS_APP_BTN5_MIO_PIN);
    }
    if (bank1_data != NULL) {
        *bank1_data = XGpioPs_Read(ctx->ps_gpio, XGPIOPS_BANK1);
    }
    if (bank1_dir != NULL) {
        *bank1_dir = XGpioPs_GetDirection(ctx->ps_gpio, XGPIOPS_BANK1);
    }
    if (bank1_outen != NULL) {
        *bank1_outen = XGpioPs_GetOutputEnable(ctx->ps_gpio, XGPIOPS_BANK1);
    }
    if (mio50_cfg != NULL) {
        *mio50_cfg = Xil_In32(PS_APP_MIO50_CFG_ADDR);
    }
    if (mio51_cfg != NULL) {
        *mio51_cfg = Xil_In32(PS_APP_MIO51_CFG_ADDR);
    }
#endif
}

u32 PsAppRuntime_ReadPsButtonMask(PsAppRuntimeContext *ctx) {
    u32 ps_btn_mask;

    if ((ctx == NULL) || (ctx->ps_gpio == NULL) || (ctx->ps_gpio_ready == 0U)) {
        return 0U;
    }

    ps_btn_mask = 0U;
#if defined(XPAR_XGPIOPS_0_BASEADDR) || defined(XPAR_XGPIOPS_0_DEVICE_ID)
    /*
     * 当前板上的实际行为是：空闲为低电平，按下为高电平。
     * 因此这里按 active-high 解释 BTN4/BTN5，和 raw50/raw51 的诊断输出保持一致。
     */
    if (XGpioPs_ReadPin(ctx->ps_gpio, PS_APP_BTN4_MIO_PIN) != 0U) {
        ps_btn_mask |= PS_APP_BTN4_MASK;
    }
    if (XGpioPs_ReadPin(ctx->ps_gpio, PS_APP_BTN5_MIO_PIN) != 0U) {
        ps_btn_mask |= PS_APP_BTN5_MASK;
    }
#endif
    return ps_btn_mask;
}

static u8 PsAppRuntime_IsAudioOwner(void) {
    return (u8)((PsAppRuntimeCommand_IsOwnerTask() != 0U) ||
                (PsAppRuntimeCommand_IsBootstrapTask() != 0U));
}

static u8 HdmiAudioAvailable(PsAppRuntimeContext *ctx) {
    return ctx->hdmi && ctx->vdma && ctx->vdma->is_ready &&
        ctx->hdmi->hpd_level && ctx->hdmi->link_mode_request_written &&
        PsAppHdmiEdid_IsValid(&ctx->hdmi->edid) &&
        PsAppHdmiEdid_SinkType(&ctx->hdmi->edid)==PS_APP_HDMI_SINK_HDMI &&
        ctx->hdmi->edid_audio_48k_24bit_supported &&
        ctx->vdma->selection_valid && ctx->vdma->output_mode_valid &&
        ctx->vdma->selected_mode.link_protocol==VIDEO_EDID_LINK_HDMI &&
        ctx->vdma->selected_mode.lpcm_channels_by_rate_size[2][2]>=2U;
}

static void LoadAudioTarget(PsAppAudioState *a,u8 path) {
    a->target=path;
    a->volume=(u8)PsSettings_Volume(path);
    a->mute=(u8)PsSettings_Mute(path);
}

static XStatus ProgramEndpoint(PsAppRuntimeContext *ctx,u8 route,u8 path,u8 level,u8 muted) {
    PsAppAudioState *a=ctx->audio;
    u8 on=route==path || route==PS_APP_AUDIO_PATH_BOTH;
    muted=muted || !level || a->boot_hold || a->guard_hold || a->pause_hold || !on;
    if (path==PS_APP_AUDIO_PATH_I2S_CODEC) {
        if (!ctx->codec || !ctx->codec->is_ready) return XST_SUCCESS;
        if (!on) return PsAudioCodec_SetMute(ctx->codec,1U);
        if (PsAudioCodec_SetHeadphoneVolume(ctx->codec,level)!=XST_SUCCESS)
            return XST_FAILURE;
        return PsAudioCodec_SetDigitalMute(ctx->codec,muted);
    }
    if (!ctx->vdma || !ctx->vdma->is_ready) return XST_SUCCESS;
    if (!on || !HdmiAudioAvailable(ctx)) {
        if (ctx->vdma->audio_enabled &&
            PsHdmiVdma_SetHdmiAudioEnabled(ctx->vdma,0U)!=XST_SUCCESS) return XST_FAILURE;
        a->hdmi_live=0U;
        return XST_SUCCESS;
    }
    if (PsHdmiVdma_SetAudioGainQ15(ctx->vdma,
        PsAppAudioRouteLogic_VolumeToGainQ15(level))!=XST_SUCCESS) return XST_FAILURE;
    if (!ctx->vdma->audio_enabled &&
        PsHdmiVdma_SetHdmiAudioEnabled(ctx->vdma,1U)!=XST_SUCCESS) return XST_FAILURE;
    if (PsHdmiVdma_SetAudioMute(ctx->vdma,muted)!=XST_SUCCESS) return XST_FAILURE;
    a->hdmi_live=1U;
    return XST_SUCCESS;
}

static XStatus ApplyEndpoint(PsAppRuntimeContext *ctx,u8 route,u8 path) {
    PsAppAudioState *a=ctx->audio;
    return ProgramEndpoint(ctx,route,path,
        path==a->target ? a->volume : (u8)PsSettings_Volume(path),
        path==a->target ? a->mute : (u8)PsSettings_Mute(path));
}

/* An editor command names its output even if the shortcut target changes
 * before the audio owner dequeues it. Commit only after programming succeeds. */
XStatus PsAppRuntime_EditEndpoint(PsAppRuntimeContext *ctx,u8 path,u8 edit_mute,u8 value) {
    if (!ctx || !ctx->audio || path>1U || edit_mute>1U || value>(edit_mute?1U:100U))
        return XST_INVALID_PARAM;
    if (!PsAppRuntime_IsAudioOwner())
        return PsAppRuntimeCommand_Submit(ctx,PS_APP_RUNTIME_COMMAND_AUDIO_EDIT_ENDPOINT,
            NULL,((u32)path<<16) | ((u32)edit_mute<<8) | value);
    PsAppAudioState *a=ctx->audio;
    u8 route=a->route.active_path;
    if (a->route.status!=PS_APP_AUDIO_ROUTE_IDLE ||
        (route!=PS_APP_AUDIO_PATH_BOTH && path!=route)) return XST_DEVICE_BUSY;
    if (path==a->target)
        return edit_mute ? PsAppRuntime_SetAudioMute(ctx,value) : PsAppRuntime_SetAudioVolume(ctx,value);
    u8 level=edit_mute ? (u8)PsSettings_Volume(path) : value;
    u8 muted=edit_mute ? value : (u8)PsSettings_Mute(path);
    XStatus status=ProgramEndpoint(ctx,route,path,level,muted);
    if (status!=XST_SUCCESS) {
        (void)ApplyEndpoint(ctx,route,path);
    } else if (edit_mute) PsSettings_SetMute(path,muted);
    else {
        PsSettings_SetVolume(path,level);
        PsLed_ShowVolume(level);
    }
    return status;
}

static int ChangeEndpoint(void *context,uint8_t route,uint8_t path) {
    return ApplyEndpoint((PsAppRuntimeContext *)context,route,path)!=XST_SUCCESS;
}

static XStatus ApplyRoute(PsAppRuntimeContext *ctx,u8 route) {
    XStatus hp=ApplyEndpoint(ctx,route,PS_APP_AUDIO_PATH_I2S_CODEC);
    XStatus hdmi=ApplyEndpoint(ctx,route,PS_APP_AUDIO_PATH_HDMI);
    return hp==XST_SUCCESS ? hdmi : hp;
}

static XStatus PsAppRuntime_ApplyAudioOutputStateOwned(PsAppRuntimeContext *ctx) {
    return ApplyRoute(ctx,ctx->audio->route.active_path);
}

XStatus PsAppRuntime_SetAudioTarget(PsAppRuntimeContext *ctx,u8 target) {
    if (!ctx || !ctx->audio || target>1U) return XST_INVALID_PARAM;
    if (!PsAppRuntime_IsAudioOwner())
        return PsAppRuntimeCommand_Submit(ctx,PS_APP_RUNTIME_COMMAND_AUDIO_TARGET,NULL,target);
    if (ctx->audio->route.active_path!=PS_APP_AUDIO_PATH_BOTH ||
        ctx->audio->route.status!=PS_APP_AUDIO_ROUTE_IDLE) return XST_DEVICE_BUSY;
    taskENTER_CRITICAL();
    PsSettings_SetTarget(target);
    LoadAudioTarget(ctx->audio,target);
    taskEXIT_CRITICAL();
    return XST_SUCCESS;
}

XStatus PsAppRuntime_SetAudioGuard(PsAppRuntimeContext *ctx,u8 hold) {
    if (!ctx || !ctx->audio || hold>1U) return XST_INVALID_PARAM;
    if (!PsAppRuntime_IsAudioOwner())
        return PsAppRuntimeCommand_Submit(ctx,PS_APP_RUNTIME_COMMAND_AUDIO_GUARD,NULL,hold);
    ctx->audio->guard_hold=hold;
    return PsAppRuntime_ApplyAudioOutputStateOwned(ctx);
}

XStatus PsAppRuntime_ApplyAudioOutputState(PsAppRuntimeContext *ctx) {
    if ((ctx == NULL) || (ctx->audio == NULL)) {
        return XST_FAILURE;
    }
    if (PsAppRuntime_IsAudioOwner() == 0U) {
        return PsAppRuntimeCommand_Submit(ctx,
                                          PS_APP_RUNTIME_COMMAND_AUDIO_APPLY,
                                          NULL,
                                          0U);
    }
    return PsAppRuntime_ApplyAudioOutputStateOwned(ctx);
}

static XStatus PsAppRuntime_SetAudioVolumeOwned(PsAppRuntimeContext *ctx,
                                                u32 volume_percent) {
    u8 previous_volume;
    XStatus status;
    if ((ctx == NULL) || (ctx->audio == NULL)) {
        return XST_FAILURE;
    }
    previous_volume = ctx->audio->volume;
    ctx->audio->volume = PsAppRuntime_ClampAudioVolumePercent(volume_percent);
    if (ctx->audio->volume == previous_volume) {
        PsLed_ShowVolume(ctx->audio->volume);
        return XST_SUCCESS;
    }
    status = ApplyEndpoint(ctx,ctx->audio->route.active_path,ctx->audio->target);
    if (status != XST_SUCCESS) {
        ctx->audio->volume = previous_volume;
        (void)ApplyEndpoint(ctx,ctx->audio->route.active_path,ctx->audio->target);
    } else {
        PsSettings_SetVolume(ctx->audio->target,ctx->audio->volume);
        PsLed_ShowVolume(ctx->audio->volume);
    }
    return status;
}

XStatus PsAppRuntime_SetAudioVolume(PsAppRuntimeContext *ctx, u32 volume_percent) {
    if ((ctx == NULL) || (ctx->audio == NULL)) {
        return XST_FAILURE;
    }
    if (PsAppRuntime_IsAudioOwner() == 0U) {
        return PsAppRuntimeCommand_Submit(ctx,
                                          PS_APP_RUNTIME_COMMAND_AUDIO_SET_VOLUME,
                                          NULL,
                                          volume_percent);
    }
    return PsAppRuntime_SetAudioVolumeOwned(ctx, volume_percent);
}

static XStatus PsAppRuntime_SetAudioMuteOwned(PsAppRuntimeContext *ctx, u8 mute) {
    u8 previous_mute;
    XStatus status;

    if ((ctx == NULL) || (ctx->audio == NULL) || (mute > 1U)) {
        return XST_FAILURE;
    }
    previous_mute = ctx->audio->mute;
    ctx->audio->mute = mute;
    status = ApplyEndpoint(ctx,ctx->audio->route.active_path,ctx->audio->target);
    if (status != XST_SUCCESS) {
        ctx->audio->mute = previous_mute;
        (void)ApplyEndpoint(ctx,ctx->audio->route.active_path,ctx->audio->target);
    } else PsSettings_SetMute(ctx->audio->target,mute);
    return status;
}

XStatus PsAppRuntime_SetAudioMute(PsAppRuntimeContext *ctx, u8 mute) {
    if ((ctx == NULL) || (ctx->audio == NULL) || (mute > 1U)) {
        return XST_FAILURE;
    }
    if (PsAppRuntime_IsAudioOwner() == 0U) {
        return PsAppRuntimeCommand_Submit(ctx,
                                          PS_APP_RUNTIME_COMMAND_AUDIO_SET_MUTE,
                                          NULL,
                                          (u32)mute);
    }
    return PsAppRuntime_SetAudioMuteOwned(ctx, mute);
}

static XStatus PsAppRuntime_ProgramAudioOwned(PsAppRuntimeContext *ctx) {
    XStatus status;
    if ((ctx == NULL) || (ctx->audio == NULL) || (ctx->codec == NULL) ||
        (ctx->codec->is_ready == 0U)) {
        return XST_FAILURE;
    }
    status = PsAudioCodec_ProgramPlayback(ctx->codec,
                                          ctx->audio->sample_rate_hz,
                                          ctx->audio->bits_per_sample);
    if (status != XST_SUCCESS) {
        return status;
    }
    return ApplyEndpoint(ctx,ctx->audio->route.active_path,PS_APP_AUDIO_PATH_I2S_CODEC);
}

XStatus PsAppRuntime_ProgramAudio(PsAppRuntimeContext *ctx) {
    if ((ctx == NULL) || (ctx->audio == NULL)) {
        return XST_FAILURE;
    }
    if (PsAppRuntime_IsAudioOwner() == 0U) {
        return PsAppRuntimeCommand_Submit(ctx,
                                          PS_APP_RUNTIME_COMMAND_AUDIO_PROGRAM,
                                          NULL,
                                          0U);
    }
    return PsAppRuntime_ProgramAudioOwned(ctx);
}

static XStatus PsAppRuntime_SetAudioFormatOwned(PsAppRuntimeContext *ctx,
                                                u32 sample_rate_hz,
                                                u16 bits_per_sample) {
    u16 sample_rate_reg;
    u16 word_length_bits;
    u32 old_sample_rate;
    u16 old_bits_per_sample;
    XStatus status;

    if ((ctx == NULL) || (ctx->audio == NULL) ||
        (ctx->codec == NULL) || (ctx->codec->is_ready == 0U)) {
        return XST_FAILURE;
    }
    if ((PsAudioCodec_ResolveSampleRateReg(sample_rate_hz, &sample_rate_reg) != XST_SUCCESS) ||
        (PsAudioCodec_ResolveWordLengthBits(bits_per_sample, &word_length_bits) != XST_SUCCESS)) {
        return XST_INVALID_PARAM;
    }
    (void)sample_rate_reg;
    (void)word_length_bits;

    old_sample_rate = ctx->audio->sample_rate_hz;
    old_bits_per_sample = ctx->audio->bits_per_sample;
    ctx->audio->sample_rate_hz = sample_rate_hz;
    ctx->audio->bits_per_sample = bits_per_sample;
    status = PsAppRuntime_ProgramAudioOwned(ctx);
    if (status != XST_SUCCESS) {
        ctx->audio->sample_rate_hz = old_sample_rate;
        ctx->audio->bits_per_sample = old_bits_per_sample;
        (void)PsAppRuntime_ProgramAudioOwned(ctx);
    }
    return status;
}

XStatus PsAppRuntime_SetAudioFormat(PsAppRuntimeContext *ctx,
                                    u32 sample_rate_hz,
                                    u16 bits_per_sample) {
    u32 packed;
    if ((ctx == NULL) || (ctx->audio == NULL) ||
        (sample_rate_hz > 0x00FFFFFFU) || (bits_per_sample > 0xFFU)) {
        return XST_INVALID_PARAM;
    }
    if (PsAppRuntime_IsAudioOwner() == 0U) {
        packed = (sample_rate_hz & 0x00FFFFFFU) | ((u32)bits_per_sample << 24);
        return PsAppRuntimeCommand_Submit(ctx,
                                          PS_APP_RUNTIME_COMMAND_AUDIO_SET_FORMAT,
                                          NULL,
                                          packed);
    }
    return PsAppRuntime_SetAudioFormatOwned(ctx, sample_rate_hz, bits_per_sample);
}

XStatus PsAppRuntime_RequestAudioOutputPath(PsAppRuntimeContext *ctx, u8 path) {
    PsAppAudioRouteResult result;

    if ((ctx == NULL) || (ctx->audio == NULL) || (ctx->ui == NULL)) {
        return XST_INVALID_PARAM;
    }
    taskENTER_CRITICAL();
    if (ctx->ui->mode != (u8)PS_APP_UI_MODE_MENU) {
        taskEXIT_CRITICAL();
        return XST_DEVICE_BUSY;
    }
    result = PsAppAudioRouteLogic_Request(&ctx->audio->route, path);
    if (result == PS_APP_AUDIO_ROUTE_RESULT_OK) {
        ctx->audio->save_route = ctx->audio->route.active_path!=path;
        if (!ctx->audio->save_route) PsSettings_AudioPath(path);
    }
    taskEXIT_CRITICAL();
    if (result == PS_APP_AUDIO_ROUTE_RESULT_OK) {
        return XST_SUCCESS;
    }
    return (result == PS_APP_AUDIO_ROUTE_RESULT_BUSY) ? XST_DEVICE_BUSY : XST_INVALID_PARAM;
}

void PsAppRuntime_GetAudioRouteSnapshot(PsAppRuntimeContext *ctx,
                                        PsAppAudioRouteState *route_out) {
    if ((ctx == NULL) || (ctx->audio == NULL) || (route_out == NULL)) {
        return;
    }
    taskENTER_CRITICAL();
    *route_out = ctx->audio->route;
    taskEXIT_CRITICAL();
}

void PsAppRuntime_ProcessAudioOutputPathRequest(PsAppRuntimeContext *ctx) {
    if (!ctx || !ctx->audio || !PsAppRuntimeCommand_IsOwnerTask()) return;
    PsAppAudioState *a=ctx->audio;
    taskENTER_CRITICAL();
    if (ctx->ui && ctx->ui->mode==PS_APP_UI_MODE_MENU && PsSettings_TakeUpdate()) {
        u8 path=(u8)PsSettings_Output();
        LoadAudioTarget(a,(u8)PsSettings_Target(path));
        if (path!=a->route.active_path) {
            (void)PsAppAudioRouteLogic_Request(&a->route,path);
            a->save_route=0;
        }
        a->boot_hold=1;
    }
    u8 old=a->route.active_path, next=a->route.requested_path;
    u8 pending=a->route.status==PS_APP_AUDIO_ROUTE_PENDING;
    u8 release=a->boot_hold;
    a->boot_hold=0;
    if (pending) a->route.status=PS_APP_AUDIO_ROUTE_SWITCHING;
    taskEXIT_CRITICAL();
    if (!pending) {
        if (release) {
            if (ApplyRoute(ctx,old)!=XST_SUCCESS)
                PsLog_Event("audio",PS_LOG_ERROR,"[AUDIO] startup failed\r\n");
        } else if ((a->hdmi_live && !ctx->vdma->audio_enabled) ||
                   a->hdmi_live!=(old!=PS_APP_AUDIO_PATH_I2S_CODEC && HdmiAudioAvailable(ctx))) {
            (void)ApplyEndpoint(ctx,old,PS_APP_AUDIO_PATH_HDMI);
        }
        return;
    }
    if (release) (void)ApplyRoute(ctx,old);
    unsigned error=PsAppAudioRouteLogic_Transition(old,next,ChangeEndpoint,ctx);
    taskENTER_CRITICAL();
    if (!error) {
        a->route.active_path=next;
        LoadAudioTarget(a,(u8)PsSettings_Target(next));
        if (a->save_route) PsSettings_AudioPath(next);
    }
    a->route.last_error=error;
    a->route.status=error ? PS_APP_AUDIO_ROUTE_FAILED : PS_APP_AUDIO_ROUTE_IDLE;
    a->save_route=0;
    taskEXIT_CRITICAL();
    PsLog_Event("audio",error ? PS_LOG_ERROR : PS_LOG_INFO,"[AUDIO] output route=%s err=%u\r\n",
                PsAppAudioRouteLogic_PathName(a->route.active_path),error);
}

XStatus PsAppRuntime_InitPsGpio(PsAppRuntimeContext *ctx) {
    XStatus status;
#if defined(XPAR_XGPIOPS_0_BASEADDR) || defined(XPAR_XGPIOPS_0_DEVICE_ID)
    XGpioPs_Config *cfg;
#endif

    if ((ctx == NULL) || (ctx->ps_gpio == NULL)) {
        return XST_FAILURE;
    }

    ctx->ps_gpio_ready = 0U;
    ctx->ps_btn_last_mask = 0U;

#if defined(XPAR_XGPIOPS_0_BASEADDR) || defined(XPAR_XGPIOPS_0_DEVICE_ID)
#if defined(SDT)
    cfg = XGpioPs_LookupConfig(XPAR_XGPIOPS_0_BASEADDR);
#else
    cfg = XGpioPs_LookupConfig(XPAR_XGPIOPS_0_DEVICE_ID);
#endif
    if (cfg == NULL) {
        return XST_FAILURE;
    }

    status = XGpioPs_CfgInitialize(ctx->ps_gpio, cfg, cfg->BaseAddr);
    if (status != XST_SUCCESS) {
        return status;
    }

    PsAppRuntime_ForcePsButtonMioConfig();

    XGpioPs_SetDirectionPin(ctx->ps_gpio, PS_APP_BTN4_MIO_PIN, 0U);
    XGpioPs_SetOutputEnablePin(ctx->ps_gpio, PS_APP_BTN4_MIO_PIN, 0U);
    XGpioPs_SetDirectionPin(ctx->ps_gpio, PS_APP_BTN5_MIO_PIN, 0U);
    XGpioPs_SetOutputEnablePin(ctx->ps_gpio, PS_APP_BTN5_MIO_PIN, 0U);

    ctx->ps_gpio_ready = 1U;
    ctx->ps_btn_last_mask = PsAppRuntime_ReadPsButtonMask(ctx);
    return XST_SUCCESS;
#else
    (void)status;
    PsLog_Event("init", PS_LOG_WARN, "[INIT] 8 warning: BSP has no XGPIOPS instance, regenerate platform from updated XSA\r\n");
    return XST_SUCCESS;
#endif
}

static void PsAppRuntime_InitDefaults(PsAppRuntimeContext *ctx) {
    ctx->config->ctrl =
        (PsGbaRegs_Read(ctx->regs, GBA_REG_CTRL) | PS_APP_GBA_CTRL_BOOT_REQUIRED) &
        ~GBA_CTRL_CORE_ON;
    ctx->config->keys = 0U;
    ctx->config->max_pak_addr = 0U;
    /* One blocking Flash sector erase exceeds the old 4096-cycle lead.
     * Allow just under 1 ms at 100 MHz / 6, keeping the normal speed lock. */
    ctx->config->cycle_precalc = 16384U;
    ctx->config->rtc_timestamp = 0U;
    ctx->config->rtc_timestamp_saved = 0U;
    ctx->config->irq_enable = PS_APP_IRQ_MASK_DEFAULT;

    ctx->audio->sample_rate_hz = 48000U;
    ctx->audio->bits_per_sample = 24U;
    /* First paint uses RAM defaults. The storage owner loads preferences. */
    PsAppAudioRouteLogic_Init(&ctx->audio->route,(u8)PsSettings_Output());
    LoadAudioTarget(ctx->audio,(u8)PsSettings_Target(ctx->audio->route.active_path));
    ctx->audio->pcm_source_overflow=0U;
    ctx->audio->guard_hold=0U;
    ctx->audio->hdmi_live=0U;
    ctx->audio->boot_hold=1U;
    ctx->audio->save_route=0U;

    ctx->video->display_frame_idx = 0xFFU;
    ctx->video->pending_frame_idx = 0xFFU;
    ctx->video->display_frame_change_count = 0U;
    ctx->video->fbcap_last_frame_seq = 0U;
    ctx->video->fbcap_last_buf_idx = 0xFFU;
    ctx->video->fbcap_last_frame_idx = 0xFFU;
    ctx->video->blit_count = 0U;
    ctx->video->blit_last_us = 0U;
    ctx->video->blit_max_us = 0U;
    ctx->video->blit_total_us = 0U;
    ctx->video->blit_seq_gap_max = 0U;
    ctx->video->blit_seq_glitch_drop = 0U;

    ctx->rom->loaded = 0U;
    ctx->rom->is_loading = 0U;
    ctx->rom->sig_flash1m = 0U;
    ctx->rom->sig_flash = 0U;
    ctx->rom->sig_sram = 0U;
    ctx->rom->sig_eeprom = 0U;
    ctx->rom->quirk_remap = 0U;
    ctx->rom->quirk_sram_disable = 0U;
    ctx->rom->quirk_gpio = 0U;
    ctx->rom->quirk_tilt = 0U;
    ctx->rom->quirk_solar = 0U;
    ctx->rom->bios_mode = (u8)PS_APP_BIOS_MODE_INTERNAL;
    ctx->rom->bios_load_ok = 0U;
    ctx->rom->bios_external_present = 0U;
    ctx->rom->bios_bytes_loaded = 0U;
    ctx->rom->size_bytes = 0U;
    ctx->rom->size_aligned = 0U;
    ctx->rom->flash1m_offset = 0xFFFFFFFFU;
    ctx->rom->flash_offset = 0xFFFFFFFFU;
    ctx->rom->sram_offset = 0xFFFFFFFFU;
    ctx->rom->eeprom_offset = 0xFFFFFFFFU;
    ctx->rom->game_code[0] = '\0';
    ctx->rom->maker_code[0] = '\0';
    ctx->rom->path[0] = '\0';


    ctx->diag->last_runtime_irq_sts = 0U;
    ctx->diag->last_physical_keys = 0U;
    ctx->diag->warn_print_count = 0U;
    ctx->diag->warn_suppress_ticks = 0U;
    ctx->diag->warn_last_err_latch = 0U;
    ctx->diag->warn_last_vdma_errs = 0U;
    ctx->diag->stall_last_pc = 0U;
    ctx->diag->stall_last_mem = 0U;
    ctx->diag->stall_last_dma = 0U;
    ctx->diag->stall_last_frame = 0U;
    ctx->diag->stall_same_sample_count = 0U;
    ctx->diag->auto_boot_audit_printed = 0U;
    ctx->diag->auto_stall_audit_printed = 0U;
    ctx->diag->log_input_delta_enable = 0U;
    ctx->diag->log_fbscan_auto_enable = 0U;
    ctx->diag->log_ddr_enable = 0U;
    ctx->diag->reserved0 = 0U;
    ctx->diag->delayed_chain_tick = 0U;
    ctx->diag->delayed_chain_printed = 0U;
    ctx->diag->fbscan_tick = 0U;
    ctx->diag->fbscan_dump_count = 0U;
    ctx->diag->fbscan_last_anomaly_tick = 0U;
    ctx->diag->ddrlog_interval_ticks = PS_APP_DDRLOG_DEFAULT_INTERVAL_TICKS;
    ctx->diag->ddrlog_tick = 0U;
    ctx->diag->ddrlog_last_status1 = 0U;
    ctx->diag->ddrlog_last_pc = 0U;
    ctx->diag->ddrlog_last_mem = 0U;
    ctx->diag->ddrlog_last_dma = 0U;
    ctx->diag->ddrlog_last_err = 0U;
    ctx->diag->ddrlog_last_counts0 = 0U;
    ctx->diag->ddrlog_last_counts1 = 0U;
    ctx->diag->ddrlog_same_sample_count = 0U;
    ctx->diag->pc_guard_enable = (u8)((PS_APP_PC_GUARD_DEFAULT_ENABLE != 0U) ? 1U : 0U);
    ctx->diag->pc_guard_recovery_active = 0U;
    ctx->diag->pc_guard_audio_restore_pending = 0U;
    ctx->diag->pc_guard_reserved0 = 0U;
    ctx->diag->pc_guard_invalid_streak = 0U;
    ctx->diag->pc_guard_cooldown_ticks = 0U;
    ctx->diag->pc_guard_reset_hold_ticks = 0U;
    ctx->diag->pc_guard_recovery_count = 0U;
    ctx->diag->pc_guard_tick = 0U;
    ctx->diag->pc_guard_last_bad_pc = 0U;
    ctx->diag->pc_guard_last_bad_status1 = 0U;
    ctx->diag->pc_guard_last_bad_mem = 0U;
    ctx->diag->pc_guard_last_bad_dma = 0U;
    ctx->diag->pc_guard_last_trigger_tick = 0U;

    ctx->usb_host->enabled = (u8)((PS_APP_USBHOST_ENABLE_DEFAULT != 0U) ? 1U : 0U);
    ctx->usb_host->initialized = 0U;
    ctx->usb_host->irq_connected = 0U;
    ctx->usb_host->device_present = 0U;
    ctx->usb_host->xbox_interface_active = 0U;
    ctx->usb_host->bus_id = 0U;
    ctx->usb_host->interface_number = 0U;
    ctx->usb_host->port_speed = 0U;
    ctx->usb_host->vendor_id = 0U;
    ctx->usb_host->product_id = 0U;
    ctx->usb_host->interface_class = 0U;
    ctx->usb_host->interface_subclass = 0U;
    ctx->usb_host->interface_protocol = 0U;
    ctx->usb_host->ep_in_addr = 0U;
    ctx->usb_host->ep_out_addr = 0U;
    ctx->usb_host->irq_count = 0U;
    ctx->usb_host->event_count = 0U;
    ctx->usb_host->attach_count = 0U;
    ctx->usb_host->detach_count = 0U;
    ctx->usb_host->in_report_count = 0U;
    ctx->usb_host->in_report_error_count = 0U;
    ctx->usb_host->out_report_count = 0U;
    ctx->usb_host->out_report_error_count = 0U;


    ctx->hdmi->initialized = 0U;
    ctx->hdmi->irq_connected = 0U;
    ctx->hdmi->hpd_level = 0U;
    ctx->hdmi->present_enable = 0U;
    ctx->hdmi->hpd_pending = 0U;
    PsAppHdmiEdid_ResetInfo(&ctx->hdmi->edid);
    ctx->hdmi->edid_refresh_pending = 0U;
    ctx->hdmi->blank_frame_pending = 0U;
    ctx->hdmi->preferred_is_640x480p60 = 0U;
    ctx->hdmi->preferred_timing_valid = 0U;
    ctx->hdmi->preferred_vic = 0U;
    ctx->hdmi->vendor_id = 0U;
    ctx->hdmi->product_code = 0U;
    ctx->hdmi->hpd_rise_count = 0U;
    ctx->hdmi->hpd_fall_count = 0U;
    ctx->hdmi->edid_read_ok_count = 0U;
    ctx->hdmi->edid_read_fail_count = 0U;
    ctx->hdmi->last_error = 0U;
    ctx->hdmi->last_service_tick = 0U;
    ctx->hdmi->last_hpd_change_tick = 0U;
    memset(ctx->hdmi->edid_block0, 0, sizeof(ctx->hdmi->edid_block0));

    ctx->ui->mode = (u8)PS_APP_UI_MODE_MENU;
    ctx->ui->selected_index = 0U;
    ctx->ui->game_count = 0U;
    ctx->ui->refresh_requested = 1U;
    ctx->ui->launch_requested = 0U;
    ctx->ui->launch_index = 0U;
    ctx->ui->lt_exit_latched = 0U;
    ctx->ui->board_exit_latched = 0U;
    ctx->ui->lt_hold_ms = 0U;
    ctx->ui->board_exit_hold_ms = 0U;
    ctx->ui->last_buttons = 0U;
    ctx->ui->launch_path[0] = '\0';
    ctx->ui->status_line[0] = '\0';

    ctx->ps_gpio_ready = 0U;
    ctx->ps_btn_last_mask = 0U;
}

#if (PS_APP_AUTOLOAD_DEFAULT_ROM != 0U)
static XStatus PsAppRuntime_AutoloadDefaultRom(PsAppRuntimeContext *ctx) {
    XStatus status;

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 9: default rom path=%s\r\n", PS_APP_DEFAULT_ROM_SD_PATH);
    status = PsAppRuntime_LoadRomFromSd(ctx, PS_APP_DEFAULT_ROM_SD_PATH);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_INFO, "[INIT] 9 info: place a known-good ROM at %s\r\n",
                   PS_APP_DEFAULT_ROM_SD_PATH);
        PsLog_Event("init", PS_LOG_INFO, "[INIT] 9 info: or use 'rom load <path>' from the UART console\r\n");
        PsLog_Event("init", PS_LOG_INFO, "[INIT] 9 info: avoid relying on the previous hardcoded homebrew ROM for bring-up\r\n");
    }

    return status;
}
#endif

XStatus PsAppRuntime_ApplyShadowConfig(PsAppRuntimeContext *ctx) {
    if ((ctx == NULL) || (ctx->config == NULL)) return XST_INVALID_PARAM;
    return PsAppRuntimeCommand_Submit(ctx,
                                      PS_APP_RUNTIME_COMMAND_COMMIT_CONFIG,
                                      NULL,
                                      0U);
}

XStatus PsAppRuntime_InitUart(PsAppRuntimeContext *ctx) {
    XUartPs_Config *cfg;
    XStatus status;

    if (ctx == NULL) {
        return XST_FAILURE;
    }

    cfg = XUartPs_LookupConfig(XPAR_XUARTPS_0_BASEADDR);
    if (cfg == NULL) {
        return XST_FAILURE;
    }

    status = XUartPs_CfgInitialize(ctx->uart, cfg, cfg->BaseAddress);
    if (status != XST_SUCCESS) {
        return status;
    }

    return XUartPs_SetBaudRate(ctx->uart, PS_APP_UART_BAUDRATE);
}

XStatus PsAppRuntime_InitSystem(PsAppRuntimeContext *ctx) {
    XStatus status;

    if (ctx == NULL) {
        return XST_FAILURE;
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 0: context cleared\r\n");
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 1: gba regs bootstrap\r\n");
    PsGbaRegs_Init(ctx->regs, XPAR_ZYNQ_GBA_TOP_0_BASEADDR);
    status = PsGbaRegs_CheckAbi(ctx->regs,
                                GBA_ABI_CAP_MEMORY_LIFECYCLE |
                                GBA_ABI_CAP_ATOMIC_SNAPSHOT |
                                GBA_ABI_CAP_FRAME_BANK_GENERATION |
                                GBA_ABI_CAP_SAVE_DIRTY_GENERATION |
                                GBA_ABI_CAP_CONTRACT_BUILD_ID);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] PS/PL ABI mismatch or required capability missing: %d\r\n", status);
        return status;
    }
    if (PsAppRuntimeCommand_IsReady() == 0U) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] Runtime owner command queue is not initialized\r\n");
        return XST_FAILURE;
    }
    PsAppRuntime_InitDefaults(ctx);
    PsAppRuntimeFeature_InitDefaults(ctx);
    PsAppSave_Reset(ctx->save_ctx);
    PsAppRuntime_ApplyShadowConfig(ctx);
    PsGbaRegs_SetIrqEnable(ctx->regs, ctx->config->irq_enable);
    PsGbaRegs_ClearIrqStatus(ctx->regs, PS_APP_IRQ_MASK_VSYNC | PS_APP_IRQ_MASK_ERROR);
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 1: gba regs done\r\n");

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 2: vdma init\r\n");
    status = PsHdmiVdma_Init(ctx->vdma,
                             XPAR_XAXIVDMA_0_BASEADDR,
                             (UINTPTR)PS_APP_VIDEO_CORE_REG_BASE,
                             (UINTPTR)PS_APP_FB_REGION_BASE_ADDR,
                             PS_APP_FB_FRAME_STORE_BYTES,
                             PS_APP_HDMI_BOOT_WIDTH,
                             PS_APP_HDMI_BOOT_HEIGHT,
                             PS_APP_HDMI_BPP);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] 2 failed: %d\r\n", status);
        return status;
    }

    status = PsAppVideo_InitInterrupts(ctx->video_ctx);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] 2.1 failed: %d\r\n", status);
        return status;
    }

    PsAppDiag_PrintVdmaSnapshot(ctx->diag_ctx, "post-init");
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 2: vdma done\r\n");
    status = PsHdmiVdma_SetAudioMute(ctx->vdma, 1U);
    if (status == XST_SUCCESS) {
        status = PsHdmiVdma_SetHdmiAudioEnabled(ctx->vdma, 0U);
    }
    if (status != XST_SUCCESS) {
        /* V1 默认走原有 codec 路径；失败仅诊断，不能阻止视频和 I2S 启动。 */
        PsLog_Event("init", PS_LOG_WARN, "[INIT] audio HDMI safe-off warning: %d\r\n", status);
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 3: audio codec i2c init\r\n");
    status = PsAudioCodec_Init(ctx->codec,
                               XPAR_XIICPS_0_BASEADDR,
                               SSM2603_I2C_ADDR,
                               100000U);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_WARN, "[INIT] 3 warning: %d (audio disabled)\r\n", status);
        ctx->codec->is_ready = 0U;
    } else {
        PsLog_Event("init", PS_LOG_INFO, "[INIT] 3: audio i2c ready (defer program)\r\n");
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 5: clear boot framebuffers\r\n");
    status = PsAppVideo_RenderBootFrames(ctx->video_ctx);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] 5 failed: %d\r\n", status);
        return status;
    }
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 5: framebuffers ready\r\n");
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 5: trying park frame 0\r\n");
    status = PsAppVideo_RequestFrame(ctx->video_ctx, 0U);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] 5 park failed: %d\r\n", status);
    } else {
        PsLog_Event("init", PS_LOG_INFO, "[INIT] 5 park ok\r\n");
    }
    PsAppVideo_SyncDisplayFrame(ctx->video_ctx);

    if (ctx->codec->is_ready != 0U) {
        PsLog_Event("init", PS_LOG_INFO, "[INIT] 7: audio codec program\r\n");
        status = PsAppRuntime_ProgramAudio(ctx);
        if (status != XST_SUCCESS) {
            PsLog_Event("init", PS_LOG_WARN, "[INIT] 7 warning: %d (audio disabled)\r\n", status);
            ctx->codec->is_ready = 0U;
        } else {
            PsLog_Event("init", PS_LOG_INFO, "[INIT] 7: audio done\r\n");
        }
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8: ps gpio BTN4/BTN5 init\r\n");
    status = PsAppRuntime_InitPsGpio(ctx);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_ERROR, "[INIT] 8 failed: %d\r\n", status);
        return status;
    }
    if (ctx->ps_gpio_ready != 0U) {
        PsAppRuntime_PrintPsButtons(ctx->ps_btn_last_mask);
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8.1: hdmi hpd/ddc init (HPD=GPIO54, DDC=IIC1)\r\n");
    PsAppHdmiLink_SetBootSafe((ctx->ps_btn_last_mask & (PS_APP_BTN4_MASK | PS_APP_BTN5_MASK)) ==
                              (PS_APP_BTN4_MASK | PS_APP_BTN5_MASK));
    status = PsAppHdmiLink_Init(ctx->hdmi_ctx);
    if (status != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_WARN, "[INIT] 8.1 warning: hdmi link init failed: %d (keep fixed 640x480@60)\r\n",
                   status);
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8.2: input map BTN3/2/1/0=left/up/down/right SW3/2/1/0=select(start-mod)/start/b/a SW3+BTN3=L SW3+BTN0=R\r\n");
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8.3: gamepad service init\r\n");
    PsAppInput_Init(ctx->input_ctx);
#if (PS_APP_INPUT_MAP_AB_BY_POSITION != 0U)
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8.3: gba map A<=B(right) B<=A(bottom) deadzone=%d trig=%u\r\n",
               (int)PS_APP_INPUT_LSTICK_DEADZONE,
               (unsigned int)PS_APP_INPUT_TRIGGER_THRESHOLD);
#else
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8.3: gba map A<=A(bottom) B<=B(right) deadzone=%d trig=%u\r\n",
               (int)PS_APP_INPUT_LSTICK_DEADZONE,
               (unsigned int)PS_APP_INPUT_TRIGGER_THRESHOLD);
#endif
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 8.4: usb host init\r\n");
    if (PsAppUsbHost_Init(ctx->usb_host_ctx) != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_WARN, "[INIT] 8.4 warning: usb host unavailable\r\n");
    } else {
        (void)PsAppUsbHost_PrintStatusChecked(ctx->usb_host_ctx);
    }

    PsLog_Event("init", PS_LOG_INFO, "[INIT] 9: startup ui menu mode (autoload disabled)\r\n");
#if (PS_APP_AUTOLOAD_DEFAULT_ROM != 0U)
    if (PsAppRuntime_AutoloadDefaultRom(ctx) != XST_SUCCESS) {
        PsLog_Event("init", PS_LOG_WARN, "[INIT] 9 warning: ROM autoload skipped\r\n");
    }
#else
    PsLog_Event("init", PS_LOG_INFO, "[INIT] 9 info: use UI launcher or 'rom load <path>' to start a game\r\n");
#endif

    return XST_SUCCESS;
}
