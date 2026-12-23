#include "video_out.h"

#include <string.h>

#define REG_CONTROL       0x00U
#define REG_INPUT_SIZE    0x04U
#define REG_STATUS        0x08U
#define REG_FRAME_COUNT   0x0cU
#define REG_ERRORS        0x10U
#define REG_AUDIO_GAIN_Q15 0x14U
#define REG_AUDIO_STATUS  0x18U

#define CTRL_ENABLE       (1U << 0)
#define CTRL_MODE_SHIFT   9U
#define CTRL_HDMI_LINK    (1U << 3)
#define CTRL_YCBCR        (1U << 4)
#define CTRL_HDMI_AUDIO   (1U << 5)
#define CTRL_AUDIO_MUTE   (1U << 6)
#define CTRL_COMMIT       (1U << 7)
#define CTRL_CLEAR_ERRORS (1U << 8)

#define STATUS_ENABLED       (1U << 0)
#define STATUS_MODE_BUSY    (1U << 1)
#define STATUS_MODE_ERROR   (1U << 2)
#define STATUS_ACTIVE_SHIFT 25U
#define STATUS_CONFIG_READY (1U << 5)
#define REG_SUPPORTED_VICS 0x1cU
#define STATUS_DVI_ONLY     (1U << 10)
#define STATUS_HDMI_LINK    (1U << 11)
#define STATUS_HDMI_AUDIO_CAPABLE (1U << 21)
#define STATUS_AUDIO_RATE_SHIFT 22U
#define STATUS_HDMI_DIAG_SHIFT 13U
#define STATUS_PHY_ERRORS_SHIFT 19U

#define AUDIO_STATUS_HDMI_ENABLED   (1U << 0)
#define AUDIO_STATUS_FIFO_UNDERFLOW (1U << 1)
#define AUDIO_STATUS_FIFO_OVERFLOW  (1U << 2)
#define AUDIO_GAIN_Q15_UNITY        32768U

typedef struct {
    uint8_t vic;
    uint16_t width;
    uint16_t height;
    uint32_t pixel_clock_khz;
    uint16_t h_blank;
    uint16_t h_sync_offset;
    uint16_t h_sync_width;
    uint16_t v_blank;
    uint16_t v_sync_offset;
    uint16_t v_sync_width;
    uint8_t hsync_positive;
    uint8_t vsync_positive;
    uint8_t rank;
} VideoOutModeProfile;

static const VideoOutModeProfile kVideoOutProfiles[VIDEO_OUT_MODE_COUNT] = {
#include "video_modes.inc"
};

static int VideoOut_ValidIo(const VideoOutIo *io)
{
    return io != 0 && io->read_reg != 0 && io->write_reg != 0;
}

static uint16_t VideoOut_ModeBit(uint8_t vic)
{
    for (size_t i = 0; i < VIDEO_OUT_MODE_COUNT; ++i)
        if (kVideoOutProfiles[i].vic == vic)
            return (uint16_t)(1U << i);
    return 0U;
}

static int VideoOut_ModeId(uint8_t vic, VideoOutMode *mode,
                           uint16_t *width, uint16_t *height)
{
    size_t index;
    for (index = 0U; index < VIDEO_OUT_MODE_COUNT; ++index) {
        if (kVideoOutProfiles[index].vic == vic) {
            if (mode != 0)
                *mode = (VideoOutMode)index;
            if (width != 0)
                *width = kVideoOutProfiles[index].width;
            if (height != 0)
                *height = kVideoOutProfiles[index].height;
            return 0;
        }
    }
    return -1;
}

static int VideoOut_ValidCapabilities(const VideoOutBuildCapabilities *caps)
{
    return caps != 0 &&
           (caps->output_mode_mask & VIDEO_OUT_MODE_VIC_1_MASK) != 0U &&
           (caps->output_mode_mask & (uint16_t)~VIDEO_OUT_SUPPORTED_MODE_MASK) == 0U &&
           caps->dvi_only <= 1U &&
           caps->hdmi_audio_enabled <= 1U &&
           (!caps->hdmi_audio_enabled ||
            (caps->lpcm_max_channels >= 2U &&
             caps->lpcm_sample_rates != 0U &&
             caps->lpcm_sample_sizes != 0U)) &&
           (!caps->dvi_only || !caps->hdmi_audio_enabled);
}

