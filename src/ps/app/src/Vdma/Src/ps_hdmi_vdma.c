#include "Vdma/Inc/ps_hdmi_vdma.h"

#include "xil_cache.h"
#include "xparameters.h"
#include "ps_log.h"
#include "sleep.h"
#include <string.h>

#include "Common/Inc/ps_project_config.h"

#ifndef PS_APP_FB_FRAME_COUNT
#define PS_APP_FB_FRAME_COUNT 3U
#endif
#ifndef PS_APP_FB_REGION_BYTES
#define PS_APP_FB_REGION_BYTES (PS_APP_FB_FRAME_STORE_BYTES * PS_APP_FB_FRAME_COUNT)
#endif

#define PS_HDMI_VDMA_CFG_NN_SCALER_RESETN  (1U << 3)
#define PS_HDMI_VDMA_CFG_SUBSET_RESETN     (1U << 4)

#if defined(SDT)
#if defined(XPAR_HDMI_VIDEO_CFG_GPIO_BASEADDR)
#define PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(instance) \
    XGpio_Initialize((instance), XPAR_HDMI_VIDEO_CFG_GPIO_BASEADDR)
#elif defined(XPAR_HDMI_VIDEO_CFG_GPIO_0_BASEADDR)
#define PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(instance) \
    XGpio_Initialize((instance), XPAR_HDMI_VIDEO_CFG_GPIO_0_BASEADDR)
#elif defined(XPAR_AXI_GPIO_0_BASEADDR)
#define PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(instance) \
    XGpio_Initialize((instance), XPAR_AXI_GPIO_0_BASEADDR)
#endif
#else
#if defined(XPAR_HDMI_VIDEO_CFG_GPIO_DEVICE_ID)
#define PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(instance) \
    XGpio_Initialize((instance), XPAR_HDMI_VIDEO_CFG_GPIO_DEVICE_ID)
#elif defined(XPAR_HDMI_VIDEO_CFG_GPIO_0_DEVICE_ID)
#define PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(instance) \
    XGpio_Initialize((instance), XPAR_HDMI_VIDEO_CFG_GPIO_0_DEVICE_ID)
#elif defined(XPAR_AXI_GPIO_0_DEVICE_ID)
#define PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(instance) \
    XGpio_Initialize((instance), XPAR_AXI_GPIO_0_DEVICE_ID)
#endif
#endif

static u8 PsHdmiVdma_FrameRangeFitsReservedRegion(UINTPTR frame0_addr,
                                                   u32 frame_stride_bytes,
                                                   u32 frame_count) {
    UINTPTR address_max = (UINTPTR)(~(UINTPTR)0);
    UINTPTR region_base = (UINTPTR)PS_APP_FB_REGION_BASE_ADDR;
    UINTPTR region_bytes = (UINTPTR)PS_APP_FB_REGION_BYTES;
    UINTPTR region_end;
    UINTPTR total_span;

    if ((frame_stride_bytes == 0U) || (frame_count == 0U) ||
        (region_bytes == 0U) || (region_base > (address_max - region_bytes)) ||
        ((UINTPTR)frame_stride_bytes > (address_max / (UINTPTR)frame_count))) {
        return 0U;
    }
    region_end = region_base + region_bytes;
    total_span = (UINTPTR)frame_stride_bytes * (UINTPTR)frame_count;
    if ((frame0_addr < region_base) || (frame0_addr > region_end) ||
        (total_span > (region_end - frame0_addr)) ||
        (frame0_addr > (address_max - total_span))) {
        return 0U;
    }
    return 1U;
}

static XStatus PsHdmiVdma_ValidateFrameIndex(const PsHdmiVdma *ctx, u32 frame_idx) {
    if ((ctx == 0) || (ctx->is_ready == 0U)) {
        return XST_FAILURE;
    }

    if (frame_idx >= ctx->frame_count) {
        return XST_FAILURE;
    }

    return XST_SUCCESS;
}

