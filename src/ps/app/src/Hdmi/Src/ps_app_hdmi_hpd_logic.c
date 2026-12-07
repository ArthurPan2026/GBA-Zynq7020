#include "Hdmi/Inc/ps_app_hdmi_hpd_logic.h"

void PsAppHdmiHpd_Init(PsAppHdmiHpdDebounce *state,
                       uint8_t initial_level,
                       uint32_t now) {
    if (state == 0) {
        return;
    }

    state->stable_level = 0U;
    state->high_candidate_valid = 0U;
    state->reserved[0] = 0U;
    state->reserved[1] = 0U;
    state->high_candidate_since = now;
    state->generation = 0U;
    if (initial_level != 0U) {
        state->high_candidate_valid = 1U;
    }
}

PsAppHdmiHpdResult PsAppHdmiHpd_LowEvent(PsAppHdmiHpdDebounce *state) {
    if (state == 0) {
        return PS_APP_HDMI_HPD_WAITING;
    }

    state->high_candidate_valid = 0U;
    if (state->stable_level == 0U) {
        return PS_APP_HDMI_HPD_STABLE;
    }

    state->stable_level = 0U;
    state->generation++;
    return PS_APP_HDMI_HPD_FALLING;
}

PsAppHdmiHpdResult PsAppHdmiHpd_Update(PsAppHdmiHpdDebounce *state,
                                       uint8_t sampled_level,
                                       uint32_t now,
                                       uint32_t high_settle_ticks) {
    if (state == 0) {
        return PS_APP_HDMI_HPD_WAITING;
    }
    if (sampled_level == 0U) {
        return PsAppHdmiHpd_LowEvent(state);
    }

    if (state->stable_level != 0U) {
        state->high_candidate_valid = 0U;
        return PS_APP_HDMI_HPD_STABLE;
    }

    if (state->high_candidate_valid == 0U) {
        state->high_candidate_valid = 1U;
        state->high_candidate_since = now;
        return PS_APP_HDMI_HPD_WAITING;
    }

    if ((uint32_t)(now - state->high_candidate_since) < high_settle_ticks) {
        return PS_APP_HDMI_HPD_WAITING;
    }

    state->stable_level = 1U;
    state->high_candidate_valid = 0U;
    state->generation++;
    return PS_APP_HDMI_HPD_RISING;
}

uint8_t PsAppHdmiHpd_EdidSnapshotCurrent(uint32_t snapshot_generation,
                                         uint32_t current_generation,
                                         uint8_t hpd_event_pending,
                                         uint8_t sampled_level) {
    return ((snapshot_generation == current_generation) &&
            (hpd_event_pending == 0U) && (sampled_level != 0U)) ? 1U : 0U;
}

uint8_t PsAppHdmiHpd_ModeRequestCurrent(uint32_t request_sink_generation,
                                        uint32_t current_sink_generation,
                                        uint32_t request_hpd_edge_generation,
                                        uint32_t current_hpd_edge_generation,
                                        uint8_t hpd_low_seen,
                                        uint8_t hpd_pending) {
    return ((request_sink_generation == current_sink_generation) &&
            (request_hpd_edge_generation == current_hpd_edge_generation) &&
            (hpd_low_seen == 0U) && (hpd_pending == 0U)) ? 1U : 0U;
}