static int VideoOut_ValidSelection(const VideoEdidSelection *selection)
{
    return selection != 0 &&
           (selection->link_protocol == VIDEO_EDID_LINK_DVI ||
            selection->link_protocol == VIDEO_EDID_LINK_HDMI) &&
           VideoOut_ModeBit(selection->vic) != 0U;
}

static uint32_t VideoOut_ReadControl(const VideoOutIo *io)
{
    return io->read_reg(io->context, REG_CONTROL);
}

static int VideoOut_WriteControl(const VideoOutIo *io, uint32_t control)
{
    if (!VideoOut_ValidIo(io))
        return -1;
    io->write_reg(io->context, REG_CONTROL, control);
    return 0;
}

void VideoOut_ConnectionInit(VideoOutConnection *connection)
{
    if (connection != 0)
        memset(connection, 0, sizeof(*connection));
}

int VideoOut_GetBuildCapabilities(const VideoOutIo *io,
                                  VideoOutBuildCapabilities *capabilities)
{
    uint32_t state;
    uint8_t rate_code;
    if (!VideoOut_ValidIo(io) || capabilities == 0)
        return -1;
    state = io->read_reg(io->context, REG_STATUS);
    memset(capabilities, 0, sizeof(*capabilities));
    capabilities->output_mode_mask =
        (uint16_t)io->read_reg(io->context, REG_SUPPORTED_VICS);
    capabilities->dvi_only = (uint8_t)((state & STATUS_DVI_ONLY) != 0U);
    capabilities->hdmi_audio_enabled =
        (uint8_t)((state & STATUS_HDMI_AUDIO_CAPABLE) != 0U);
    capabilities->max_tmds_clock_khz = 165000U;
    if (capabilities->hdmi_audio_enabled) {
        capabilities->lpcm_max_channels = 2U;
        capabilities->lpcm_sample_sizes = 0x04U; /* 24-bit LPCM */
        rate_code = (uint8_t)((state >> STATUS_AUDIO_RATE_SHIFT) & 0x07U);
        if (io->read_reg(io->context, 0x28U) == 0x45560301U)
            capabilities->lpcm_sample_rates = 0x7fU;
        else switch (rate_code) {
        case 0U:
            capabilities->lpcm_sample_rates = 0x01U; /* 32 kHz */
            break;
        case 1U:
            capabilities->lpcm_sample_rates = 0x02U; /* 44.1 kHz */
            break;
        case 2U:
            capabilities->lpcm_sample_rates = 0x04U; /* 48 kHz */
            break;
        case 3U:
            capabilities->lpcm_sample_rates = 0x10U; /* 96 kHz */
            break;
        case 4U:
            capabilities->lpcm_sample_rates = 0x40U; /* 192 kHz */
            break;
        case 5U:
            capabilities->lpcm_sample_rates = 0x08U; /* 88.2 kHz */
            break;
        case 6U:
            capabilities->lpcm_sample_rates = 0x20U; /* 176.4 kHz */
            break;
        default:
            return -1;
        }
    }
    if (!VideoOut_ValidCapabilities(capabilities))
        return -1;
    return 0;
}