static XStatus PsHdmiVdma_ValidateGeometry(const PsHdmiVdma *ctx) {
    if (ctx == 0) {
        return XST_FAILURE;
    }
    if ((ctx->width == 0U) || (ctx->height == 0U)) {
        return XST_FAILURE;
    }
    /* 防御式上限，避免异常内存污染把 blit 变成超大循环。 */
    if ((ctx->width > 4096U) || (ctx->height > 2160U)) {
        return XST_FAILURE;
    }
    if ((ctx->frame_count == 0U) || (ctx->frame_count > 8U)) {
        return XST_FAILURE;
    }
    if (ctx->line_stride_bytes == 0U) {
        return XST_FAILURE;
    }
    return XST_SUCCESS;
}

static XStatus PsHdmiVdma_InitVideoSupport(PsHdmiVdma *ctx,
                                           UINTPTR video_core_register_base) {
    VideoOutIo io;
    VideoEdidSelection safe_selection;
    int status;

#ifndef PS_APP_HDMI_VIDEO_CFG_GPIO_INIT
    (void)ctx;
    (void)video_core_register_base;
    PsLog_Event("vdma", PS_LOG_ERROR, "[HDMI] video configuration GPIO hardware ID is missing\r\n");
    return XST_FAILURE;
#else

    status = VideoOutXilinx_Bind(&ctx->video_out, video_core_register_base);
    if (status != 0) {
        return XST_FAILURE;
    }
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    if (VideoOut_GetBuildCapabilities(&io, &ctx->build_capabilities) != 0) {
        PsLog_Event("vdma", PS_LOG_ERROR, "[HDMI] EVIP " VIDEO_OUT_VERSION " build capabilities could not be read\r\n");
        return XST_FAILURE;
    }
    memset(&safe_selection, 0, sizeof(safe_selection));
    safe_selection.vic = 1U;
    safe_selection.profile_index = PS_APP_VIDEO_MODE_VGA480;
    safe_selection.link_protocol = VIDEO_EDID_LINK_DVI;
    if (VideoOut_ConfigureMode(&io, &safe_selection,
            &ctx->build_capabilities, 640U, 480U, VIDEO_OUT_COLOR_RGB,
            0U, 1U, 0U) != 0) {
        PsLog_Event("vdma", PS_LOG_ERROR, "[HDMI] failed to stage disabled DVI-safe 480p state\r\n");
        return XST_FAILURE;
    }
    ctx->selected_mode = safe_selection;
    ctx->selection_valid = 1U;
    ctx->output_mode_id = PS_APP_VIDEO_MODE_VGA480;
    ctx->output_mode_valid = 1U;

    /* XGpio_Initialize takes a BaseAddress in SDT BSPs and a DeviceId in
     * legacy BSPs; select the generated XPAR value according to the BSP ABI. */
    status = PS_APP_HDMI_VIDEO_CFG_GPIO_INIT(&ctx->video_cfg_gpio);
    if (status != XST_SUCCESS) {
        PsLog_Event("vdma", PS_LOG_ERROR, "[HDMI] video configuration GPIO initialization failed\r\n");
        return status;
    }
    XGpio_SetDataDirection(&ctx->video_cfg_gpio, 1U, 0x0U);
    /* Keep the GBA scaler reset until a source mode is selected. The
     * Subset Converter is released so initial UI MM2S can start immediately. */
    ctx->video_cfg_value = PS_HDMI_VDMA_CFG_SUBSET_RESETN;
    XGpio_DiscreteWrite(&ctx->video_cfg_gpio, 1U, ctx->video_cfg_value);
    usleep(10U);

    ctx->video_cfg_gpio_ready = 1U;
    ctx->source_mode = PS_HDMI_VDMA_SOURCE_UI;
    ctx->audio_enabled = 0U;
    ctx->audio_muted = 1U;
    ctx->stream_enabled = 0U;
    return XST_SUCCESS;
#endif
}


