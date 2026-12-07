#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "Hdmi/Inc/ps_app_hdmi_hpd_logic.h"

extern uint8_t nondet_uchar(void);
extern uint32_t nondet_uint(void);

typedef enum {
    PS_FSM_DISCONNECTED = 0U,
    PS_FSM_HPD_SETTLING = 1U,
    PS_FSM_EDID_READING = 2U,
    PS_FSM_SINK_READY = 3U,
    PS_FSM_MODE_PENDING = 4U,
    PS_FSM_MODE_COMMITTED = 5U,
    PS_FSM_ACTIVE = 6U,
    PS_FSM_SAFE_FALLBACK = 7U,
    PS_FSM_STATE_COUNT = 8U
} PsFormalHdmiPhase;

typedef struct {
    PsFormalHdmiPhase phase;
    PsAppHdmiHpdDebounce debounce;
    uint8_t hpd_level;
    uint8_t hpd_pending;
    uint8_t hpd_low_seen;
    uint8_t sink_valid;
    uint8_t mode_apply_pending;
    uint8_t mode_commit_sent;
    uint8_t present_enable;
    uint32_t hpd_edge_generation;
    uint32_t sink_generation;
    uint32_t snapshot_edge_generation;
    uint32_t sink_caps_generation;
    uint32_t sink_caps_edge_generation;
    uint32_t request_sink_generation;
    uint32_t request_hpd_edge_generation;
} PsFormalHdmiState;

typedef struct {
    uint8_t irq_event;
    uint8_t irq_pin_level;
    uint8_t service_tick;
    uint8_t sampled_hpd_level;
    uint8_t edid_begin;
    uint8_t edid_complete;
    uint8_t edid_success;
    uint8_t mode_request;
    uint8_t commit_start;
    uint8_t hardware_complete;
    uint8_t hardware_success;
    uint8_t hardware_mode_matches;
    uint32_t now_tick;
    uint32_t settle_ticks;
} PsFormalHdmiInput;

typedef struct {
    uint8_t published_now;
    uint8_t commit_authorized_now;
    uint8_t presentation_enabled_now;
} PsFormalHdmiProofEvents;

static void assume_boolean(uint8_t value)
{
    __CPROVER_assume(value <= 1U);
}

static void assert_invariants(const PsFormalHdmiState *state)
{
    assert(state->phase < PS_FSM_STATE_COUNT);
    assert(state->debounce.stable_level <= 1U);
    assert(state->debounce.high_candidate_valid <= 1U);
    assert(state->hpd_level <= 1U);
assert(state->hpd_level==state->debounce.stable_level);
    assert(state->hpd_pending <= 1U);
    assert(state->hpd_low_seen <= 1U);
    assert(state->sink_valid <= 1U);
    assert(state->mode_apply_pending <= 1U);
    assert(state->mode_commit_sent <= 1U);
    assert(state->present_enable <= 1U);
    assert((state->sink_valid == 0U) || (state->hpd_level == 1U && state->debounce.stable_level == 1U));
    assert((state->mode_apply_pending == 0U) ||
           (state->sink_valid != 0U));
    assert((state->mode_commit_sent == 0U) ||
           (state->mode_apply_pending != 0U));
    assert((state->present_enable == 0U) || (state->sink_valid != 0U));
}

static void clear_mode_request(PsFormalHdmiState *state)
{
    state->mode_apply_pending = 0U;
    state->mode_commit_sent = 0U;
    state->present_enable = 0U;
}

static void clear_sink(PsFormalHdmiState *state)
{
    state->sink_valid = 0U;
    clear_mode_request(state);
}

