#include "Video/Inc/ps_app_video_mode_logic.h"

#include <stddef.h>

#define VIDEO_OUT_MAX_ACTIVE_DIMENSION 2047U
#define VIDEO_OUT_GBA_WIDTH 240U
#define VIDEO_OUT_GBA_HEIGHT 160U

u8 PsAppVideoMode_OutputMatches(const VideoOutStatus *status, u8 mode,
                                VideoEdidLinkProtocol protocol, u8 streaming) {
    /* The mode index survives disconnect and is VGA even before first enable. */
    return status && streaming && status->enabled && status->config_ready &&
           mode < PS_APP_VIDEO_MODE_COUNT && status->active_mode == mode &&
           (protocol == VIDEO_EDID_LINK_HDMI || protocol == VIDEO_EDID_LINK_DVI) &&
           status->hdmi_link_mode == (protocol == VIDEO_EDID_LINK_HDMI) &&
           !status->mode_busy && !status->mode_error;
}

static const struct {
    u16 width;
    u16 height;
    u32 pixel_clock_khz;
    u8 vic;
} modes[PS_APP_VIDEO_MODE_COUNT] = {
#define GBA_VIDEO_MODE(name, w, h, hz, khz, mode_vic) {w, h, khz, mode_vic},
#include "Video/Inc/video_modes.def"
#undef GBA_VIDEO_MODE
};

static int PsAppVideoMode_SetOutputSize(u8 mode_id, u16 *width, u16 *height,
                                        u8 *vic) {
    if (mode_id >= PS_APP_VIDEO_MODE_COUNT || width == NULL ||
        height == NULL || vic == NULL) {
        return PS_APP_VIDEO_MODE_ERR_ARGUMENT;
    }
    *width = modes[mode_id].width;
    *height = modes[mode_id].height;
    *vic = modes[mode_id].vic;
    return PS_APP_VIDEO_MODE_OK;
}

static u8 PsAppVideoMode_IsSupportedInput(u16 width, u16 height) {
    u8 mode;
    if ((width == VIDEO_OUT_GBA_WIDTH) && (height == VIDEO_OUT_GBA_HEIGHT))
        return 1U;
    for (mode = 0U; mode < (u8)PS_APP_VIDEO_MODE_COUNT; ++mode) {
        if ((width == modes[mode].width) && (height == modes[mode].height))
            return 1U;
    }
    return 0U;
}

static void PsAppVideoMode_SetTxCaps(const VideoOutBuildCapabilities *build,
                                     VideoEdidTxCaps *tx) {
    if (build == NULL || tx == NULL) return;
    *tx = (VideoEdidTxCaps){0};
    tx->supports_hdmi = (build->dvi_only == 0U) ? 1U : 0U;
    tx->supports_dvi = 1U;
    tx->max_tmds_clock_khz = build->max_tmds_clock_khz;
    tx->hdmi_audio_enabled = build->hdmi_audio_enabled;
    tx->lpcm_max_channels = build->lpcm_max_channels;
    tx->lpcm_sample_rates = build->lpcm_sample_rates;
    tx->lpcm_sample_sizes = build->lpcm_sample_sizes;
}

u8 PsAppVideoMode_SelectSink(const PsAppHdmiEdidInfo *edid,
                             const VideoOutBuildCapabilities *capabilities,
                             VideoEdidSelection *selection) {
    static const u8 order[] = {
        PS_APP_VIDEO_MODE_1080P60, PS_APP_VIDEO_MODE_720P60,
        PS_APP_VIDEO_MODE_1080P30, PS_APP_VIDEO_MODE_VGA480
    };
    for (size_t i = 0; i < sizeof(order) / sizeof(order[0]); ++i) {
        if (PsAppVideoMode_SelectMode(edid, capabilities, order[i], selection))
            return 1U;
    }
    return 0U;
}

u8 PsAppVideoMode_SelectMode(const PsAppHdmiEdidInfo *edid,
                             const VideoOutBuildCapabilities *capabilities,
                             u8 mode,
                             VideoEdidSelection *selection) {
    VideoOutBuildCapabilities selected_caps;
    u8 mode_bit;
    VideoEdidTxCaps tx;
    if (edid == NULL || !edid->base_valid || capabilities == NULL ||
        !(capabilities->output_mode_mask & VIDEO_OUT_MODE_VIC_1_MASK) ||
        selection == NULL ||
        mode >= PS_APP_VIDEO_MODE_COUNT) {
        return 0U;
    }
    mode_bit = (u8)(1U << mode);
    if ((capabilities->output_mode_mask & mode_bit) == 0U) return 0U;
    selected_caps = *capabilities;
    selected_caps.output_mode_mask = (u8)(VIDEO_OUT_MODE_VIC_1_MASK | mode_bit);
    PsAppVideoMode_SetTxCaps(&selected_caps, &tx);
    if (VideoOut_SelectEdidMode(edid, &tx, &selected_caps, selection) !=
        VIDEO_EDID_STATUS_OK || selection->vic != modes[mode].vic)
        return 0U;
    return (selection->profile_index == mode) ? 1U : 0U;
}

