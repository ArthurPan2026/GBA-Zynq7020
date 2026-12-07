#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "Hdmi/Inc/ps_app_hdmi_hpd_logic.h"
#include "Video/Lib/Inc/video_edid.h"

typedef struct {
    uint8_t base_block[VIDEO_EDID_BLOCK_SIZE];
    uint8_t hpd_event_pending;
    uint8_t hpd_level;
    uint32_t sink_generation;
    uint32_t hpd_edge_generation;
    uint32_t accepted_mode_commits;
    VideoEdidSinkCaps published_caps;
} FakeEdidLink;

static void make_valid_base_edid(uint8_t block[VIDEO_EDID_BLOCK_SIZE]) {
    uint32_t sum = 0U;
    uint32_t index;

    memset(block, 0, VIDEO_EDID_BLOCK_SIZE);
    block[0] = 0x00U;
    memset(&block[1], 0xff, 6U);
    block[7] = 0x00U;
    block[18] = 1U;
    block[19] = 4U;
    block[126] = 0U;
    for (index = 0U; index < 127U; ++index) {
        sum += block[index];
    }
    block[127] = (uint8_t)(0U - sum);
}

static int fake_read_block_with_hpd_low(void *context,
                                        uint8_t block_index,
                                        uint8_t block[VIDEO_EDID_BLOCK_SIZE]) {
    FakeEdidLink *link = (FakeEdidLink *)context;
    assert(link != NULL);
    assert(block_index == 0U);
    memcpy(block, link->base_block, VIDEO_EDID_BLOCK_SIZE);

    /* Model a low pulse during the callback, with HPD high again at return. */
    link->hpd_level = 0U;
    link->hpd_edge_generation++;
    link->hpd_event_pending = 1U;
    link->hpd_level = 1U;
    return 0;
}

static void test_low_edge_during_edid_read_discards_snapshot(void) {
    FakeEdidLink link;
    VideoEdidReader reader;
    VideoEdidSinkCaps candidate;
    VideoEdidStatus status;
    uint32_t snapshot_edge_generation;

    memset(&link, 0, sizeof(link));
    memset(&candidate, 0, sizeof(candidate));
    link.sink_generation = 7U;
    link.hpd_level = 1U;
    snapshot_edge_generation = link.hpd_edge_generation;
    make_valid_base_edid(link.base_block);
    reader.read_block = fake_read_block_with_hpd_low;
    reader.context = &link;

    status = VideoEdid_ReadSink(&reader, &candidate);
    assert(status == VIDEO_EDID_STATUS_OK);
    assert(candidate.base_valid == 1U);
    assert(link.sink_generation == 7U);
    assert(link.hpd_edge_generation == snapshot_edge_generation + 1U);
    assert(link.hpd_event_pending == 1U);

    if (PsAppHdmiHpd_EdidSnapshotCurrent(
            snapshot_edge_generation, link.hpd_edge_generation,
            link.hpd_event_pending, link.hpd_level) != 0U) {
        link.published_caps = candidate;
        link.accepted_mode_commits++;
    }

    assert(link.published_caps.base_valid == 0U);
    assert(link.accepted_mode_commits == 0U);
}

static void test_falling_edge_is_immediate(void) {
    PsAppHdmiHpdDebounce state;
    PsAppHdmiHpd_Init(&state, 1U, 0U);
    assert(state.stable_level == 0U);
    assert(PsAppHdmiHpd_Update(&state, 1U, 0U, 50U) == PS_APP_HDMI_HPD_WAITING);
    assert(PsAppHdmiHpd_Update(&state, 1U, 50U, 50U) == PS_APP_HDMI_HPD_RISING);
    assert(PsAppHdmiHpd_Update(&state, 0U, 51U, 50U) == PS_APP_HDMI_HPD_FALLING);
    assert(state.stable_level == 0U && state.generation == 2U);
}

static void test_high_level_must_settle_before_edid_read(void) {
    PsAppHdmiHpdDebounce state;
    PsAppHdmiHpd_Init(&state, 1U, 10U);
    assert(PsAppHdmiHpd_Update(&state, 1U, 59U, 50U) == PS_APP_HDMI_HPD_WAITING);
    assert(PsAppHdmiHpd_Update(&state, 1U, 60U, 50U) == PS_APP_HDMI_HPD_RISING);
    assert(PsAppHdmiHpd_Update(&state, 1U, 61U, 50U) == PS_APP_HDMI_HPD_STABLE);
}

static void test_low_pulse_event_is_not_lost_when_current_pin_is_high(void) {
    PsAppHdmiHpdDebounce state;
    PsAppHdmiHpd_Init(&state, 0U, 0U);
    assert(PsAppHdmiHpd_Update(&state, 1U, 0U, 10U) == PS_APP_HDMI_HPD_WAITING);
    assert(PsAppHdmiHpd_LowEvent(&state) == PS_APP_HDMI_HPD_STABLE);
    assert(PsAppHdmiHpd_Update(&state, 1U, 20U, 10U) == PS_APP_HDMI_HPD_WAITING);
    assert(PsAppHdmiHpd_Update(&state, 1U, 30U, 10U) == PS_APP_HDMI_HPD_RISING);
    assert(state.generation == 1U);
}

static void test_low_pulse_invalidates_previous_sink_before_reconnect(void) {
    PsAppHdmiHpdDebounce state;
    PsAppHdmiHpd_Init(&state, 0U, 0U);
    assert(PsAppHdmiHpd_Update(&state, 1U, 0U, 1U) == PS_APP_HDMI_HPD_WAITING);
    assert(PsAppHdmiHpd_Update(&state, 1U, 1U, 1U) == PS_APP_HDMI_HPD_RISING);
    assert(PsAppHdmiHpd_LowEvent(&state) == PS_APP_HDMI_HPD_FALLING);
    assert(state.stable_level == 0U && state.generation == 2U);
    assert(PsAppHdmiHpd_Update(&state, 1U, 10U, 10U) == PS_APP_HDMI_HPD_WAITING);
    assert(PsAppHdmiHpd_Update(&state, 1U, 20U, 10U) == PS_APP_HDMI_HPD_RISING);
    assert(state.generation == 3U);
}

static void test_high_settle_timer_handles_tick_wraparound(void) {
    PsAppHdmiHpdDebounce state;
    PsAppHdmiHpd_Init(&state, 1U, UINT32_MAX - 49U);
    assert(PsAppHdmiHpd_Update(&state, 1U, 50U, 100U) == PS_APP_HDMI_HPD_RISING);
    assert(state.stable_level == 1U);
}

int main(void) {
    test_low_edge_during_edid_read_discards_snapshot();
    test_falling_edge_is_immediate();
    test_high_level_must_settle_before_edid_read();
    test_low_pulse_event_is_not_lost_when_current_pin_is_high();
    test_low_pulse_invalidates_previous_sink_before_reconnect();
    test_high_settle_timer_handles_tick_wraparound();
    puts("TEST_PASS: HDMI HPD edge and high-settle policy");
    return 0;
}
