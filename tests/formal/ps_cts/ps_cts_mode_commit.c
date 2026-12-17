#include <assert.h>
#include <stdint.h>

#include "video_out.h"

extern uint8_t nondet_uchar(void);
extern uint16_t nondet_ushort(void);
extern uint32_t nondet_uint(void);

/* 依据 AXI 寄存器映射独立定义预期偏移，捕获软件对地址或位域的误写。 */
enum {
    FORMAL_CONTROL = 0x00U,
    FORMAL_INPUT_SIZE = 0x04U,
    FORMAL_STATUS = 0x08U,
    FORMAL_FRAME_COUNT = 0x0cU,
    FORMAL_ERRORS = 0x10U,
    FORMAL_AUDIO_STATUS = 0x18U
};

typedef struct {
    uint32_t status;
    uint32_t supported_vics;
    uint32_t control;
    uint32_t frame_count;
    uint32_t frame_errors;
    uint32_t audio_status;
    uint32_t write_offsets[2];
    uint32_t write_values[2];
    uint32_t write_count;
    uint8_t write_overflow;
} FormalVideoIo;

static uint32_t formal_read_reg(void *context, uint32_t offset)
{
    FormalVideoIo *io = (FormalVideoIo *)context;
    switch (offset) {
    case FORMAL_CONTROL: return io->control;
    case FORMAL_STATUS: return io->status;
    case 0x1cU: return io->supported_vics;
    case FORMAL_FRAME_COUNT: return io->frame_count;
    case FORMAL_ERRORS: return io->frame_errors;
    case FORMAL_AUDIO_STATUS: return io->audio_status;
    default: assert(0 && "unexpected MMIO read"); return 0U;
    }
}

static void formal_write_reg(void *context, uint32_t offset, uint32_t value)
{
    FormalVideoIo *io = (FormalVideoIo *)context;
    if (io->write_count < 2U) {
        io->write_offsets[io->write_count] = offset;
        io->write_values[io->write_count] = value;
        io->write_count++;
    } else {
        io->write_overflow = 1U;
    }
}

void harness_video_mode_register_status_all_words(void)
{
    const uint32_t rates[] = {32000U, 44100U, 48000U, 96000U, 192000U};
    FormalVideoIo fake = {0};
    VideoOutIo io = {formal_read_reg, formal_write_reg, &fake};
    VideoOutStatus decoded = {0};
    uint32_t value = nondet_uint();
    uint32_t audio_capable = (value >> 21U) & 1U;
    uint32_t rate_code = (value >> 22U) & 7U;
    uint32_t dvi_only = (value >> 10U) & 1U;
    uint32_t hdmi_link = (value >> 11U) & 1U;
    uint32_t mode_mask = nondet_uint() & 511U;
    fake.supported_vics = mode_mask;
    int result;

    fake.status = value;
    fake.control = nondet_uint();
    fake.frame_count = nondet_uint();
    fake.frame_errors = nondet_uint();
    fake.audio_status = nondet_uint();

    result = VideoOut_GetStatus(&io, &decoded);
    assert(fake.write_count == 0U);
    assert(fake.write_overflow == 0U);
    if ((mode_mask & 1U) == 0U ||
        (audio_capable && (dvi_only || rate_code >= 5U))) {
        assert(result == -1);
        return;
    }
    assert(result == 0);
    assert(decoded.enabled == (value & 1U));
    assert(decoded.mode_busy == ((value >> 1U) & 1U));
    assert(decoded.mode_error == ((value >> 2U) & 1U));
    assert(decoded.active_mode == ((value >> 25U) & 15U));
    assert(decoded.config_ready == ((value >> 5U) & 1U));
    assert(decoded.output_mode_mask == mode_mask);
    assert(decoded.dvi_only == dvi_only);
    assert(decoded.hdmi_link_mode == hdmi_link);
    assert(decoded.frame_count == fake.frame_count);
    assert(decoded.frame_error_flags == fake.frame_errors);
    assert(decoded.hdmi_audio_enabled == (fake.audio_status & 1U));
    assert(decoded.hdmi_audio_capable == audio_capable);
    assert(decoded.audio_sample_rate_hz ==
           ((audio_capable && rate_code < 5U) ? rates[rate_code] : 0U));
    assert(decoded.audio_muted ==
           (((fake.control & 0x40U) != 0U) || !hdmi_link ||
            (fake.audio_status & 1U) == 0U));
    assert(decoded.hdmi_diag_status == ((value >> 13U) & 63U));
    assert(decoded.phy_errors == ((value >> 19U) & 3U));
}

