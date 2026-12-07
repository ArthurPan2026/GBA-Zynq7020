#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "Video/Inc/ps_app_video_mode_logic.h"

extern uint8_t nondet_uchar(void);
extern uint16_t nondet_ushort(void);
extern uint32_t nondet_uint(void);

static const uint8_t mode_vics[PS_APP_VIDEO_MODE_COUNT] = {1U, 4U, 34U, 16U};
static const uint16_t mode_widths[PS_APP_VIDEO_MODE_COUNT]={640U,1280U,1920U,1920U};
static const uint16_t mode_heights[PS_APP_VIDEO_MODE_COUNT]={480U,720U,1080U,1080U};
static const uint32_t mode_tmds_khz[PS_APP_VIDEO_MODE_COUNT] = {
    25179U, 74250U, 74250U, 148500U
};
static const uint8_t mode_rank[PS_APP_VIDEO_MODE_COUNT] = {0U, 1U, 2U, 3U};

static uint8_t mode_eligible(const PsAppHdmiEdidInfo *sink,
                             uint8_t hardware_mask,
                             uint8_t mode,
                             uint32_t limit_khz)
{
    return (((hardware_mask & (uint8_t)(1U << mode)) != 0U) &&
            (sink->supported_vic[mode_vics[mode]] != 0U) &&
            (mode_tmds_khz[mode] <= limit_khz)) ? 1U : 0U;
}

void harness_hardware_mode_mask_all_status_words(void)
{
    uint32_t status = nondet_uint();
    uint8_t actual = PsAppVideoMode_HardwareMask(status);
    uint8_t expected = (((status >> 18) & 3U) == 1U) ?
                       (uint8_t)((status >> 14) & 15U) : 1U;
    assert(actual == expected);
}

void harness_mode_selection_all_4bit_masks(void)
{
    static PsAppHdmiEdidInfo sink;
    VideoEdidSelection selection;
    uint8_t hardware_mask = nondet_uchar();
    uint8_t vic4 = nondet_uchar();
    uint8_t vic34 = nondet_uchar();
    uint8_t vic16 = nondet_uchar();
    uint8_t native4 = nondet_uchar();
    uint8_t native34 = nondet_uchar();
    uint8_t native16 = nondet_uchar();
    uint8_t hdmi = nondet_uchar();
    uint16_t sink_tmds_mhz = nondet_ushort();
    uint8_t query = nondet_uchar();
    uint8_t actual;
    uint8_t query_actual;
    uint8_t any_eligible = 0U;
    uint32_t effective_limit;
    uint8_t mode;

    __CPROVER_assume((hardware_mask & 0xF0U) == 0U);
    __CPROVER_assume(vic4 <= 1U && vic34 <= 1U && vic16 <= 1U);
    __CPROVER_assume(native4 <= 1U && native34 <= 1U && native16 <= 1U);
    __CPROVER_assume((native4 == 0U) || (vic4 != 0U));
    __CPROVER_assume((native34 == 0U) || (vic34 != 0U));
    __CPROVER_assume((native16 == 0U) || (vic16 != 0U));
    __CPROVER_assume(hdmi <= 1U);
    __CPROVER_assume((hdmi != 0U) || (sink_tmds_mhz == 0U));

    memset(&sink, 0, sizeof(sink));
    sink.block_count = 1U;
    sink.base_valid = 1U;
    sink.required_cea_block_index = VIDEO_EDID_NO_BLOCK;
    sink.supported_vic[1] = 1U;
    sink.supported_vic[4] = vic4;
    sink.supported_vic[34] = vic34;
    sink.supported_vic[16] = vic16;
    sink.native_vic[4] = native4;
    sink.native_vic[34] = native34;
    sink.native_vic[16] = native16;
    sink.hdmi_vsdb_present = hdmi;
    sink.max_tmds_clock_mhz = sink_tmds_mhz;

    effective_limit = (sink_tmds_mhz == 0U) ?
                      165000U : (uint32_t)sink_tmds_mhz * 1000U;
    if (effective_limit > 148500U)
        effective_limit = 148500U;

    actual = PsAppVideoMode_SelectSink(&sink, hardware_mask, &selection);
    for (mode = 0U; mode < PS_APP_VIDEO_MODE_COUNT; ++mode) {
        if (mode_eligible(&sink, hardware_mask, mode, effective_limit) != 0U)
            any_eligible = 1U;
    }
    assert(actual == any_eligible);

    if (actual != 0U) {
        uint8_t selected = (uint8_t)selection.profile_index;
        uint8_t selected_native;
        uint8_t selected_tier;
        assert(selected < PS_APP_VIDEO_MODE_COUNT);
        assert(mode_eligible(&sink, hardware_mask, selected,
                             effective_limit) != 0U);
        assert(selection.vic == mode_vics[selected]);
        assert(selection.link_protocol ==
               ((hdmi != 0U) ? VIDEO_EDID_LINK_HDMI : VIDEO_EDID_LINK_DVI));

        selected_native = (sink.native_vic[mode_vics[selected]] != 0U) ? 1U : 0U;
        selected_tier = (selected_native != 0U) ? 2U : 1U;
        assert(selection.selection_reason ==
               ((selected_native != 0U) ?
                VIDEO_EDID_SELECTION_NATIVE_VIC :
                VIDEO_EDID_SELECTION_HIGHEST_COMMON));

        for (mode = 0U; mode < PS_APP_VIDEO_MODE_COUNT; ++mode) {
            uint8_t candidate_native;
            uint8_t candidate_tier;
            if ((mode != selected) &&
                (mode_eligible(&sink, hardware_mask, mode,
                              effective_limit) != 0U)) {
                candidate_native =
                    (sink.native_vic[mode_vics[mode]] != 0U) ? 1U : 0U;
                candidate_tier = (candidate_native != 0U) ? 2U : 1U;
                assert((candidate_tier < selected_tier) ||
                       ((candidate_tier == selected_tier) &&
                        (mode_rank[mode] <= mode_rank[selected])));
            }
        }
    }

    query_actual = PsAppVideoMode_SinkSupports(&sink, hardware_mask, query);
    if (query < PS_APP_VIDEO_MODE_COUNT) {
        assert(query_actual ==
               mode_eligible(&sink, hardware_mask, query, effective_limit));
    } else {
        assert(query_actual == 0U);
    }
}