VideoEdidStatus VideoOut_SelectEdidMode(
    const VideoEdidSinkCaps *sink,
    const VideoEdidTxCaps *transmitter,
    const VideoOutBuildCapabilities *capabilities,
    VideoEdidSelection *selection)
{
    VideoEdidProfile filtered[VIDEO_OUT_MODE_COUNT];
    uint8_t mode_ids[VIDEO_OUT_MODE_COUNT];
    VideoEdidStatus result;
    VideoEdidTxCaps tx;
    size_t count = 0U;
    size_t index;

    if (selection == 0 || sink == 0 || transmitter == 0 ||
        !VideoOut_ValidCapabilities(capabilities))
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;
    memset(selection, 0, sizeof(*selection));
    memset(filtered, 0, sizeof(filtered));
    tx = *transmitter;
    if (capabilities->dvi_only) {
        tx.supports_hdmi = 0U;
        tx.supports_dvi = 1U;
        tx.hdmi_audio_enabled = 0U;
    } else {
        tx.hdmi_audio_enabled = (uint8_t)(tx.hdmi_audio_enabled &&
                                          capabilities->hdmi_audio_enabled);
    }
    if (capabilities->max_tmds_clock_khz != 0U &&
        (tx.max_tmds_clock_khz == 0U ||
         capabilities->max_tmds_clock_khz < tx.max_tmds_clock_khz))
        tx.max_tmds_clock_khz = capabilities->max_tmds_clock_khz;
    if (capabilities->lpcm_max_channels != 0U &&
        capabilities->lpcm_max_channels < tx.lpcm_max_channels)
        tx.lpcm_max_channels = capabilities->lpcm_max_channels;
    if (capabilities->lpcm_sample_rates != 0U)
        tx.lpcm_sample_rates &= capabilities->lpcm_sample_rates;
    if (capabilities->lpcm_sample_sizes != 0U)
        tx.lpcm_sample_sizes &= capabilities->lpcm_sample_sizes;

    for (index = 0U; index < VIDEO_OUT_MODE_COUNT; ++index) {
        const VideoOutModeProfile *source = &kVideoOutProfiles[index];
        VideoEdidProfile *target;
        if ((capabilities->output_mode_mask & (1U << index)) == 0U)
            continue;
        mode_ids[count] = (uint8_t)index;
        target = &filtered[count++];
        target->vic = source->vic;
        target->rank = source->rank;
        target->tmds_clock_khz = source->pixel_clock_khz;
        target->timing.pixel_clock_khz = source->pixel_clock_khz;
        target->timing.h_active = source->width;
        target->timing.h_blank = source->h_blank;
        target->timing.h_sync_offset = source->h_sync_offset;
        target->timing.h_sync_width = source->h_sync_width;
        target->timing.v_active = source->height;
        target->timing.v_blank = source->v_blank;
        target->timing.v_sync_offset = source->v_sync_offset;
        target->timing.v_sync_width = source->v_sync_width;
        target->timing.interlaced = 0U;
        target->timing.sync_type = 3U;
        target->timing.hsync_positive = source->hsync_positive;
        target->timing.vsync_positive = source->vsync_positive;
    }
    if (count == 0U)
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;
    result = VideoEdid_SelectMode(sink, &tx, filtered, count, selection);
    if (result == VIDEO_EDID_STATUS_OK)
        selection->profile_index = mode_ids[selection->profile_index];
    return result;
}

int VideoOut_ConfigureMode(const VideoOutIo *io,
                           const VideoEdidSelection *selection,
                           const VideoOutBuildCapabilities *capabilities,
                           uint16_t input_width,
                           uint16_t input_height,
                           VideoOutColorMode color_mode,
                           uint8_t hdmi_audio_enabled,
                           uint8_t audio_muted,
                           uint8_t enable)
{
    VideoOutMode mode;
    uint16_t expected_width, expected_height;
    uint16_t mode_bit;
    uint8_t use_hdmi;
    uint8_t use_ycbcr;
    uint8_t use_audio;
    uint8_t use_mute;
    uint32_t control;

    if (!VideoOut_ValidIo(io) || !VideoOut_ValidSelection(selection) ||
        !VideoOut_ValidCapabilities(capabilities) ||
        color_mode > VIDEO_OUT_COLOR_YCBCR444 ||
        hdmi_audio_enabled > 1U || audio_muted > 1U || enable > 1U)
        return -1;
    if (color_mode == VIDEO_OUT_COLOR_YCBCR444 &&
        (capabilities->dvi_only ||
         selection->link_protocol != VIDEO_EDID_LINK_HDMI ||
         !selection->ycbcr444_supported))
        return -1;
    mode_bit = VideoOut_ModeBit(selection->vic);
    if ((capabilities->output_mode_mask & mode_bit) == 0U ||
        VideoOut_ModeId(selection->vic, &mode, &expected_width,
                        &expected_height) != 0 ||
        input_width != expected_width || input_height != expected_height)
        return -1;

    use_hdmi = (uint8_t)(!capabilities->dvi_only &&
                         selection->link_protocol == VIDEO_EDID_LINK_HDMI);
    use_ycbcr = (uint8_t)(use_hdmi && color_mode == VIDEO_OUT_COLOR_YCBCR444);
    use_audio = (uint8_t)(use_hdmi && capabilities->hdmi_audio_enabled &&
                          hdmi_audio_enabled &&
                          selection->lpcm_channels >= 2U &&
                          (selection->lpcm_sample_rates &
                           capabilities->lpcm_sample_rates) != 0U &&
                          (selection->lpcm_sample_sizes &
                           capabilities->lpcm_sample_sizes) != 0U);
    if (hdmi_audio_enabled && !use_audio)
        return -1;
    use_mute = (uint8_t)(audio_muted || !use_hdmi);

    io->write_reg(io->context, REG_INPUT_SIZE,
                  ((uint32_t)input_height << 16) | input_width);
    control = enable ? CTRL_ENABLE : 0U;
    control |= ((uint32_t)mode << CTRL_MODE_SHIFT);
    if (use_hdmi) control |= CTRL_HDMI_LINK;
    if (use_ycbcr) control |= CTRL_YCBCR;
    if (use_audio) control |= CTRL_HDMI_AUDIO;
    if (use_mute) control |= CTRL_AUDIO_MUTE;
    control |= CTRL_COMMIT;
    return VideoOut_WriteControl(io, control);
}

