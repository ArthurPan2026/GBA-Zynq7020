#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "Video/Inc/ps_app_video_mode_logic.h"

typedef struct {
    uint32_t regs[8];
    uint32_t writes;
} FakeVideoOut;

static uint32_t fake_read(void *context, uint32_t offset) {
    FakeVideoOut *fake = (FakeVideoOut *)context;
    assert(fake != NULL && (offset & 3U) == 0U && offset < sizeof(fake->regs));
    return fake->regs[offset / 4U];
}

static void fake_write(void *context, uint32_t offset, uint32_t value) {
    FakeVideoOut *fake = (FakeVideoOut *)context;
    assert(fake != NULL && (offset & 3U) == 0U && offset < sizeof(fake->regs));
    fake->regs[offset / 4U] = value;
    fake->writes++;
}

static VideoOutBuildCapabilities make_caps(uint16_t mask, uint8_t dvi_only,
                                           uint8_t audio_enabled) {
    VideoOutBuildCapabilities caps;
    memset(&caps, 0, sizeof(caps));
    caps.output_mode_mask = mask;
    caps.dvi_only = dvi_only;
    caps.hdmi_audio_enabled = audio_enabled;
    caps.max_tmds_clock_khz = 165000U;
    if (audio_enabled) {
        caps.lpcm_max_channels = 2U;
        caps.lpcm_sample_rates = (uint8_t)PS_APP_EDID_RATE_48000;
        caps.lpcm_sample_sizes = (uint8_t)PS_APP_EDID_SAMPLE_SIZE_24;
    }
    return caps;
}

static void make_base_edid(PsAppHdmiEdidInfo *sink) {
    memset(sink, 0, sizeof(*sink));
    sink->base_valid = 1U;
    sink->block_count = 1U;
    sink->required_cea_block_index = VIDEO_EDID_NO_BLOCK;
    sink->supported_vic[1] = 1U;
    sink->implicitly_supported_vic[1] = 1U;
}

static void make_hdmi_edid(PsAppHdmiEdidInfo *sink, uint16_t max_tmds_mhz) {
    make_base_edid(sink);
    sink->block_count = 2U;
    sink->required_cea_valid = 1U;
    sink->required_cea_block_index = 1U;
    sink->hdmi_vsdb_present = 1U;
    sink->max_tmds_clock_mhz = max_tmds_mhz;
}

static void add_vic(PsAppHdmiEdidInfo *sink, uint8_t vic) {
    assert(vic != 0U && vic < VIDEO_EDID_MAX_VICS);
    sink->supported_vic[vic] = 1U;
    sink->explicitly_advertised_vic[vic] = 1U;
}

static void add_lpcm_48k_24bit(PsAppHdmiEdidInfo *sink) {
    sink->audio_sad_count = 1U;
    sink->audio_sads[0].format_code = 1U;
    sink->audio_sads[0].channels = 2U;
    sink->audio_sads[0].sample_rates = (uint8_t)PS_APP_EDID_RATE_48000;
    sink->audio_sads[0].format_specific = (uint8_t)PS_APP_EDID_SAMPLE_SIZE_24;
}

static void test_mode_selection_uses_build_capabilities(void) {
    PsAppHdmiEdidInfo sink;
    VideoOutBuildCapabilities caps = make_caps(VIDEO_OUT_SUPPORTED_MODE_MASK, 0U, 1U);
    VideoEdidSelection selection;

    make_hdmi_edid(&sink, 165U);
    add_vic(&sink, 4U);
    add_vic(&sink, 34U);
    add_vic(&sink, 16U);
    add_lpcm_48k_24bit(&sink);
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.profile_index == PS_APP_VIDEO_MODE_1080P60);
    assert(selection.link_protocol == VIDEO_EDID_LINK_HDMI);
    assert(selection.lpcm_channels_by_rate_size[2][2] >= 2U);

    caps.output_mode_mask = VIDEO_OUT_MODE_VIC_1_MASK | VIDEO_OUT_MODE_VIC_4_MASK;
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.profile_index == PS_APP_VIDEO_MODE_720P60);

    caps.dvi_only = 1U;
    caps.hdmi_audio_enabled = 0U;
    caps.lpcm_max_channels = 0U;
    caps.lpcm_sample_rates = 0U;
    caps.lpcm_sample_sizes = 0U;
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.link_protocol == VIDEO_EDID_LINK_DVI);
    assert(selection.lpcm_channels == 0U);
}

static void test_common_mode_and_tmds_limit(void) {
    PsAppHdmiEdidInfo sink;
    VideoOutBuildCapabilities caps = make_caps(VIDEO_OUT_SUPPORTED_MODE_MASK, 0U, 0U);
    VideoEdidSelection selection;

    make_hdmi_edid(&sink, 75U);
    add_vic(&sink, 4U);
    add_vic(&sink, 34U);
    add_vic(&sink, 16U);
    add_vic(&sink, 19U);
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.profile_index == PS_APP_VIDEO_MODE_720P60);
    caps.output_mode_mask &= ~VIDEO_OUT_MODE_VIC_4_MASK;
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.profile_index == PS_APP_VIDEO_MODE_1080P30);

    caps.output_mode_mask = VIDEO_OUT_MODE_VIC_1_MASK;
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.profile_index == PS_APP_VIDEO_MODE_VGA480);

    caps.output_mode_mask = VIDEO_OUT_SUPPORTED_MODE_MASK;
    make_base_edid(&sink); /* A valid DVI sink with VIC 1 only is normal. */
    assert(PsAppVideoMode_SelectSink(&sink, &caps, &selection) == 1U);
    assert(selection.vic == 1U && selection.link_protocol == VIDEO_EDID_LINK_DVI);
}

