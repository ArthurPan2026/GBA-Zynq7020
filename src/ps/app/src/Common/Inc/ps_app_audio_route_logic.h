#ifndef PS_APP_AUDIO_ROUTE_LOGIC_H
#define PS_APP_AUDIO_ROUTE_LOGIC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    PS_APP_AUDIO_PATH_I2S_CODEC = 0U,
    PS_APP_AUDIO_PATH_HDMI = 1U,
    PS_APP_AUDIO_PATH_BOTH = 2U
} PsAppAudioPath;

typedef enum {
    PS_APP_AUDIO_ROUTE_IDLE = 0U,
    PS_APP_AUDIO_ROUTE_PENDING = 1U,
    PS_APP_AUDIO_ROUTE_SWITCHING = 2U,
    PS_APP_AUDIO_ROUTE_FAILED = 3U
} PsAppAudioRouteStatus;

typedef enum {
    PS_APP_AUDIO_ROUTE_ERROR_NONE = 0U,
    PS_APP_AUDIO_ROUTE_ERROR_INVALID = 1U,
    PS_APP_AUDIO_ROUTE_ERROR_MUTE_OLD = 2U,
    PS_APP_AUDIO_ROUTE_ERROR_MUTE_TARGET = 3U,
    PS_APP_AUDIO_ROUTE_ERROR_SELECT_TARGET = 4U,
    PS_APP_AUDIO_ROUTE_ERROR_SET_LEVEL = 5U,
    PS_APP_AUDIO_ROUTE_ERROR_UNMUTE_TARGET = 6U,
    PS_APP_AUDIO_ROUTE_ERROR_ROLLBACK = 7U
} PsAppAudioRouteError;

typedef enum {
    PS_APP_AUDIO_ROUTE_RESULT_OK = 0U,
    PS_APP_AUDIO_ROUTE_RESULT_INVALID = 1U,
    PS_APP_AUDIO_ROUTE_RESULT_BUSY = 2U
} PsAppAudioRouteResult;

typedef struct {
    uint8_t active_path;
    uint8_t requested_path;
    uint8_t status;
    uint8_t reserved;
    uint32_t last_error;
} PsAppAudioRouteState;

typedef int (*PsAudioApply)(void *context, uint8_t route, uint8_t path);

/* Bits 0..1 select the route. Preserve v1 single-output values 0 and 1.
 * Bit 2 selects dual-mode keys. Bits 3 and 4 are independent user mutes. */
static inline unsigned PsAudioKeys(unsigned route, unsigned flags) {
    return route == PS_APP_AUDIO_PATH_BOTH ? ((flags >> 2) & 1U) : route;
}
static inline unsigned PsAudioFlagsValid(unsigned flags) {
    return flags < 32U && (flags & 3U) <= PS_APP_AUDIO_PATH_BOTH;
}
void PsAppAudioRouteLogic_Init(PsAppAudioRouteState *state, uint8_t default_path);
PsAppAudioRouteResult PsAppAudioRouteLogic_Request(PsAppAudioRouteState *state,
                                                    uint8_t requested_path);
uint8_t PsAppAudioRouteLogic_IsTransitionInProgress(const PsAppAudioRouteState *state);
PsAppAudioRouteError PsAppAudioRouteLogic_Transition(uint8_t old_route, uint8_t next,
                                                       PsAudioApply apply, void *context);
/* Maps 0-100% to linear HDMI amplitude in Q15; values above 100 are clamped. */
uint16_t PsAppAudioRouteLogic_VolumeToGainQ15(uint8_t volume_percent);
const char *PsAppAudioRouteLogic_PathName(uint8_t path);
const char *PsAppAudioRouteLogic_StatusName(uint8_t status);

#ifdef __cplusplus
}
#endif
#endif
