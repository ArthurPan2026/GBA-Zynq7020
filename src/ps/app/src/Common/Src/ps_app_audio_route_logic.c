#include "Common/Inc/ps_app_audio_route_logic.h"

static uint8_t PsAppAudioRouteLogic_PathValid(uint8_t path) {
    return (uint8_t)((path == (uint8_t)PS_APP_AUDIO_PATH_I2S_CODEC) ||
                     (path == (uint8_t)PS_APP_AUDIO_PATH_HDMI) ||
                     (path == (uint8_t)PS_APP_AUDIO_PATH_BOTH));
}

void PsAppAudioRouteLogic_Init(PsAppAudioRouteState *state, uint8_t default_path) {
    if (state == 0) {
        return;
    }
    if (PsAppAudioRouteLogic_PathValid(default_path) == 0U) {
        default_path = (uint8_t)PS_APP_AUDIO_PATH_I2S_CODEC;
    }
    state->active_path = default_path;
    state->requested_path = default_path;
    state->status = (uint8_t)PS_APP_AUDIO_ROUTE_IDLE;
    state->reserved = 0U;
    state->last_error = (uint32_t)PS_APP_AUDIO_ROUTE_ERROR_NONE;
}

PsAppAudioRouteResult PsAppAudioRouteLogic_Request(PsAppAudioRouteState *state,
                                                    uint8_t requested_path) {
    if ((state == 0) || (PsAppAudioRouteLogic_PathValid(requested_path) == 0U)) {
        return PS_APP_AUDIO_ROUTE_RESULT_INVALID;
    }
    if ((state->status == (uint8_t)PS_APP_AUDIO_ROUTE_PENDING) ||
        (state->status == (uint8_t)PS_APP_AUDIO_ROUTE_SWITCHING)) {
        return PS_APP_AUDIO_ROUTE_RESULT_BUSY;
    }

    state->requested_path = requested_path;
    state->last_error = (uint32_t)PS_APP_AUDIO_ROUTE_ERROR_NONE;
    if (requested_path == state->active_path) {
        state->status = (uint8_t)PS_APP_AUDIO_ROUTE_IDLE;
    } else {
        state->status = (uint8_t)PS_APP_AUDIO_ROUTE_PENDING;
    }
    return PS_APP_AUDIO_ROUTE_RESULT_OK;
}

uint8_t PsAppAudioRouteLogic_IsTransitionInProgress(const PsAppAudioRouteState *state) {
    if (state == 0) {
        return 0U;
    }
    return (uint8_t)((state->status == (uint8_t)PS_APP_AUDIO_ROUTE_PENDING) ||
                     (state->status == (uint8_t)PS_APP_AUDIO_ROUTE_SWITCHING));
}

uint16_t PsAppAudioRouteLogic_VolumeToGainQ15(uint8_t volume_percent) {
    uint32_t volume = (uint32_t)volume_percent;

    if (volume > 100U) {
        volume = 100U;
    }
    return (uint16_t)((volume * 32768U + 50U) / 100U);
}

/* Only touch endpoints whose membership changes. A direct single-to-single
 * switch closes the old endpoint first. Undo partial changes in reverse. */
PsAppAudioRouteError PsAppAudioRouteLogic_Transition(uint8_t old, uint8_t next,
                                                       PsAudioApply apply, void *ctx) {
    if (!apply || !PsAppAudioRouteLogic_PathValid(old) ||
        !PsAppAudioRouteLogic_PathValid(next)) return PS_APP_AUDIO_ROUTE_ERROR_INVALID;
    if (old==next) return PS_APP_AUDIO_ROUTE_ERROR_NONE;
    uint8_t both=PS_APP_AUDIO_PATH_BOTH;
    uint8_t first=old==both ? (next^1U) : next==both ? (old^1U) : old;
    if (apply(ctx,next,first)) {
        if (apply(ctx,old,first)) return PS_APP_AUDIO_ROUTE_ERROR_ROLLBACK;
        return PS_APP_AUDIO_ROUTE_ERROR_SELECT_TARGET;
    }
    if (old!=both && next!=both && apply(ctx,next,next)) {
        int failed=apply(ctx,old,next);
        if (apply(ctx,old,old) || failed) return PS_APP_AUDIO_ROUTE_ERROR_ROLLBACK;
        return PS_APP_AUDIO_ROUTE_ERROR_SELECT_TARGET;
    }
    return PS_APP_AUDIO_ROUTE_ERROR_NONE;
}

const char *PsAppAudioRouteLogic_PathName(uint8_t path) {
    switch (path) {
        case PS_APP_AUDIO_PATH_I2S_CODEC: return "I2S";
        case PS_APP_AUDIO_PATH_HDMI: return "HDMI";
        case PS_APP_AUDIO_PATH_BOTH: return "BOTH";
        default: return "UNKNOWN";
    }
}

const char *PsAppAudioRouteLogic_StatusName(uint8_t status) {
    switch (status) {
        case PS_APP_AUDIO_ROUTE_IDLE: return "idle";
        case PS_APP_AUDIO_ROUTE_PENDING: return "pending";
        case PS_APP_AUDIO_ROUTE_SWITCHING: return "switching";
        case PS_APP_AUDIO_ROUTE_FAILED: return "failed";
        default: return "unknown";
    }
}