VideoOutPolicyStatus VideoOut_UpdateConnection(
    const VideoOutIo *io,
    uint8_t hpd_high,
    const VideoEdidReader *reader,
    const VideoEdidTxCaps *transmitter,
    const VideoOutBuildCapabilities *capabilities,
    VideoOutConnection *connection,
    VideoEdidSelection *selection)
{
    VideoEdidSinkCaps sink;
    VideoEdidStatus read_status;
    VideoEdidStatus select_status;
    uint32_t current_control;

    if (!VideoOut_ValidIo(io) || reader == 0 || reader->read_block == 0 ||
        transmitter == 0 || !VideoOut_ValidCapabilities(capabilities) ||
        connection == 0 || selection == 0 || hpd_high > 1U)
        return VIDEO_OUT_POLICY_ERROR;

    read_status = VIDEO_EDID_STATUS_READ_ERROR;
    if (hpd_high) {
        if (!connection->hpd_was_high) {
            if (VideoOut_ForceDviSafe(io) != 0)
                return VIDEO_OUT_POLICY_ERROR;
            connection->hpd_was_high = 1U;
            connection->retry_count = 0U;
            connection->fallback_active = 0U;
        }

        read_status = VideoEdid_ReadSink(reader, &sink);
    }

    if (!hpd_high || read_status == VIDEO_EDID_STATUS_HPD_CHANGED) {
        current_control = VideoOut_ReadControl(io);
        if (connection->hpd_was_high || connection->retry_count ||
            connection->fallback_active ||
            (current_control & (CTRL_ENABLE | CTRL_HDMI_LINK |
                                CTRL_HDMI_AUDIO)) != 0U) {
            if (VideoOut_Disconnect(io) != 0)
                return VIDEO_OUT_POLICY_ERROR;
        }
        connection->hpd_was_high = 0U;
        connection->retry_count = 0U;
        connection->fallback_active = 0U;
        connection->last_edid_status = read_status;
        memset(selection, 0, sizeof(*selection));
        return VIDEO_OUT_POLICY_DISCONNECTED;
    }

    connection->last_edid_status = read_status;
    if (read_status == VIDEO_EDID_STATUS_OK) {
        select_status = VideoOut_SelectEdidMode(&sink, transmitter,
                                                capabilities, selection);
        connection->retry_count = 0U;
        if (select_status == VIDEO_EDID_STATUS_NO_COMMON_MODE) {
            connection->fallback_active = 0U;
            if (VideoOut_Disconnect(io) != 0)
                return VIDEO_OUT_POLICY_ERROR;
            return VIDEO_OUT_POLICY_NO_COMMON_MODE;
        }
        if (select_status != VIDEO_EDID_STATUS_OK)
            return VIDEO_OUT_POLICY_ERROR;
        connection->fallback_active = 0U;
        return VIDEO_OUT_POLICY_READY;
    }

    if (connection->retry_count < VIDEO_OUT_EDID_RETRY_LIMIT)
        connection->retry_count++;
    if (connection->retry_count < VIDEO_OUT_EDID_RETRY_LIMIT)
        return VIDEO_OUT_POLICY_RETRYING;

    if (VideoOut_ForceDviSafe(io) != 0)
        return VIDEO_OUT_POLICY_ERROR;
    connection->retry_count = 0U;
    connection->fallback_active = 1U;
    memset(selection, 0, sizeof(*selection));
    selection->vic = 1U;
    selection->link_protocol = VIDEO_EDID_LINK_DVI;
    selection->selection_reason = VIDEO_EDID_SELECTION_NONE;
    return VIDEO_OUT_POLICY_DVI_FALLBACK;
}

int VideoOut_ForceDviSafe(const VideoOutIo *io)
{
    uint32_t control;
    if (!VideoOut_ValidIo(io))
        return -1;
    io->write_reg(io->context, REG_INPUT_SIZE, (480U << 16) | 640U);
    control = VideoOut_ReadControl(io);
    control &= ~(CTRL_COMMIT | (15U << CTRL_MODE_SHIFT) | CTRL_HDMI_LINK |
                 CTRL_YCBCR | CTRL_HDMI_AUDIO | CTRL_AUDIO_MUTE);
    control |= CTRL_AUDIO_MUTE | CTRL_COMMIT;
    return VideoOut_WriteControl(io, control);
}