void harness_video_profile_compute_all_inputs(void)
{
    PsAppVideoModeProfile profile;
    uint8_t mode = nondet_uchar();
    uint16_t source_width = nondet_ushort();
    uint16_t source_height = nondet_ushort();
    uint8_t supported_input;
    int actual;

    supported_input = (uint8_t)(
        ((source_width == 240U) && (source_height == 160U)) ||
        ((source_width == 640U) && (source_height == 480U)) ||
        ((source_width == 1280U) && (source_height == 720U)) ||
        ((source_width == 1920U) && (source_height == 1080U)));
    actual = PsAppVideoMode_Compute(
        mode, source_width, source_height, &profile);

    if ((mode >= PS_APP_VIDEO_MODE_COUNT) || (supported_input == 0U)) {
        assert(actual == PS_APP_VIDEO_MODE_ERR_ARGUMENT);
    } else if (actual == PS_APP_VIDEO_MODE_OK) {
        assert(profile.mode_id == mode);
        assert(profile.output_width > 0U && profile.output_height > 0U);
        assert(profile.active_width > 0U && profile.active_height > 0U);
        assert(profile.active_width <= profile.output_width);
        assert(profile.active_height <= profile.output_height);
        assert(profile.x_offset ==
               (uint16_t)((profile.output_width - profile.active_width) / 2U));
        assert(profile.y_offset ==
               (uint16_t)((profile.output_height - profile.active_height) / 2U));
        assert(profile.source_x_origin == 0U && profile.source_y_origin == 0U);
        assert(profile.source_x_step == source_width / profile.active_width);
        assert(profile.source_x_rem == source_width % profile.active_width);
        assert(profile.source_y_step == source_height / profile.active_height);
        assert(profile.source_y_rem == source_height % profile.active_height);
    } else {
        assert(actual == PS_APP_VIDEO_MODE_ERR_ARGUMENT);
    }
}