u8 PsAppVideoMode_SinkSupports(const PsAppHdmiEdidInfo *edid,
                               const VideoOutBuildCapabilities *capabilities,
                               u8 mode) {
    VideoEdidSelection selection;
    return PsAppVideoMode_SelectMode(edid, capabilities, mode, &selection);
}

u8 PsAppVideoMode_Preferred(const PsAppHdmiEdidInfo *edid,
                            const VideoOutBuildCapabilities *capabilities) {
    VideoEdidSelection selection;
    return PsAppVideoMode_SelectSink(edid, capabilities, &selection) != 0U ?
           (u8)selection.profile_index : (u8)PS_APP_VIDEO_MODE_COUNT;
}

int PsAppVideoMode_Select(const PsAppHdmiEdidInfo *edid, u16 source_width,
                          u16 source_height, PsAppVideoModeProfile *profile) {
    const VideoOutBuildCapabilities capabilities = {
        .output_mode_mask = PS_APP_VIDEO_CANVAS_MASK,
        .dvi_only = 0U,
        .hdmi_audio_enabled = 1U,
        .max_tmds_clock_khz = 165000U,
        .lpcm_max_channels = 2U,
        .lpcm_sample_rates = (u8)PS_APP_EDID_RATE_48000,
        .lpcm_sample_sizes = (u8)PS_APP_EDID_SAMPLE_SIZE_24
    };
    u8 mode = PsAppVideoMode_Preferred(edid, &capabilities);
    return PsAppVideoMode_Compute(mode, source_width, source_height, profile);
}

int PsAppVideoMode_Compute(u8 mode_id, u16 source_width, u16 source_height,
                           PsAppVideoModeProfile *profile) {
    u32 lhs;
    u32 rhs;
    u32 active_width;
    u32 active_height;
    int result;

    if (profile == NULL || source_width == 0U || source_height == 0U ||
        PsAppVideoMode_IsSupportedInput(source_width, source_height) == 0U) {
        return PS_APP_VIDEO_MODE_ERR_ARGUMENT;
    }
    profile->mode_id = mode_id;
    result = PsAppVideoMode_SetOutputSize(mode_id, &profile->output_width,
                                          &profile->output_height, &profile->vic);
    if (result != PS_APP_VIDEO_MODE_OK) return result;

    if (source_width == VIDEO_OUT_GBA_WIDTH && source_height == VIDEO_OUT_GBA_HEIGHT) {
        u32 horizontal_scale = profile->output_width / source_width;
        u32 vertical_scale = profile->output_height / source_height;
        u32 integer_scale = (horizontal_scale < vertical_scale) ?
                            horizontal_scale : vertical_scale;
        if (integer_scale == 0U) return PS_APP_VIDEO_MODE_ERR_ARGUMENT;
        active_width = (u32)source_width * integer_scale;
        active_height = (u32)source_height * integer_scale;
    } else {
        lhs = (u32)source_width * profile->output_height;
        rhs = (u32)source_height * profile->output_width;
        if (lhs <= rhs) {
            active_height = profile->output_height;
            active_width = (u32)source_width * active_height / source_height;
        } else {
            active_width = profile->output_width;
            active_height = (u32)source_height * active_width / source_width;
        }
    }

    if (active_width == 0U || active_height == 0U ||
        active_width > VIDEO_OUT_MAX_ACTIVE_DIMENSION ||
        active_height > VIDEO_OUT_MAX_ACTIVE_DIMENSION ||
        active_width > profile->output_width ||
        active_height > profile->output_height) {
        return PS_APP_VIDEO_MODE_ERR_ARGUMENT;
    }
    profile->active_width = (u16)active_width;
    profile->active_height = (u16)active_height;
    profile->x_offset = (u16)(((u32)profile->output_width - active_width) / 2U);
    profile->y_offset = (u16)(((u32)profile->output_height - active_height) / 2U);
    return PS_APP_VIDEO_MODE_OK;
}

int PsAppVideoMode_ComputeNative(u8 mode, PsAppVideoModeProfile *profile) {
    if (mode >= PS_APP_VIDEO_MODE_COUNT) return PS_APP_VIDEO_MODE_ERR_ARGUMENT;
    return PsAppVideoMode_Compute(mode, modes[mode].width, modes[mode].height,
                                  profile);
}