int VideoOut_Disconnect(const VideoOutIo *io)
{
    uint32_t control;
    if (!VideoOut_ValidIo(io))
        return -1;
    control = VideoOut_ReadControl(io);
    control &= ~(CTRL_COMMIT | CTRL_ENABLE | CTRL_HDMI_LINK | CTRL_YCBCR |
                 CTRL_HDMI_AUDIO | CTRL_AUDIO_MUTE);
    control |= CTRL_AUDIO_MUTE | CTRL_COMMIT;
    return VideoOut_WriteControl(io, control);
}

int VideoOut_Start(const VideoOutIo *io)
{
    uint32_t control;
    if (!VideoOut_ValidIo(io))
        return -1;
    control = VideoOut_ReadControl(io) & ~CTRL_COMMIT;
    return VideoOut_WriteControl(io, control | CTRL_ENABLE);
}

int VideoOut_Stop(const VideoOutIo *io)
{
    uint32_t control;
    if (!VideoOut_ValidIo(io))
        return -1;
    control = VideoOut_ReadControl(io) & ~(CTRL_ENABLE | CTRL_COMMIT);
    return VideoOut_WriteControl(io, control);
}

int VideoOut_GetStatus(const VideoOutIo *io, VideoOutStatus *status)
{
    uint32_t state;
    uint32_t audio;
    uint32_t control;
    VideoOutBuildCapabilities capabilities;
    if (!VideoOut_ValidIo(io) || status == 0)
        return -1;
    state = io->read_reg(io->context, REG_STATUS);
    control = VideoOut_ReadControl(io);
    status->enabled = (uint8_t)((state & STATUS_ENABLED) != 0U);
    status->mode_busy = (uint8_t)((state & STATUS_MODE_BUSY) != 0U);
    status->mode_error = (uint8_t)((state & STATUS_MODE_ERROR) != 0U);
    status->active_mode = (state >> STATUS_ACTIVE_SHIFT) & 15U;
    status->config_ready = (uint8_t)((state & STATUS_CONFIG_READY) != 0U);
    status->output_mode_mask = (uint16_t)io->read_reg(io->context, REG_SUPPORTED_VICS);
    status->dvi_only = (uint8_t)((state & STATUS_DVI_ONLY) != 0U);
    status->hdmi_link_mode = (uint8_t)((state & STATUS_HDMI_LINK) != 0U);
    status->frame_count = io->read_reg(io->context, REG_FRAME_COUNT);
    status->frame_error_flags = io->read_reg(io->context, REG_ERRORS);
    audio = io->read_reg(io->context, REG_AUDIO_STATUS);
    status->hdmi_audio_enabled =
        (uint8_t)((audio & AUDIO_STATUS_HDMI_ENABLED) != 0U);
    if (VideoOut_GetBuildCapabilities(io, &capabilities) != 0)
        return -1;
    status->hdmi_audio_capable = capabilities.hdmi_audio_enabled;
    status->audio_sample_rate_hz =
        (capabilities.lpcm_sample_rates == 0x01U) ? 32000U :
        (capabilities.lpcm_sample_rates == 0x02U) ? 44100U :
        (capabilities.lpcm_sample_rates == 0x04U) ? 48000U :
        (capabilities.lpcm_sample_rates == 0x08U) ? 88200U :
        (capabilities.lpcm_sample_rates == 0x20U) ? 176400U :
        (capabilities.lpcm_sample_rates == 0x10U) ? 96000U :
        (capabilities.lpcm_sample_rates == 0x40U) ? 192000U : 0U;
    if (capabilities.lpcm_sample_rates == 0x7fU) {
        static const uint32_t rates[] = {32000,44100,48000,88200,96000,176400,192000,0};
        uint32_t engine = io->read_reg(io->context, 0x24U);
        if (!(engine & 0x10000U)) status->hdmi_audio_enabled = 0;
        if ((io->read_reg(io->context, 0x20U) & 7U) != VIDEO_AUDIO_RUN)
            control |= CTRL_AUDIO_MUTE;
        status->audio_sample_rate_hz = (engine & 0x10000U) ? rates[engine & 7U] : 0U;
    }
    status->audio_muted = (uint8_t)(((control & CTRL_AUDIO_MUTE) != 0U) ||
                                    !status->hdmi_link_mode ||
                                    !status->hdmi_audio_enabled);
    status->hdmi_diag_status = (uint8_t)((state >> STATUS_HDMI_DIAG_SHIFT) & 0x3fU);
    status->phy_errors = (uint8_t)((state >> STATUS_PHY_ERRORS_SHIFT) & 0x03U);
    return 0;
}