void harness_native_profile_compute_all_modes(void)
{
    uint8_t mode = nondet_uchar();
    PsAppVideoModeProfile profile;
    int actual = PsAppVideoMode_ComputeNative(mode, &profile);

    if (mode >= PS_APP_VIDEO_MODE_COUNT) {
        assert(actual == PS_APP_VIDEO_MODE_ERR_ARGUMENT);
    } else {
        assert(actual == PS_APP_VIDEO_MODE_OK);
assert(profile.output_width==mode_widths[mode]);
assert(profile.output_height==mode_heights[mode]);
assert(profile.vic==mode_vics[mode]);
        assert(profile.mode_id == mode);
        assert(profile.active_width == profile.output_width);
        assert(profile.active_height == profile.output_height);
        assert(profile.x_offset == 0U && profile.y_offset == 0U);
        assert(profile.source_x_step == 1U && profile.source_x_rem == 0U);
        assert(profile.source_y_step == 1U && profile.source_y_rem == 0U);
    }
}

static uint8_t timing_clock_matches(uint32_t profile_khz, uint32_t dtd_khz)
{
    uint64_t difference;
    uint64_t scaled_difference;
    uint64_t tolerance;
    if ((profile_khz == 0U) || (dtd_khz == 0U))
        return 0U;
    difference = profile_khz > dtd_khz ?
                 (uint64_t)profile_khz - dtd_khz :
                 (uint64_t)dtd_khz - profile_khz;
    scaled_difference = difference * 1000U;
    tolerance = (uint64_t)dtd_khz *
                ((profile_khz > dtd_khz) ? 5U : 6U);
    return (scaled_difference <= tolerance) ? 1U : 0U;
}

static void set_preferred_profile_timing(PsAppHdmiEdidInfo *sink,
                                         uint8_t mode,
                                         uint32_t dtd_clock_khz)
{
    VideoEdidTiming *timing = &sink->preferred_timing;
    memset(timing, 0, sizeof(*timing));
    timing->pixel_clock_khz = dtd_clock_khz;
    timing->interlaced = 0U;
    timing->sync_type = 3U;
    if (mode == 0U) {
        timing->h_active = 640U; timing->h_blank = 160U;
        timing->h_sync_offset = 16U; timing->h_sync_width = 96U;
        timing->v_active = 480U; timing->v_blank = 45U;
        timing->v_sync_offset = 10U; timing->v_sync_width = 2U;
        timing->hsync_positive = 0U; timing->vsync_positive = 0U;
    } else if (mode == 1U) {
        timing->h_active = 1280U; timing->h_blank = 370U;
        timing->h_sync_offset = 110U; timing->h_sync_width = 40U;
        timing->v_active = 720U; timing->v_blank = 30U;
        timing->v_sync_offset = 5U; timing->v_sync_width = 5U;
        timing->hsync_positive = 1U; timing->vsync_positive = 1U;
    } else if (mode == 2U) {
        timing->h_active = 1920U; timing->h_blank = 280U;
        timing->h_sync_offset = 88U; timing->h_sync_width = 44U;
        timing->v_active = 1080U; timing->v_blank = 45U;
        timing->v_sync_offset = 4U; timing->v_sync_width = 5U;
        timing->hsync_positive = 1U; timing->vsync_positive = 1U;
    } else {
        timing->h_active = 1920U; timing->h_blank = 280U;
        timing->h_sync_offset = 88U; timing->h_sync_width = 44U;
        timing->v_active = 1080U; timing->v_blank = 45U;
        timing->v_sync_offset = 4U; timing->v_sync_width = 5U;
        timing->hsync_positive = 1U; timing->vsync_positive = 1U;
    }
}