static void ps_formal_hdmi_step(PsFormalHdmiState *state,
                                const PsFormalHdmiInput *input,
                                PsFormalHdmiProofEvents *events)
{
    PsAppHdmiHpdResult hpd_result;
    uint8_t snapshot_current;
    uint8_t request_current;

    uint8_t early_return = 0U;
    memset(events, 0, sizeof(*events));

    /* Abstract the GPIO ISR edge capture; production increments on low edges. */
    if (input->irq_event != 0U) {
        state->hpd_pending = 1U;
        if (input->irq_pin_level == 0U) {
            state->hpd_edge_generation++;
            state->hpd_low_seen = 1U;
        }
    }

    if (input->service_tick != 0U) {
        uint8_t low_event = state->hpd_low_seen;
        state->hpd_low_seen = 0U;
        hpd_result = (low_event != 0U) ?
            PsAppHdmiHpd_LowEvent(&state->debounce) :
            PsAppHdmiHpd_Update(&state->debounce,
                                input->sampled_hpd_level,
                                input->now_tick,
                                input->settle_ticks);

        if (hpd_result == PS_APP_HDMI_HPD_FALLING) {
            state->hpd_level = 0U;
            state->sink_generation = state->debounce.generation;
            clear_sink(state);
            state->phase = PS_FSM_DISCONNECTED;
            early_return = 1U;
        } else if (hpd_result == PS_APP_HDMI_HPD_RISING) {
            state->hpd_level = 1U;
            state->sink_generation = state->debounce.generation;
            clear_sink(state);
            state->snapshot_edge_generation = state->hpd_edge_generation;
            state->phase = PS_FSM_EDID_READING;
        } else if (hpd_result == PS_APP_HDMI_HPD_WAITING) {
            state->hpd_level = state->debounce.stable_level;
            state->phase = PS_FSM_HPD_SETTLING;
            early_return = 1U;
        } else {
            state->hpd_level = state->debounce.stable_level;
if(state->hpd_level==0U){
state->phase=PS_FSM_DISCONNECTED;
early_return=1U;
}
        }
        state->hpd_pending = 0U;
    }

    if (early_return == 0U) {
    if ((input->edid_begin != 0U) && (state->hpd_level != 0U) &&
        (state->hpd_pending == 0U) && (state->hpd_low_seen == 0U)) {
        state->snapshot_edge_generation = state->hpd_edge_generation;
        state->phase = PS_FSM_EDID_READING;
    }

    if (input->edid_complete != 0U) {
        snapshot_current = PsAppHdmiHpd_EdidSnapshotCurrent(
            state->snapshot_edge_generation,
            state->hpd_edge_generation,
            (uint8_t)((state->hpd_pending != 0U) ||
                      (state->hpd_low_seen != 0U)),
            input->sampled_hpd_level);
        if ((input->edid_success != 0U) && (snapshot_current != 0U) && (state->hpd_level != 0U)) {
            state->sink_valid = 1U;
            state->sink_caps_generation = state->sink_generation;
            state->sink_caps_edge_generation = state->snapshot_edge_generation;
            state->phase = PS_FSM_SINK_READY;
            events->published_now = 1U;
            assert(PsAppHdmiHpd_EdidSnapshotCurrent(
                state->snapshot_edge_generation,
                state->hpd_edge_generation,
                (uint8_t)((state->hpd_pending != 0U) ||
                          (state->hpd_low_seen != 0U)),
                input->sampled_hpd_level) != 0U);
        }
    }

    if (input->mode_request != 0U) {
        request_current = PsAppHdmiHpd_ModeRequestCurrent(
            state->sink_caps_generation, state->sink_generation,
            state->sink_caps_edge_generation, state->hpd_edge_generation,
            state->hpd_low_seen, state->hpd_pending);
        if ((state->sink_valid != 0U) && (state->hpd_level != 0U) &&
            (request_current != 0U)) {
            state->request_sink_generation = state->sink_caps_generation;
            state->request_hpd_edge_generation =
                state->sink_caps_edge_generation;
            state->mode_apply_pending = 1U;
            state->mode_commit_sent = 0U;
            state->phase = PS_FSM_MODE_PENDING;
        }
    }

    if ((input->commit_start != 0U) &&
        (state->mode_apply_pending != 0U)) {
        request_current = PsAppHdmiHpd_ModeRequestCurrent(
            state->request_sink_generation, state->sink_generation,
            state->request_hpd_edge_generation, state->hpd_edge_generation,
            state->hpd_low_seen, state->hpd_pending);
        if (request_current != 0U) {
            state->mode_commit_sent = 1U;
            state->phase = PS_FSM_MODE_COMMITTED;
            events->commit_authorized_now = 1U;
            assert(PsAppHdmiHpd_ModeRequestCurrent(
                state->request_sink_generation, state->sink_generation,
                state->request_hpd_edge_generation,
                state->hpd_edge_generation, state->hpd_low_seen,
                state->hpd_pending) != 0U);
        } else {
            clear_mode_request(state);
            state->phase = PS_FSM_SAFE_FALLBACK;
        }
    }

    if ((input->hardware_complete != 0U) &&
        (state->mode_commit_sent != 0U)) {
        request_current = PsAppHdmiHpd_ModeRequestCurrent(
            state->request_sink_generation, state->sink_generation,
            state->request_hpd_edge_generation, state->hpd_edge_generation,
            state->hpd_low_seen, state->hpd_pending);
        if ((input->hardware_success != 0U) &&
            (input->hardware_mode_matches != 0U) &&
            (request_current != 0U)) {
            state->mode_apply_pending = 0U;
            state->mode_commit_sent = 0U;
            state->present_enable = 1U;
            state->phase = PS_FSM_ACTIVE;
            events->presentation_enabled_now = 1U;
            assert(state->sink_valid != 0U);
            assert(state->hpd_level != 0U);
            assert(PsAppHdmiHpd_ModeRequestCurrent(
                state->request_sink_generation, state->sink_generation,
                state->request_hpd_edge_generation,
                state->hpd_edge_generation, state->hpd_low_seen,
                state->hpd_pending) != 0U);
        } else if (request_current == 0U) {
            clear_mode_request(state);
            state->phase = PS_FSM_SAFE_FALLBACK;
        }
    }
}
}