static XStatus PsHdmiVdma_StopMm2s(PsHdmiVdma *ctx) {
    u32 retry;

    if ((ctx == NULL) || (ctx->is_ready == 0U)) return XST_INVALID_PARAM;
    XAxiVdma_DmaStop(&ctx->vdma, XAXIVDMA_READ);
    for (retry = 0U; retry < 100000U; ++retry) {
        if (XAxiVdma_IsBusy(&ctx->vdma, XAXIVDMA_READ) == 0U)
            return XST_SUCCESS;
    }
    XAxiVdma_Reset(&ctx->vdma, XAXIVDMA_READ);
    for (retry = 0U; retry < 100000U; ++retry) {
        if (XAxiVdma_ResetNotDone(&ctx->vdma, XAXIVDMA_READ) == 0U)
            return XST_SUCCESS;
    }
    return XST_FAILURE;
}

static XStatus PsHdmiVdma_ConfigureGeometryStopped(PsHdmiVdma *ctx,
                                                    u32 width,
                                                    u32 height) {
    XAxiVdma_DmaSetup setup;
    UINTPTR frame_addrs[3];
    u32 pitch_bytes;
    u32 index;
    XStatus status;

    if ((ctx == NULL) || (ctx->is_ready == 0U) ||
        (ctx->bytes_per_pixel != PS_APP_HDMI_BPP) ||
        (width == 0U) || (height == 0U) ||
        (width > PS_APP_HDMI_WIDTH) || (height > PS_APP_HDMI_HEIGHT) ||
        (width > (0xFFFFFFFFU / PS_APP_HDMI_BPP)))
        return XST_INVALID_PARAM;
    pitch_bytes = width * PS_APP_HDMI_BPP;
    if ((pitch_bytes > ctx->frame_buffer_span_bytes) ||
        (height > (ctx->frame_buffer_span_bytes / pitch_bytes)))
        return XST_INVALID_PARAM;

    for (index = 0U; index < ctx->frame_count; ++index)
        frame_addrs[index] = ctx->frame_addrs[index];
    memset(&setup, 0, sizeof(setup));
    setup.VertSizeInput = height;
    setup.HoriSizeInput = pitch_bytes;
    setup.Stride = pitch_bytes;
    setup.EnableCircularBuf = 1U;
    status = XAxiVdma_DmaConfig(&ctx->vdma, XAXIVDMA_READ, &setup);
    if (status == XST_SUCCESS)
        status = XAxiVdma_DmaSetBufferAddr(&ctx->vdma, XAXIVDMA_READ, frame_addrs);
    if (status != XST_SUCCESS) return status;

    ctx->width = width;
    ctx->height = height;
    ctx->frame_pitch_bytes = pitch_bytes;
    ctx->line_stride_bytes = pitch_bytes;
    ctx->frame_size_bytes = pitch_bytes * height;
    return PsHdmiVdma_FillAllFrames(ctx, 0x00000000U);
}

static XStatus PsHdmiVdma_StartMm2s(PsHdmiVdma *ctx) {
    XStatus status = XAxiVdma_DmaStart(&ctx->vdma, XAXIVDMA_READ);
    if (status == XST_SUCCESS)
        status = XAxiVdma_StartParking(&ctx->vdma, 0, XAXIVDMA_READ);
    return status;
}

static XStatus PsHdmiVdma_SetScalerReset(PsHdmiVdma *ctx, u8 resetn) {
    if ((ctx == NULL) || (ctx->video_cfg_gpio_ready == 0U) || (resetn > 1U))
        return XST_INVALID_PARAM;
    if ((ctx->is_ready != 0U) &&
        (XAxiVdma_IsBusy(&ctx->vdma, XAXIVDMA_READ) != 0U))
        return XST_DEVICE_BUSY;
    if (resetn != 0U) ctx->video_cfg_value |= PS_HDMI_VDMA_CFG_NN_SCALER_RESETN;
    else ctx->video_cfg_value &= ~PS_HDMI_VDMA_CFG_NN_SCALER_RESETN;
    XGpio_DiscreteWrite(&ctx->video_cfg_gpio, 1U, ctx->video_cfg_value);
    usleep(10U);
    return XST_SUCCESS;
}