typedef struct {
    uint8_t vic;
    uint16_t width;
    uint16_t height;
} FormalMode;

static const FormalMode modes[] = {
    {1U, 640U, 480U}, {4U, 1280U, 720U},
    {34U, 1920U, 1080U}, {16U, 1920U, 1080U},
    {2U, 720U, 480U}, {3U, 720U, 480U}, {17U, 720U, 576U},
    {18U, 720U, 576U}, {19U, 1280U, 720U}
};

void harness_video_mode_commit_atomic_register_protocol(void)
{
    FormalVideoIo fake = {0};
    VideoOutIo io = {formal_read_reg, formal_write_reg, &fake};
    VideoEdidSelection selection = {0};
    VideoOutBuildCapabilities caps = {0};
    uint8_t mode = nondet_uchar();
    uint8_t protocol = nondet_uchar();
    uint8_t ycbcr = nondet_uchar();
    uint8_t audio = nondet_uchar();
    uint8_t muted = nondet_uchar();
    uint8_t enabled = nondet_uchar();
    uint8_t hdmi;
    uint32_t expected_control;

    __CPROVER_assume(mode < 4U && protocol <= 1U);
    __CPROVER_assume(ycbcr <= 1U && audio <= 1U && muted <= 1U && enabled <= 1U);
    fake.status = nondet_uint();
    fake.control = nondet_uint();
    caps.output_mode_mask = nondet_uchar();
    caps.dvi_only = nondet_uchar();
    caps.hdmi_audio_enabled = nondet_uchar();
    caps.lpcm_max_channels = nondet_uchar();
    caps.lpcm_sample_rates = nondet_uchar();
    caps.lpcm_sample_sizes = nondet_uchar();
    selection.vic = modes[mode].vic;
    selection.link_protocol = (VideoEdidLinkProtocol)protocol;
    selection.ycbcr444_supported = nondet_uchar();
    selection.lpcm_channels = nondet_uchar();
    selection.lpcm_sample_rates = nondet_uchar();
    selection.lpcm_sample_sizes = nondet_uchar();
    hdmi = (uint8_t)(protocol == VIDEO_EDID_LINK_HDMI && !caps.dvi_only);

    __CPROVER_assume((caps.output_mode_mask & 1U) != 0U &&
                     (caps.output_mode_mask & (1U << mode)) != 0U &&
                     caps.output_mode_mask <= 0x0fU);
    __CPROVER_assume(caps.dvi_only <= 1U && caps.hdmi_audio_enabled <= 1U);
    __CPROVER_assume(!caps.hdmi_audio_enabled ||
                     (!caps.dvi_only && caps.lpcm_max_channels >= 2U &&
                      caps.lpcm_sample_rates != 0U && caps.lpcm_sample_sizes != 0U));
    __CPROVER_assume(!ycbcr || (hdmi && selection.ycbcr444_supported));
    __CPROVER_assume(!audio ||
                     (hdmi && caps.hdmi_audio_enabled && selection.lpcm_channels >= 2U &&
                      (selection.lpcm_sample_rates & caps.lpcm_sample_rates) != 0U &&
                      (selection.lpcm_sample_sizes & caps.lpcm_sample_sizes) != 0U));

    assert(VideoOut_ConfigureMode(&io, &selection, &caps,
                                  modes[mode].width, modes[mode].height,
                                  (VideoOutColorMode)ycbcr, audio, muted, enabled) == 0);
    assert(fake.write_count == 2U);
    assert(fake.write_overflow == 0U);
    assert(fake.write_offsets[0] == FORMAL_INPUT_SIZE);
    assert(fake.write_values[0] ==
           ((uint32_t)modes[mode].height << 16U) + modes[mode].width);
    assert(fake.write_offsets[1] == FORMAL_CONTROL);
    expected_control = 0x80U | ((uint32_t)mode << 9U) | enabled;
    expected_control |= ((uint32_t)hdmi << 3U) | ((uint32_t)ycbcr << 4U);
    expected_control |= ((uint32_t)audio << 5U) | ((uint32_t)(muted || !hdmi) << 6U);
    assert(fake.write_values[1] == expected_control);
}