static void assume_input_domain(const PsFormalHdmiInput *input)
{
    assume_boolean(input->irq_event);
    assume_boolean(input->irq_pin_level);
    assume_boolean(input->service_tick);
    assume_boolean(input->sampled_hpd_level);
    assume_boolean(input->edid_begin);
    assume_boolean(input->edid_complete);
    assume_boolean(input->edid_success);
    assume_boolean(input->mode_request);
    assume_boolean(input->commit_start);
    assume_boolean(input->hardware_complete);
    assume_boolean(input->hardware_success);
    assume_boolean(input->hardware_mode_matches);
}

void harness_ps_hdmi_fsm_initial_state(void)
{
    PsFormalHdmiState state;
    memset(&state, 0, sizeof(state));
    state.phase = PS_FSM_DISCONNECTED;
    state.hpd_pending = 1U;
    PsAppHdmiHpd_Init(&state.debounce, 0U, 0U);
    assert_invariants(&state);
}

void harness_ps_hdmi_fsm_inductive_step(void)
{
    PsFormalHdmiState state;
    PsFormalHdmiInput input;
    PsFormalHdmiProofEvents events;

    state.phase = (PsFormalHdmiPhase)nondet_uchar();
    state.debounce.stable_level = nondet_uchar();
    state.debounce.high_candidate_valid = nondet_uchar();
    state.debounce.reserved[0] = nondet_uchar();
    state.debounce.reserved[1] = nondet_uchar();
    state.debounce.high_candidate_since = nondet_uint();
    state.debounce.generation = nondet_uint();
    state.hpd_level = nondet_uchar();
    state.hpd_pending = nondet_uchar();
    state.hpd_low_seen = nondet_uchar();
    state.sink_valid = nondet_uchar();
    state.mode_apply_pending = nondet_uchar();
    state.mode_commit_sent = nondet_uchar();
    state.present_enable = nondet_uchar();
    state.hpd_edge_generation = nondet_uint();
    state.sink_generation = nondet_uint();
    state.snapshot_edge_generation = nondet_uint();
    state.sink_caps_generation = nondet_uint();
    state.sink_caps_edge_generation = nondet_uint();
    state.request_sink_generation = nondet_uint();
    state.request_hpd_edge_generation = nondet_uint();

    __CPROVER_assume(state.phase < PS_FSM_STATE_COUNT);
    __CPROVER_assume(state.debounce.stable_level <= 1U);
    __CPROVER_assume(state.debounce.high_candidate_valid <= 1U);
__CPROVER_assume(state.hpd_level==state.debounce.stable_level);
    __CPROVER_assume(state.hpd_level <= 1U);
    __CPROVER_assume(state.hpd_pending <= 1U);
    __CPROVER_assume(state.hpd_low_seen <= 1U);
    __CPROVER_assume(state.sink_valid <= 1U);
    __CPROVER_assume(state.mode_apply_pending <= 1U);
    __CPROVER_assume(state.mode_commit_sent <= 1U);
    __CPROVER_assume(state.present_enable <= 1U);
    __CPROVER_assume((state.sink_valid == 0U) || (state.hpd_level == 1U && state.debounce.stable_level == 1U));
    __CPROVER_assume((state.mode_apply_pending == 0U) ||
                     (state.sink_valid != 0U));
    __CPROVER_assume((state.mode_commit_sent == 0U) ||
                     (state.mode_apply_pending != 0U));
    __CPROVER_assume((state.present_enable == 0U) ||
                     (state.sink_valid != 0U));

    input.irq_event = nondet_uchar();
    input.irq_pin_level = nondet_uchar();
    input.service_tick = nondet_uchar();
    input.sampled_hpd_level = nondet_uchar();
    input.edid_begin = nondet_uchar();
    input.edid_complete = nondet_uchar();
    input.edid_success = nondet_uchar();
    input.mode_request = nondet_uchar();
    input.commit_start = nondet_uchar();
    input.hardware_complete = nondet_uchar();
    input.hardware_success = nondet_uchar();
    input.hardware_mode_matches = nondet_uchar();
    input.now_tick = nondet_uint();
    input.settle_ticks = nondet_uint();
    assume_input_domain(&input);

    assert_invariants(&state);
    ps_formal_hdmi_step(&state, &input, &events);
    assert_invariants(&state);
    assert((events.published_now == 0U) ||
           (events.published_now == 1U));
    assert((events.commit_authorized_now == 0U) ||
           (events.commit_authorized_now == 1U));
    assert((events.presentation_enabled_now == 0U) ||
           (events.presentation_enabled_now == 1U));

    if ((input.service_tick != 0U) && (state.hpd_level == 0U)) {
        assert(state.present_enable == 0U);
        assert(state.mode_apply_pending == 0U);
        assert(state.mode_commit_sent == 0U);
        assert(state.sink_valid == 0U);
    }
}

