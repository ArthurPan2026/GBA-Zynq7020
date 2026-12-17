#ifndef PS_LED_POLICY_H
#define PS_LED_POLICY_H
#include <stdint.h>
#include "Common/Inc/ps_settings.h"
enum { CART_IDLE, CART_WRITE, CART_OK, CART_FAILURE };
typedef struct {
    unsigned mode, brightness, ms, game, loading, progress, cart, test;
    unsigned volume_bar, volume, level, video_ok, frames, audio_ok;
    unsigned exit_progress;
} PsLedView;
uint32_t PsLed_Render(const PsLedView *view);
#define PS_LED_INTRO_MS 3000U
uint32_t PsLed_Intro(const PsLedView *view, unsigned elapsed);
unsigned PsLed_Envelope(unsigned previous, unsigned peak);
#endif
