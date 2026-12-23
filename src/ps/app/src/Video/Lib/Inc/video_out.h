#ifndef VIDEO_OUT_H
#define VIDEO_OUT_H

#include "video_edid.h"

#include <stdint.h>

#define VIDEO_OUT_VERSION "3.0.0"

#define VIDEO_OUT_MODE_VIC_1_MASK  (1U << 0)
#define VIDEO_OUT_MODE_VIC_4_MASK  (1U << 1)
#define VIDEO_OUT_MODE_VIC_34_MASK (1U << 2)
#define VIDEO_OUT_MODE_VIC_16_MASK (1U << 3)
#define VIDEO_OUT_MODE_VIC_2_MASK  (1U << 4)
#define VIDEO_OUT_MODE_VIC_3_MASK  (1U << 5)
#define VIDEO_OUT_MODE_VIC_17_MASK (1U << 6)
#define VIDEO_OUT_MODE_VIC_18_MASK (1U << 7)
#define VIDEO_OUT_MODE_VIC_19_MASK (1U << 8)
#define VIDEO_OUT_MODE_COUNT 9U
#define VIDEO_OUT_SUPPORTED_MODE_MASK 0x1ffU
#define VIDEO_OUT_EDID_RETRY_LIMIT 3U

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    VIDEO_OUT_MODE_VGA = 0,
    VIDEO_OUT_MODE_720P60 = 1,
    VIDEO_OUT_MODE_1080P30 = 2,
    VIDEO_OUT_MODE_1080P60 = 3,
    VIDEO_OUT_MODE_480P_4_3 = 4,
    VIDEO_OUT_MODE_480P_16_9 = 5,
    VIDEO_OUT_MODE_576P_4_3 = 6,
    VIDEO_OUT_MODE_576P_16_9 = 7,
    VIDEO_OUT_MODE_720P50 = 8
} VideoOutMode;

typedef enum {
    VIDEO_OUT_LINK_DVI = VIDEO_EDID_LINK_DVI,
    VIDEO_OUT_LINK_HDMI = VIDEO_EDID_LINK_HDMI
} VideoOutLinkMode;

typedef enum {
    VIDEO_OUT_COLOR_RGB = 0,
    VIDEO_OUT_COLOR_YCBCR444 = 1
} VideoOutColorMode;

typedef enum {
    VIDEO_OUT_POLICY_ERROR = -1,
    VIDEO_OUT_POLICY_DISCONNECTED = 0,
    VIDEO_OUT_POLICY_RETRYING = 1,
    VIDEO_OUT_POLICY_READY = 2,
    VIDEO_OUT_POLICY_DVI_FALLBACK = 3,
    VIDEO_OUT_POLICY_NO_COMMON_MODE = 4
} VideoOutPolicyStatus;

typedef struct {
    uint16_t output_mode_mask; /* Bit order is VIC 1, 4, 34, 16, 2, 3, 17, 18, 19; VIC 1 is required. */
    uint8_t dvi_only;
    uint8_t hdmi_audio_enabled;
    uint32_t max_tmds_clock_khz;
    uint8_t lpcm_max_channels;
    uint8_t lpcm_sample_rates;
    uint8_t lpcm_sample_sizes;
} VideoOutBuildCapabilities;

typedef struct {
    uint32_t (*read_reg)(void *context, uint32_t offset);
    void (*write_reg)(void *context, uint32_t offset, uint32_t value);
    void *context;
} VideoOutIo;

typedef struct {
    uint32_t frame_count;
    uint32_t frame_error_flags;
    uint32_t active_mode;
    uint8_t enabled;
    uint8_t mode_busy;
    uint8_t mode_error;
    uint8_t config_ready;
    uint16_t output_mode_mask;
    uint8_t dvi_only;
    uint8_t hdmi_link_mode;
    uint8_t hdmi_audio_capable;
    uint8_t hdmi_audio_enabled;
    uint8_t audio_muted;
    uint32_t audio_sample_rate_hz;
    uint8_t hdmi_diag_status;
    uint8_t phy_errors;
} VideoOutStatus;

