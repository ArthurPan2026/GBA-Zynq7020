#include <assert.h>
#include <stdint.h>

#include "Hdmi/Inc/ps_app_hdmi_hpd_logic.h"

extern uint8_t nondet_uchar(void);
extern uint32_t nondet_uint(void);

void harness_hpd_update_all_inputs(void)
{
    PsAppHdmiHpdDebounce state;
    uint8_t old_stable;
    uint8_t old_candidate;
    uint32_t old_since;
    uint32_t old_generation;
    uint8_t sample = nondet_uchar();
    uint32_t now = nondet_uint();
    uint32_t settle = nondet_uint();
    PsAppHdmiHpdResult result;
    uint32_t elapsed;

    state.stable_level = nondet_uchar();
    state.high_candidate_valid = nondet_uchar();
    state.reserved[0] = nondet_uchar();
    state.reserved[1] = nondet_uchar();
    state.high_candidate_since = nondet_uint();
    state.generation = nondet_uint();
    old_stable = state.stable_level;
    old_candidate = state.high_candidate_valid;
    old_since = state.high_candidate_since;
    old_generation = state.generation;
    elapsed = now - old_since;

    result = PsAppHdmiHpd_Update(&state, sample, now, settle);
    if (sample == 0U) {
        assert(state.stable_level == 0U);
        assert(state.high_candidate_valid == 0U);
        assert(state.generation ==
               old_generation + ((old_stable != 0U) ? 1U : 0U));
        assert(result == ((old_stable != 0U) ?
                          PS_APP_HDMI_HPD_FALLING :
                          PS_APP_HDMI_HPD_STABLE));
    } else if (old_stable != 0U) {
        assert(state.stable_level == old_stable);
        assert(state.high_candidate_valid == 0U);
        assert(state.generation == old_generation);
        assert(result == PS_APP_HDMI_HPD_STABLE);
    } else if (old_candidate == 0U) {
        assert(state.stable_level == 0U);
        assert(state.high_candidate_valid == 1U);
        assert(state.high_candidate_since == now);
        assert(state.generation == old_generation);
        assert(result == PS_APP_HDMI_HPD_WAITING);
    } else if (elapsed < settle) {
        assert(state.stable_level == 0U);
        assert(state.high_candidate_valid == old_candidate);
        assert(state.high_candidate_since == old_since);
        assert(state.generation == old_generation);
        assert(result == PS_APP_HDMI_HPD_WAITING);
    } else {
        assert(state.stable_level == 1U);
        assert(state.high_candidate_valid == 0U);
        assert(state.generation == old_generation + 1U);
        assert(result == PS_APP_HDMI_HPD_RISING);
    }
}

void harness_hpd_freshness_guards_all_generations(void)
{
    uint32_t snapshot = nondet_uint();
    uint32_t current = nondet_uint();
    uint32_t request_sink = nondet_uint();
    uint32_t sink = nondet_uint();
    uint32_t request_edge = nondet_uint();
    uint32_t edge = nondet_uint();
    uint8_t pending = nondet_uchar();
    uint8_t sampled = nondet_uchar();
    uint8_t low_seen = nondet_uchar();
    uint8_t mode_pending = nondet_uchar();
    uint8_t snapshot_current;
    uint8_t mode_current;

    snapshot_current = PsAppHdmiHpd_EdidSnapshotCurrent(
        snapshot, current, pending, sampled);
    assert(snapshot_current ==
           ((snapshot == current && pending == 0U && sampled != 0U) ? 1U : 0U));

    mode_current = PsAppHdmiHpd_ModeRequestCurrent(
        request_sink, sink, request_edge, edge, low_seen, mode_pending);
    assert(mode_current ==
           ((request_sink == sink && request_edge == edge &&
             low_seen == 0U && mode_pending == 0U) ? 1U : 0U));
}