void harness_video_mode_commit_rejects_invalid_request(void)
{
    FormalVideoIo fake = {0};
    VideoOutIo io = {formal_read_reg, formal_write_reg, &fake};
    VideoEdidSelection selection = {0};
    VideoOutBuildCapabilities caps = {0};
    uint8_t vic = nondet_uchar();
    /* Vitis Cortex-A9 GCC 将这两个枚举表示为单字节无符号整数。 */
    uint8_t protocol = nondet_uchar();
    uint8_t color = nondet_uchar();
    uint8_t audio = nondet_uchar();
    uint8_t muted = nondet_uchar();
    uint8_t enabled = nondet_uchar();
    uint8_t missing = nondet_uchar();
    uint16_t width = nondet_ushort();
    uint16_t height = nondet_ushort();
    uint16_t mode_bit = 0U;
    uint8_t geometry_valid = 0U;
    uint8_t hdmi;
    unsigned int index;

    selection.vic = vic;
    selection.link_protocol = (VideoEdidLinkProtocol)protocol;
    selection.ycbcr444_supported = nondet_uchar();
    selection.lpcm_channels = nondet_uchar();
    selection.lpcm_sample_rates = nondet_uchar();
    selection.lpcm_sample_sizes = nondet_uchar();
    caps.output_mode_mask = nondet_ushort();
    caps.dvi_only = nondet_uchar();
    caps.hdmi_audio_enabled = nondet_uchar();
    caps.lpcm_max_channels = nondet_uchar();
    caps.lpcm_sample_rates = nondet_uchar();
    caps.lpcm_sample_sizes = nondet_uchar();
    for (index = 0U; index < 9U; ++index) {
        if (vic == modes[index].vic) {
            mode_bit = (uint16_t)(1U << index);
            geometry_valid = (uint8_t)(width == modes[index].width && height == modes[index].height);
        }
    }
    hdmi = (uint8_t)(protocol == VIDEO_EDID_LINK_HDMI && !caps.dvi_only);
    if (missing & 2U)
        io.read_reg = 0;
    if (missing & 4U)
        io.write_reg = 0;

    /* 任一约束失效即可构成无效请求，包括多个条件同时失效。 */
    __CPROVER_assume((missing & 31U) != 0U || protocol > 1U ||
                     !(caps.output_mode_mask & mode_bit) || !geometry_valid ||
                     !(caps.output_mode_mask & 1U) || caps.output_mode_mask > 511U ||
                     caps.dvi_only > 1U || caps.hdmi_audio_enabled > 1U ||
                     color > 1U || audio > 1U || muted > 1U || enabled > 1U ||
                     (caps.hdmi_audio_enabled &&
                      (caps.dvi_only || caps.lpcm_max_channels < 2U ||
                       !caps.lpcm_sample_rates || !caps.lpcm_sample_sizes)) ||
                     (color == 1U && (!hdmi || !selection.ycbcr444_supported)) ||
                     (audio && (!hdmi || !caps.hdmi_audio_enabled ||
                                selection.lpcm_channels < 2U ||
                                !(selection.lpcm_sample_rates & caps.lpcm_sample_rates) ||
                                !(selection.lpcm_sample_sizes & caps.lpcm_sample_sizes))));
    assert(VideoOut_ConfigureMode((missing & 1U) ? 0 : &io,
                                  (missing & 8U) ? 0 : &selection,
                                  (missing & 16U) ? 0 : &caps,
                                  width, height, (VideoOutColorMode)color,
                                  audio, muted, enabled) == -1);
    assert(fake.write_count == 0U);
    assert(fake.write_overflow == 0U);
}

void harness_video_mode_dvi_safe_and_disconnect(void)
{
    FormalVideoIo fake = {0};
    VideoOutIo io = {formal_read_reg, formal_write_reg, &fake};
    uint8_t disconnect = nondet_uchar();

    fake.control = nondet_uint();
    if (disconnect != 0U) {
        assert(VideoOut_Disconnect(&io) == 0);
        assert(fake.write_count == 1U);
        assert(fake.write_offsets[0] == FORMAL_CONTROL);
        assert(fake.write_values[0] == ((fake.control & ~0xf9U) | 0xc0U));
    } else {
        assert(VideoOut_ForceDviSafe(&io) == 0);
        assert(fake.write_count == 2U);
        assert(fake.write_offsets[0] == FORMAL_INPUT_SIZE);
        assert(fake.write_values[0] == ((480U << 16U) | 640U));
        assert(fake.write_offsets[1] == FORMAL_CONTROL);
        assert(fake.write_values[1] == ((fake.control & ~0x1ef8U) | 0xc0U));
    }
    assert(fake.write_overflow == 0U);
}