int VideoOut_SetAudioMute(const VideoOutIo *io, uint8_t muted)
{
    uint32_t control;
    if (!VideoOut_ValidIo(io) || muted > 1U)
        return -1;
    control = VideoOut_ReadControl(io) & ~(CTRL_COMMIT | CTRL_AUDIO_MUTE);
    if (muted)
        control |= CTRL_AUDIO_MUTE;
    return VideoOut_WriteControl(io, control);
}

int VideoOut_SetAudioGainQ15(const VideoOutIo *io, uint32_t gain_q15)
{
    if (!VideoOut_ValidIo(io) || gain_q15 > AUDIO_GAIN_Q15_UNITY)
        return -1;
    io->write_reg(io->context, REG_AUDIO_GAIN_Q15, gain_q15);
    return 0;
}

static unsigned VideoOut_Stereo24Mask(const VideoEdidSelection *selection)
{
    unsigned i, mask = 0;
    if (!selection || selection->link_protocol != VIDEO_EDID_LINK_HDMI) return 0;
    for (i = 0; i < 7; ++i)
        if (selection->lpcm_channels_by_rate_size[i][2] >= 2U)
            mask |= 1U << i;
    return mask;
}

int VideoOut_BridgeAudioEdid(uint8_t edid[256], const VideoEdidSelection *selection)
{
    unsigned i, mask = VideoOut_Stereo24Mask(selection);
    uint8_t sum = 0;
    if (!edid || edid[126]!=1 || edid[128]!=2 || edid[129]!=3 ||
        edid[130]!=28 || edid[148]!=0x23 || edid[149]!=9 ||
        edid[152]!=0x83 || edid[153]!=1) return -1;
    for (i=128; i<256; ++i) sum += edid[i];
    if (sum) return -1;
    for (i=156; i<255; ++i) if (edid[i]) return -1;
    edid[131] &= 0xbfU;
    mask &= edid[150];
    if (mask && (edid[151] & 4U)) {
        edid[150] = (uint8_t)mask;
        edid[151] = 4U;
    } else {
        edid[130] = 20;
        memset(edid+148,0,8);
    }
    for (i=128; i<255; ++i) sum -= edid[i];
    edid[255] = sum;
    return 0;
}

int VideoOut_SetAudioStream(const VideoOutIo *io, const VideoEdidSelection *selection,
                            VideoAudioPolicy policy, unsigned rate_index,
                            unsigned local_clock, VideoAudioCommand command)
{
    static const unsigned fixed_index[] = {0,1,2,4,6,3,5,7};
    unsigned mask = 0;
    if (!VideoOut_ValidIo(io) || io->read_reg(io->context, 0x28U) != 0x45560301U ||
        (unsigned)command > VIDEO_AUDIO_DISABLE || (unsigned)policy > VIDEO_AUDIO_AUTO ||
        rate_index >= 7U || local_clock > 1U || (local_clock && policy == VIDEO_AUDIO_AUTO))
        return -1;
    if (command == VIDEO_AUDIO_STOP) {
        uint32_t old = io->read_reg(io->context, 0x20U);
        io->write_reg(io->context, 0x20U, (old & ~7U) | VIDEO_AUDIO_STOP);
        return 0;
    }
    if (command < VIDEO_AUDIO_STOP) {
        mask = VideoOut_Stereo24Mask(selection);
        if (policy == VIDEO_AUDIO_FIXED)
            rate_index = fixed_index[(io->read_reg(io->context, REG_STATUS) >> STATUS_AUDIO_RATE_SHIFT) & 7U];
        if (!mask || (policy != VIDEO_AUDIO_AUTO && !(mask & (1U << rate_index)))) return -1;
    }
    io->write_reg(io->context, 0x20U, (command == VIDEO_AUDIO_DISABLE ? 0U : 0x10000U) |
                  (mask << 9) | (local_clock << 8) | ((unsigned)policy << 6) |
                  (rate_index << 3) | (unsigned)command);
    return 0;
}