static void test_gba_integer_scale_geometry(void) {
    PsAppVideoModeProfile p;

    assert(PsAppVideoMode_ComputeNative(PS_APP_VIDEO_MODE_VGA480, &p) == PS_APP_VIDEO_MODE_OK);
    assert(p.output_width == 640U && p.output_height == 480U);
    assert(p.active_width == 640U && p.active_height == 480U);
    assert(p.x_offset == 0U && p.y_offset == 0U);

    assert(PsAppVideoMode_Compute(PS_APP_VIDEO_MODE_VGA480, 240U, 160U, &p) == PS_APP_VIDEO_MODE_OK);
    assert(p.active_width == 480U && p.active_height == 320U);
    assert(p.x_offset == 80U && p.y_offset == 80U);

    assert(PsAppVideoMode_Compute(PS_APP_VIDEO_MODE_720P60, 240U, 160U, &p) == PS_APP_VIDEO_MODE_OK);
    assert(p.active_width == 960U && p.active_height == 640U);
    assert(p.x_offset == 160U && p.y_offset == 40U);

    assert(PsAppVideoMode_Compute(PS_APP_VIDEO_MODE_1080P60, 240U, 160U, &p) == PS_APP_VIDEO_MODE_OK);
    assert(p.active_width == 1440U && p.active_height == 960U);
    assert(p.x_offset == 240U && p.y_offset == 60U);

    assert(PsAppVideoMode_Compute(PS_APP_VIDEO_MODE_1080P30, 240U, 160U, &p) == PS_APP_VIDEO_MODE_OK);
    assert(p.active_width == 1440U && p.active_height == 960U);
    assert(p.x_offset == 240U && p.y_offset == 60U);

    assert(PsAppVideoMode_Compute(PS_APP_VIDEO_MODE_1080P30, 1024U, 768U, &p) ==
           PS_APP_VIDEO_MODE_ERR_ARGUMENT);
}

static void test_evip_mode_commit_contract(void) {
    FakeVideoOut fake;
    VideoOutIo io;
    VideoOutBuildCapabilities caps = make_caps(VIDEO_OUT_SUPPORTED_MODE_MASK, 0U, 1U);
    PsAppHdmiEdidInfo sink;
    VideoEdidSelection selection;

    memset(&fake, 0, sizeof(fake));
    io.read_reg = fake_read;
    io.write_reg = fake_write;
    io.context = &fake;
    make_hdmi_edid(&sink, 165U);
    add_vic(&sink, 4U);
    add_vic(&sink, 34U);
    add_vic(&sink, 16U);
    add_lpcm_48k_24bit(&sink);
    assert(PsAppVideoMode_SelectMode(&sink, &caps, PS_APP_VIDEO_MODE_1080P60,
                                     &selection) == 1U);
    assert(VideoOut_ConfigureMode(&io, &selection, &caps, 1920U, 1080U,
                                  VIDEO_OUT_COLOR_RGB, 1U, 0U, 1U) == 0);
    assert(fake.regs[1] == ((1080U << 16) | 1920U));
    assert((fake.regs[0] & 1U) != 0U);
    assert(((fake.regs[0] >> 9) & 15U) == 3U);
    assert((fake.regs[0] & (1U << 3)) != 0U);
    assert((fake.regs[0] & (1U << 5)) != 0U);
    assert(fake.writes == 2U);

    fake.writes = 0U;
    assert(VideoOut_ConfigureMode(&io, &selection, &caps, 1280U, 720U,
                                  VIDEO_OUT_COLOR_RGB, 1U, 0U, 1U) != 0);
    assert(fake.writes == 0U);
}

static void test_same_mode_disconnect(void) {
    VideoOutStatus s = {0};
    const u8 vga = PS_APP_VIDEO_MODE_VGA480;
    s.config_ready = 1U;
    /* Cold boot / HPD low leaves the VGA index intact with TX disabled. */
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_HDMI, 0));
    s.hdmi_link_mode = 1U;
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_HDMI, 1));
    s.enabled = 1U;
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_HDMI, 0));
    assert(PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_HDMI, 1));
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_DVI, 1));
    s.hdmi_link_mode = 0U;
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_HDMI, 1));
    assert(PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_DVI, 1));
    assert(!PsAppVideoMode_OutputMatches(&s, 1, VIDEO_EDID_LINK_DVI, 1));
    s.mode_busy = 1U;
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_DVI, 1));
    s.mode_busy = 0U;
    s.mode_error = 1U;
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_DVI, 1));
    s.mode_error = 0U;
    s.config_ready = 0U;
    assert(!PsAppVideoMode_OutputMatches(&s, vga, VIDEO_EDID_LINK_DVI, 1));
}

int main(void) {
    test_same_mode_disconnect();
    FakeVideoOut hardware = {0};
    VideoOutIo io = {.context=&hardware, .read_reg=fake_read, .write_reg=fake_write};
    VideoOutBuildCapabilities caps;
    hardware.regs[7] = VIDEO_OUT_MODE_VIC_19_MASK | PS_APP_VIDEO_CANVAS_MASK;
    assert(VideoOut_GetBuildCapabilities(&io, &caps) == 0);
    assert(caps.output_mode_mask == 0x10fU);
    test_mode_selection_uses_build_capabilities();
    test_common_mode_and_tmds_limit();
    test_gba_integer_scale_geometry();
    test_evip_mode_commit_contract();
    puts("VIDEO_MODE_LOGIC_PASS");
    return 0;
}