void harness_mode_preferred_dtd_clock_all_values(void)
{
    static PsAppHdmiEdidInfo sink;
    VideoEdidSelection selection;
    uint8_t target_mode = nondet_uchar();
    uint32_t dtd_clock_khz = nondet_uint();
    uint8_t preferred_match;
    uint8_t expected_mode;
uint8_t candidate_mode;

    __CPROVER_assume(target_mode < PS_APP_VIDEO_MODE_COUNT);
    memset(&sink, 0, sizeof(sink));
    sink.block_count = 1U;
    sink.base_valid = 1U;
    sink.required_cea_block_index = VIDEO_EDID_NO_BLOCK;
    sink.hdmi_vsdb_present = 1U;
    sink.supported_vic[1] = 1U;
    sink.supported_vic[4] = 1U;
    sink.supported_vic[34] = 1U;
    sink.supported_vic[16] = 1U;
    sink.preferred_timing_valid = 1U;
    set_preferred_profile_timing(&sink, target_mode, dtd_clock_khz);

preferred_match=0U;expected_mode=3U;for(candidate_mode=0U;candidate_mode<PS_APP_VIDEO_MODE_COUNT;++candidate_mode){if(((candidate_mode==target_mode)||(((candidate_mode==2U)||(candidate_mode==3U))&&((target_mode==2U)||(target_mode==3U))))&&(timing_clock_matches(mode_tmds_khz[candidate_mode],dtd_clock_khz)!=0U)){preferred_match=1U;expected_mode=candidate_mode;}}

    assert(PsAppVideoMode_SelectSink(&sink, 0x0fU, &selection) == 1U);
    assert(selection.profile_index == expected_mode);
    assert(selection.selection_reason ==
           ((preferred_match != 0U) ?
            VIDEO_EDID_SELECTION_PREFERRED_DTD :
            VIDEO_EDID_SELECTION_HIGHEST_COMMON));
}

void harness_audio_48k24_intersection_all_reachable_sads(void)
{
    static PsAppHdmiEdidInfo sink;
    VideoEdidSelection selection;
    uint16_t sad_count = nondet_ushort();
    uint16_t index;
    uint8_t expected_channels = 0U;

    __CPROVER_assume(sad_count <= 40U);
    memset(&sink, 0, sizeof(sink));
    sink.block_count = 1U;
    sink.base_valid = 1U;
    sink.required_cea_block_index = VIDEO_EDID_NO_BLOCK;
    sink.hdmi_vsdb_present = 1U;
    sink.supported_vic[1] = 1U;
    sink.basic_audio = nondet_uchar();
    sink.audio_sad_count = sad_count;

    for (index = 0U; index < 40U; ++index) {
        VideoEdidAudioSad *sad = &sink.audio_sads[index];
        sad->format_code = nondet_uchar();
        sad->channels = nondet_uchar();
        sad->sample_rates = nondet_uchar();
        sad->format_specific = nondet_uchar();
        __CPROVER_assume((sad->format_code >= 1U) &&
                         (sad->format_code <= 15U));
        __CPROVER_assume((sad->channels >= 1U) && (sad->channels <= 8U));
        __CPROVER_assume((sad->sample_rates >= 1U) &&
                         (sad->sample_rates <= 0x7fU));
        if (sad->format_code == 1U) {
            __CPROVER_assume((sad->format_specific >= 1U) &&
                             (sad->format_specific <= 7U));
        }
    }

    assert(PsAppVideoMode_SelectSink(&sink, 1U, &selection) == 1U);
    assert(selection.link_protocol == VIDEO_EDID_LINK_HDMI);

    for (index = 0U; index < sad_count; ++index) {
        const VideoEdidAudioSad *sad = &sink.audio_sads[index];
        if ((sad->format_code == 1U) &&
            (sad->channels != 0U) &&
            ((sad->sample_rates & PS_APP_EDID_RATE_48000) != 0U) &&
            ((sad->format_specific & PS_APP_EDID_SAMPLE_SIZE_24) != 0U)) {
            uint8_t channels = (sad->channels < 2U) ? sad->channels : 2U;
            if (channels > expected_channels)
                expected_channels = channels;
        }
    }

    assert(selection.lpcm_channels_by_rate_size[2][2] == expected_channels);
    assert(((selection.lpcm_sample_sizes_by_rate[2] &
             PS_APP_EDID_SAMPLE_SIZE_24) != 0U) ==
           (expected_channels != 0U));
    assert((selection.lpcm_channels_by_rate_size[2][2] >= 2U) ==
           (expected_channels >= 2U));
}
