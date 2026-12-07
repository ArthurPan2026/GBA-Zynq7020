#ifndef PS_APP_HDMI_HPD_LOGIC_H
#define PS_APP_HDMI_HPD_LOGIC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint8_t stable_level;
    uint8_t high_candidate_valid;
    uint8_t reserved[2];
    uint32_t high_candidate_since;
    uint32_t generation;
} PsAppHdmiHpdDebounce;

typedef enum {
    PS_APP_HDMI_HPD_WAITING = 0,
    PS_APP_HDMI_HPD_STABLE = 1,
    PS_APP_HDMI_HPD_RISING = 2,
    PS_APP_HDMI_HPD_FALLING = 3
} PsAppHdmiHpdResult;

/* A falling HPD indication is consumed immediately; only high needs settling. */
void PsAppHdmiHpd_Init(PsAppHdmiHpdDebounce *state,
                       uint8_t initial_level,
                       uint32_t now);
PsAppHdmiHpdResult PsAppHdmiHpd_LowEvent(PsAppHdmiHpdDebounce *state);
PsAppHdmiHpdResult PsAppHdmiHpd_Update(PsAppHdmiHpdDebounce *state,
                                       uint8_t sampled_level,
                                       uint32_t now,
                                       uint32_t high_settle_ticks);

/* Reject EDID capabilities read across an HPD event or generation change. */
uint8_t PsAppHdmiHpd_EdidSnapshotCurrent(uint32_t snapshot_generation,
                                         uint32_t current_generation,
                                         uint8_t hpd_event_pending,
                                         uint8_t sampled_level);

/* Reject video-mode commits made from stale Sink/HPD generations. */
uint8_t PsAppHdmiHpd_ModeRequestCurrent(uint32_t request_sink_generation,
                                        uint32_t current_sink_generation,
                                        uint32_t request_hpd_edge_generation,
                                        uint32_t current_hpd_edge_generation,
                                        uint8_t hpd_low_seen,
                                        uint8_t hpd_pending);

#ifdef __cplusplus
}
#endif

#endif