static XStatus PsHdmiVdma_SetSubsetConverterReset(PsHdmiVdma *ctx, u8 resetn) {
    if ((ctx == NULL) || (ctx->video_cfg_gpio_ready == 0U) || (resetn > 1U))
        return XST_INVALID_PARAM;
    /* The AMD Subset Converter contains an AXI register slice. Stop MM2S
     * before asserting its reset so no in-flight beat crosses source modes. */
    if ((ctx->is_ready != 0U) &&
        (XAxiVdma_IsBusy(&ctx->vdma, XAXIVDMA_READ) != 0U))
        return XST_DEVICE_BUSY;
    if (resetn != 0U) ctx->video_cfg_value |= PS_HDMI_VDMA_CFG_SUBSET_RESETN;
    else ctx->video_cfg_value &= ~PS_HDMI_VDMA_CFG_SUBSET_RESETN;
    XGpio_DiscreteWrite(&ctx->video_cfg_gpio, 1U, ctx->video_cfg_value);
    usleep(10U);
    return XST_SUCCESS;
}

static XStatus PsHdmiVdma_SetVideoConfig(PsHdmiVdma *ctx,
                                         u8 mode_id,
                                         u8 source_mode) {
    if ((ctx == NULL) || (ctx->video_cfg_gpio_ready == 0U) ||
        (mode_id >= PS_APP_VIDEO_MODE_COUNT) ||
        (source_mode > PS_HDMI_VDMA_SOURCE_GAME))
        return XST_INVALID_PARAM;
    ctx->video_cfg_value = (ctx->video_cfg_value &
                            (PS_HDMI_VDMA_CFG_NN_SCALER_RESETN |
                             PS_HDMI_VDMA_CFG_SUBSET_RESETN)) |
                           ((u32)mode_id & 3U) |
                           ((source_mode == PS_HDMI_VDMA_SOURCE_GAME) ? 4U : 0U);
    XGpio_DiscreteWrite(&ctx->video_cfg_gpio, 1U, ctx->video_cfg_value);
    /* The route synchronizes source selection; scaler geometry is selected at SOF. */
    usleep(10U);
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_Init(PsHdmiVdma *ctx,
                        u32 vdma_base_addr,
                        UINTPTR video_core_register_base,
                        UINTPTR frame0_addr,
                        u32 frame_stride_bytes,
                        u32 width,
                        u32 height,
                        u32 bytes_per_pixel) {
    XAxiVdma_Config *cfg;
    XAxiVdma_DmaSetup setup;
    UINTPTR frame_addrs[3];
    u32 pitch_bytes;
    u32 frame_count = PS_APP_FB_FRAME_COUNT;
    u32 index;
    XStatus status;

    if ((ctx == NULL) || (video_core_register_base == 0U) ||
        (frame_stride_bytes == 0U) || (frame_count == 0U) ||
        (frame_count > 3U) ||
        (PsHdmiVdma_FrameRangeFitsReservedRegion(frame0_addr, frame_stride_bytes,
                                                 frame_count) == 0U) ||
        (width == 0U) || (height == 0U) ||
        (width > PS_APP_HDMI_WIDTH) || (height > PS_APP_HDMI_HEIGHT) ||
        (bytes_per_pixel != PS_APP_HDMI_BPP) ||
        (width > (0xFFFFFFFFU / bytes_per_pixel)) ||
        ((width * bytes_per_pixel) > frame_stride_bytes) ||
        ((height * width * bytes_per_pixel) > frame_stride_bytes))
        return XST_FAILURE;

    memset(ctx, 0, sizeof(*ctx));
    pitch_bytes = width * bytes_per_pixel;
    cfg = XAxiVdma_LookupConfig(vdma_base_addr);
    if (cfg == NULL) return XST_FAILURE;
    status = XAxiVdma_CfgInitialize(&ctx->vdma, cfg, cfg->BaseAddress);
    if (status != XST_SUCCESS || cfg->HasMm2S == 0U) return XST_FAILURE;

    ctx->width = width;
    ctx->height = height;
    ctx->bytes_per_pixel = bytes_per_pixel;
    ctx->frame_buffer_span_bytes = frame_stride_bytes;
    ctx->frame_pitch_bytes = pitch_bytes;
    ctx->line_stride_bytes = pitch_bytes;
    ctx->frame_size_bytes = pitch_bytes * height;
    ctx->frame_count = frame_count;
    ctx->frame_addrs[0] = frame0_addr;
    ctx->frame_addrs[1] = frame0_addr + frame_stride_bytes;
    ctx->frame_addrs[2] = frame0_addr + (2U * frame_stride_bytes);

    status = PsHdmiVdma_InitVideoSupport(ctx, video_core_register_base);
    if (status != XST_SUCCESS) return status;

    for (index = 0U; index < frame_count; ++index)
        frame_addrs[index] = ctx->frame_addrs[index];
    memset(&setup, 0, sizeof(setup));
    setup.VertSizeInput = height;
    setup.HoriSizeInput = pitch_bytes;
    setup.Stride = pitch_bytes;
    setup.EnableCircularBuf = 1U;
    status = XAxiVdma_DmaConfig(&ctx->vdma, XAXIVDMA_READ, &setup);
    if (status == XST_SUCCESS)
        status = XAxiVdma_DmaSetBufferAddr(&ctx->vdma, XAXIVDMA_READ, frame_addrs);
    if (status != XST_SUCCESS) return status;

    ctx->is_ready = 1U;
    status = PsHdmiVdma_FillAllFrames(ctx, 0x00000000U);
    if (status == XST_SUCCESS) status = PsHdmiVdma_StartMm2s(ctx);
    if (status != XST_SUCCESS) {
        (void)XAxiVdma_DmaStop(&ctx->vdma, XAXIVDMA_READ);
        ctx->is_ready = 0U;
        return status;
    }
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_ApplyOutputMode(PsHdmiVdma *ctx,
                                   const PsAppVideoModeProfile *profile,
                                   const VideoEdidSelection *selection) {
    VideoOutIo io;
    u32 source_width;
    u32 source_height;
    u8 audio_enable;
    XStatus status;

    if ((ctx == NULL) || (profile == NULL) || (selection == NULL) ||
        (ctx->is_ready == 0U) || (selection->vic != profile->vic))
        return XST_INVALID_PARAM;
    source_width = profile->output_width;
    source_height = profile->output_height;
    if (ctx->source_mode == PS_HDMI_VDMA_SOURCE_GAME) {
        source_width = PS_APP_GBA_FRAME_WIDTH;
        source_height = PS_APP_GBA_FRAME_HEIGHT;
    }

    status = PsHdmiVdma_StopMm2s(ctx);
    if (status != XST_SUCCESS) return status;
    status = PsHdmiVdma_SetScalerReset(ctx, 0U);
    if (status == XST_SUCCESS) status = PsHdmiVdma_SetSubsetConverterReset(ctx, 0U);
    if (status != XST_SUCCESS) return status;
    status = PsHdmiVdma_ConfigureGeometryStopped(ctx, source_width, source_height);
    if (status != XST_SUCCESS) return status;
    status = PsHdmiVdma_SetVideoConfig(ctx, profile->mode_id, ctx->source_mode);
    if (status != XST_SUCCESS) return status;

    audio_enable = (u8)((ctx->audio_enabled != 0U) &&
                        (selection->link_protocol == VIDEO_EDID_LINK_HDMI) &&
                        (ctx->build_capabilities.hdmi_audio_enabled != 0U) &&
                        (selection->lpcm_channels_by_rate_size[2][2] >= 2U));
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    if (VideoOut_ConfigureMode(&io, selection, &ctx->build_capabilities,
            (u16)profile->output_width, (u16)profile->output_height,
            VIDEO_OUT_COLOR_RGB, audio_enable, ctx->audio_muted, 1U) != 0)
        return XST_FAILURE;

    if (VideoOut_SetAudioStream(&io, selection, VIDEO_AUDIO_FIXED, 2U, 0U,
            !audio_enable ? VIDEO_AUDIO_DISABLE :
            (ctx->audio_muted ? VIDEO_AUDIO_MUTE : VIDEO_AUDIO_RUN)) != 0)
        goto commit_fail;
    status = PsHdmiVdma_SetSubsetConverterReset(ctx, 1U);
    if (status != XST_SUCCESS) goto commit_fail;
    if (ctx->source_mode == PS_HDMI_VDMA_SOURCE_GAME) {
        status = PsHdmiVdma_SetScalerReset(ctx, 1U);
        if (status != XST_SUCCESS) goto commit_fail;
    }
    status = PsHdmiVdma_StartMm2s(ctx);
    if (status != XST_SUCCESS) goto commit_fail;

    ctx->selected_mode = *selection;
    ctx->selection_valid = 1U;
    ctx->output_mode_id = profile->mode_id;
    ctx->output_mode_valid = 1U;
    ctx->stream_enabled = 1U;
    return XST_SUCCESS;

commit_fail:
    /* The EVIP enable/commit was already written. Keep the stream quiet and
     * clear that request if either reset release or MM2S restart fails. */
    (void)PsHdmiVdma_StopMm2s(ctx);
    (void)PsHdmiVdma_SetSubsetConverterReset(ctx, 0U);
    (void)PsHdmiVdma_SetScalerReset(ctx, 0U);
    (void)VideoOut_Disconnect(&io);
    ctx->stream_enabled = 0U;
    return status;
}

XStatus PsHdmiVdma_SetSourceMode(PsHdmiVdma *ctx, u8 source_mode) {
    PsAppVideoModeProfile profile;
    u32 source_width;
    u32 source_height;
    XStatus status;

    if ((ctx == NULL) || (ctx->is_ready == 0U) ||
        (source_mode > PS_HDMI_VDMA_SOURCE_GAME) ||
        (ctx->output_mode_valid == 0U))
        return XST_INVALID_PARAM;
    if (ctx->source_mode == source_mode) return XST_SUCCESS;
    if (PsAppVideoMode_ComputeNative(ctx->output_mode_id, &profile) !=
        PS_APP_VIDEO_MODE_OK)
        return XST_FAILURE;

    source_width = profile.output_width;
    source_height = profile.output_height;
    if (source_mode == PS_HDMI_VDMA_SOURCE_GAME) {
        source_width = PS_APP_GBA_FRAME_WIDTH;
        source_height = PS_APP_GBA_FRAME_HEIGHT;
        if (PsAppVideoMode_Compute(ctx->output_mode_id,
                (u16)source_width, (u16)source_height, &profile) !=
            PS_APP_VIDEO_MODE_OK)
            return XST_FAILURE;
    }

    status = PsHdmiVdma_StopMm2s(ctx);
    if (status == XST_SUCCESS) status = PsHdmiVdma_SetScalerReset(ctx, 0U);
    if (status == XST_SUCCESS) status = PsHdmiVdma_SetSubsetConverterReset(ctx, 0U);
    if (status == XST_SUCCESS)
        status = PsHdmiVdma_ConfigureGeometryStopped(ctx, source_width, source_height);
    if (status == XST_SUCCESS)
        status = PsHdmiVdma_SetVideoConfig(ctx, ctx->output_mode_id, source_mode);
    if (status == XST_SUCCESS)
        status = PsHdmiVdma_SetSubsetConverterReset(ctx, 1U);
    if ((status == XST_SUCCESS) && (source_mode == PS_HDMI_VDMA_SOURCE_GAME))
        status = PsHdmiVdma_SetScalerReset(ctx, 1U);
    if (status == XST_SUCCESS) status = PsHdmiVdma_StartMm2s(ctx);
    if (status == XST_SUCCESS) ctx->source_mode = source_mode;
    else {
        (void)PsHdmiVdma_StopMm2s(ctx);
        (void)PsHdmiVdma_SetSubsetConverterReset(ctx, 0U);
        (void)PsHdmiVdma_SetScalerReset(ctx, 0U);
    }
    return status;
}

XStatus PsHdmiVdma_ReadOutputModeStatus(PsHdmiVdma *ctx,
                                        PsAppVideoModeStatus *status) {
    VideoOutIo video_io;

    if ((ctx == NULL) || (ctx->is_ready == 0U) || (status == NULL)) {
        return XST_FAILURE;
    }
    video_io = VideoOutXilinx_GetIo(&ctx->video_out);
    return VideoOut_GetStatus(&video_io, status) == 0 ? XST_SUCCESS : XST_FAILURE;
}

XStatus PsHdmiVdma_GetBuildCapabilities(PsHdmiVdma *ctx,
                                        VideoOutBuildCapabilities *capabilities) {
    if ((ctx == NULL) || (ctx->is_ready == 0U) || (capabilities == NULL))
        return XST_INVALID_PARAM;
    *capabilities = ctx->build_capabilities;
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_Disconnect(PsHdmiVdma *ctx) {
    VideoOutIo io;
    if ((ctx == NULL) || (ctx->is_ready == 0U)) return XST_FAILURE;
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    if (VideoOut_Disconnect(&io) != 0) return XST_FAILURE;
    ctx->stream_enabled = 0U;
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_ForceDviSafe(PsHdmiVdma *ctx) {
    VideoOutIo io;
    if ((ctx == NULL) || (ctx->is_ready == 0U)) return XST_FAILURE;
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    return (VideoOut_ForceDviSafe(&io) == 0) ? XST_SUCCESS : XST_FAILURE;
}

XStatus PsHdmiVdma_Park(PsHdmiVdma *ctx, u32 frame_idx) {
    XStatus status;

    status = PsHdmiVdma_ValidateFrameIndex(ctx, frame_idx);
    if (status != XST_SUCCESS) {
        return status;
    }

    /* Park 仅切换当前显示帧，不会改变初始化时的 continuous/circular 策略。 */
    return XAxiVdma_StartParking(&ctx->vdma, (int)frame_idx, XAXIVDMA_READ);
}

XStatus PsHdmiVdma_SetHdmiAudioEnabled(PsHdmiVdma *ctx, u8 enabled) {
    VideoOutIo io;
    PsAppVideoModeProfile profile;
    if ((ctx == 0) || (ctx->is_ready == 0U) || (enabled > 1U)) {
        return XST_FAILURE;
    }
    if ((enabled != 0U) && (ctx->build_capabilities.hdmi_audio_enabled == 0U))
        return XST_FAILURE;
    if ((ctx->output_mode_valid == 0U) || (ctx->selection_valid == 0U)) {
        ctx->audio_enabled = enabled;
        return XST_SUCCESS;
    }
    if ((enabled != 0U) &&
        (ctx->selected_mode.link_protocol != VIDEO_EDID_LINK_HDMI ||
         ctx->selected_mode.lpcm_channels_by_rate_size[2][2] < 2U)) {
        if (ctx->stream_enabled == 0U) {
            /* Preserve a pre-EDID HDMI-audio preference for the next Sink mode commit. */
            ctx->audio_enabled = enabled;
            return XST_SUCCESS;
        }
        return XST_FAILURE;
    }
    if (PsAppVideoMode_ComputeNative(ctx->output_mode_id, &profile) !=
        PS_APP_VIDEO_MODE_OK) return XST_FAILURE;
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    if (VideoOut_ConfigureMode(&io, &ctx->selected_mode,
            &ctx->build_capabilities, profile.output_width, profile.output_height,
            VIDEO_OUT_COLOR_RGB, enabled, ctx->audio_muted,
            ctx->stream_enabled) != 0)
        return XST_FAILURE;
    if (VideoOut_SetAudioStream(&io, &ctx->selected_mode, VIDEO_AUDIO_FIXED, 2U, 0U,
            !enabled ? VIDEO_AUDIO_DISABLE :
            (ctx->audio_muted ? VIDEO_AUDIO_MUTE : VIDEO_AUDIO_RUN)) != 0)
        return XST_FAILURE;
    ctx->audio_enabled = enabled;
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_SetAudioMute(PsHdmiVdma *ctx, u8 mute) {
    VideoOutIo io;
    if ((ctx == 0) || (ctx->is_ready == 0U) || (mute > 1U)) {
        return XST_FAILURE;
    }
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    if (ctx->audio_enabled && ctx->output_mode_valid && ctx->selection_valid &&
        VideoOut_SetAudioStream(&io, &ctx->selected_mode, VIDEO_AUDIO_FIXED, 2U, 0U,
            mute ? VIDEO_AUDIO_MUTE : VIDEO_AUDIO_RUN) != 0) return XST_FAILURE;
    if (VideoOut_SetAudioMute(&io, mute) != 0) return XST_FAILURE;
    ctx->audio_muted = mute;
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_SetAudioGainQ15(PsHdmiVdma *ctx, u16 gain_q15) {
    VideoOutIo io;
    if ((ctx == 0) || (ctx->is_ready == 0U) || (gain_q15 > 32768U)) {
        return XST_FAILURE;
    }
    io = VideoOutXilinx_GetIo(&ctx->video_out);
    return (VideoOut_SetAudioGainQ15(&io, gain_q15) == 0) ?
           XST_SUCCESS : XST_FAILURE;
}

XStatus PsHdmiVdma_EnableCircular(PsHdmiVdma *ctx) {
    if ((ctx == 0) || (ctx->is_ready == 0U)) {
        return XST_FAILURE;
    }

    /* 退出 park 后恢复 circular mode，让 VDMA 在 frame store 间持续运行。 */
    XAxiVdma_StopParking(&ctx->vdma, XAXIVDMA_READ);
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_FillFrame(PsHdmiVdma *ctx, u32 frame_idx, u32 color_xrgb8888) {
    u32 y;
    u32 x;
    u32 stride_pixels;
    u32 *fb32;
    XStatus status;

    status = PsHdmiVdma_ValidateFrameIndex(ctx, frame_idx);
    if (status != XST_SUCCESS) {
        return status;
    }
    status = PsHdmiVdma_ValidateGeometry(ctx);
    if (status != XST_SUCCESS) {
        PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] fill frame rejected: bad geometry w=%u h=%u stride=%u count=%u\r\n",
                   (unsigned int)ctx->width,
                   (unsigned int)ctx->height,
                   (unsigned int)ctx->line_stride_bytes,
                   (unsigned int)ctx->frame_count);
        return XST_FAILURE;
    }

    fb32 = (u32 *)ctx->frame_addrs[frame_idx];
    if ((ctx->bytes_per_pixel != 4U) || ((ctx->line_stride_bytes & 3U) != 0U)) {
        return XST_FAILURE;
    }
    stride_pixels = ctx->line_stride_bytes / sizeof(u32);
    for (y = 0U; y < ctx->height; ++y) {
        u32 *line = &fb32[y * stride_pixels];
        for (x = 0U; x < ctx->width; ++x) {
            line[x] = color_xrgb8888;
        }
    }

    Xil_DCacheFlushRange((INTPTR)ctx->frame_addrs[frame_idx], (INTPTR)ctx->frame_size_bytes);
    return XST_SUCCESS;
}

XStatus PsHdmiVdma_FillAllFrames(PsHdmiVdma *ctx, u32 color_xrgb8888) {
    u32 idx;
    XStatus status;

    if ((ctx == 0) || (ctx->is_ready == 0U)) {
        return XST_FAILURE;
    }
    if (PsHdmiVdma_ValidateGeometry(ctx) != XST_SUCCESS) {
        PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] fill all rejected: bad geometry w=%u h=%u stride=%u count=%u\r\n",
                   (unsigned int)ctx->width,
                   (unsigned int)ctx->height,
                   (unsigned int)ctx->line_stride_bytes,
                   (unsigned int)ctx->frame_count);
        return XST_FAILURE;
    }

    for (idx = 0U; idx < ctx->frame_count; ++idx) {
        status = PsHdmiVdma_FillFrame(ctx, idx, color_xrgb8888);
        if (status != XST_SUCCESS) {
            return status;
        }
    }

    return XST_SUCCESS;
}