void harness_ps_hdmi_fsm_discards_low_pulse_during_edid(void)
{
    PsFormalHdmiState state;
    PsFormalHdmiInput input;
    PsFormalHdmiProofEvents events;

    memset(&state, 0, sizeof(state));
    state.phase = PS_FSM_EDID_READING;
    state.hpd_level = 1U;
    state.hpd_edge_generation = 0x2aU;
    state.snapshot_edge_generation = 0x2aU;
    state.sink_generation = 7U;
    state.sink_caps_generation = 7U;
    state.sink_caps_edge_generation = 0x2aU;
    PsAppHdmiHpd_Init(&state.debounce, 1U, 0U);

    memset(&input, 0, sizeof(input));
    input.irq_event = 1U;
    input.irq_pin_level = 0U; /* HPD low pulse is captured by the GPIO ISR. */
    input.sampled_hpd_level = 1U; /* The pin has returned high before read ends. */
    input.edid_complete = 1U;
    input.edid_success = 1U;
    input.mode_request = 1U;
    input.commit_start = 1U;
    input.hardware_complete = 1U;
    input.hardware_success = 1U;
    input.hardware_mode_matches = 1U;

    ps_formal_hdmi_step(&state, &input, &events);
    assert(state.hpd_edge_generation == 0x2bU);
    assert(state.hpd_pending == 1U);
    assert(state.hpd_low_seen == 1U);
    assert(events.published_now == 0U);
    assert(state.sink_valid == 0U);
    assert(state.mode_apply_pending == 0U);
    assert(state.mode_commit_sent == 0U);
    assert(state.present_enable == 0U);
    assert(events.commit_authorized_now == 0U);
    assert(events.presentation_enabled_now == 0U);
}