typedef struct {
    uint8_t hpd_was_high;
    uint8_t retry_count;
    uint8_t fallback_active;
    VideoEdidStatus last_edid_status;
} VideoOutConnection;

/*
 * Input dimensions must exactly match the selected output mode. The consumer
 * configures its source adapter/VPSS first, then calls this function to commit
 * the output VIC and DVI/HDMI link settings atomically.
 */
int VideoOut_ConfigureMode(const VideoOutIo *io,
                           const VideoEdidSelection *selection,
                           const VideoOutBuildCapabilities *capabilities,
                           uint16_t input_width,
                           uint16_t input_height,
                           VideoOutColorMode color_mode,
                           uint8_t hdmi_audio_enabled,
                           uint8_t audio_muted,
                           uint8_t enable);
int VideoOut_GetBuildCapabilities(const VideoOutIo *io,
                                 VideoOutBuildCapabilities *capabilities);

/* Select from the intersection of valid EDID timings and the XGUI build mask. */
/* On success profile_index is the hardware VideoOutMode ID even for sparse masks. */
VideoEdidStatus VideoOut_SelectEdidMode(
    const VideoEdidSinkCaps *sink,
    const VideoEdidTxCaps *transmitter,
    const VideoOutBuildCapabilities *capabilities,
    VideoEdidSelection *selection);

/*
 * One policy step per application iteration. HPD low disables the stream and
 * clears connection state. With HPD high, invalid EDID/DDC is retried three
 * times before returning a VIC 1 DVI-safe fallback selection. A valid EDID
 * with no common mode is reported separately and never triggers fallback.
 * The caller must reconfigure its upstream scaler to the returned dimensions
 * before calling VideoOut_ConfigureMode().
 */
VideoOutPolicyStatus VideoOut_UpdateConnection(
    const VideoOutIo *io,
    uint8_t hpd_high,
    const VideoEdidReader *reader,
    const VideoEdidTxCaps *transmitter,
    const VideoOutBuildCapabilities *capabilities,
    VideoOutConnection *connection,
    VideoEdidSelection *selection);

void VideoOut_ConnectionInit(VideoOutConnection *connection);
int VideoOut_ForceDviSafe(const VideoOutIo *io);
int VideoOut_Disconnect(const VideoOutIo *io);
int VideoOut_Start(const VideoOutIo *io);
int VideoOut_Stop(const VideoOutIo *io);
int VideoOut_GetStatus(const VideoOutIo *io, VideoOutStatus *status);
int VideoOut_SetAudioMute(const VideoOutIo *io, uint8_t muted);
/* Narrow the audio blocks of an unmodified EVIP RX EDID template.
 * This does not negotiate the upstream video formats. */
int VideoOut_BridgeAudioEdid(uint8_t edid[256], const VideoEdidSelection *selection);
typedef enum { VIDEO_AUDIO_FIXED, VIDEO_AUDIO_MANUAL, VIDEO_AUDIO_AUTO } VideoAudioPolicy;
typedef enum { VIDEO_AUDIO_RUN, VIDEO_AUDIO_MUTE, VIDEO_AUDIO_PAUSE,
               VIDEO_AUDIO_STOP, VIDEO_AUDIO_DISABLE } VideoAudioCommand;
/* rate_index follows the CTA SAD bit order. Pass the negotiated EDID
 * selection. STOP and DISABLE also work after unplug with selection=NULL. */
int VideoOut_SetAudioStream(const VideoOutIo *io, const VideoEdidSelection *selection,
                            VideoAudioPolicy policy, unsigned rate_index,
                            unsigned local_clock, VideoAudioCommand command);
int VideoOut_SetAudioGainQ15(const VideoOutIo *io, uint32_t gain_q15);

#ifdef __cplusplus
}
#endif
#endif
