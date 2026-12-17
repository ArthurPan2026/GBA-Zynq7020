#include "Led/Inc/ps_led_policy.h"
#include "Led/Lib/led_controller.h"

/* Update every 20 ms. Instant attack, ~240 ms full-scale decay. */
unsigned PsLed_Envelope(unsigned previous, unsigned peak) {
    unsigned released = previous > 2731 ? previous - 2731 : 0;
    return peak > released ? peak : released;
}

/* Physical order when facing the board. The AXI channels retain pin numbers.
 * Sweep LD3..LD0, then LD6 RGB and LD5 RGB. Diagnostic bits stay named. */
static const uint8_t visual_order[10] = {3, 2, 1, 0, 7, 8, 9, 4, 5, 6};

/* Absolute time drives a single pass. Late task wakes skip samples instead
 * of extending the animation or delaying the first interactive frame. */
static unsigned pulse(unsigned t, unsigned start, unsigned rise, unsigned fall) {
    if (t < start || t >= start + rise + fall) return 0;
    t -= start;
    return t < rise ? (7*t + rise/2)/rise :
                      (7*(rise+fall-t) + fall/2)/fall;
}

uint32_t PsLed_Intro(const PsLedView *v, unsigned ms) {
    uint8_t l[10] = {0};
    uint32_t normal = PsLed_Render(v);
    if (ms >= PS_LED_INTRO_MS || v->mode == PS_LED_OFF || v->cart != CART_IDLE ||
        v->test < 10 || v->game || v->loading || v->volume_bar) return normal;
    unsigned cap = (v->brightness*7 + 99)/100;
    for (unsigned i=0; i<4; ++i) {
        unsigned edge = (i==0 || i==3);
        unsigned trail = pulse(ms, i*180, 60, 360);
        unsigned converge = pulse(ms, edge ? 1560:1820, edge ? 140:220, edge ? 320:440);
        l[visual_order[i]] = trail > converge ? trail:converge;
    }
    unsigned cyan = pulse(ms,600,240,640);
    unsigned violet = pulse(ms,860,260,560);
    l[8]=cyan; l[9]=cyan;
    l[4]=(5*violet+3)/7; l[6]=violet;
    /* Echo the two colours in reverse, then meet on a white accent. */
    unsigned echo=pulse(ms,1220,380,460);
    if(echo>l[9]) l[9]=echo;
    l[7]=(5*echo+3)/7;
    unsigned reply=pulse(ms,1400,320,460);
    if(reply>l[6]) l[6]=reply;
    l[5]=reply;
    unsigned flash=pulse(ms,1860,180,720);
    for(unsigned i=4;i<10;i++) if (flash>l[i]) l[i]=flash;
    for(unsigned i=0;i<10;i++) {
        unsigned level=(l[i]*cap+3)/7;
        if (ms>2220) {
            unsigned steady=(normal>>(i*3))&7;
            unsigned fade=(steady*(ms-2220)+390)/780;
            if(fade>level) level=fade;
        }
        l[i]=(uint8_t)level;
    }
    return led_word(LED_STEADY,l);
}

static void bar(uint8_t *levels, unsigned amount) {
    for (unsigned i = 0; i < 4; ++i) {
        unsigned channel = visual_order[i];
        levels[channel] = amount >= 7 ? 7 : amount;
        amount -= levels[channel];
    }
}

uint32_t PsLed_Render(const PsLedView *v) {
    uint8_t l[10] = {0};
    unsigned phase = v->ms / 250 % 12;
    unsigned limit = (v->brightness * 7 + 99) / 100;
    if (v->test < 10 && v->cart == CART_IDLE) {
        l[visual_order[v->test]] = 7;
    } else if (v->mode >= PS_LED_OFF) {
        return 0;
    } else {
        l[5] = 5;
        if (v->exit_progress && v->game && !v->loading) {
            bar(l,(v->exit_progress*28+99)/100);
            l[4]=7; l[5]=4;
        } else if (v->volume_bar && !v->loading) {
            bar(l, (v->volume * 28 + 99) / 100);
            /* LD5 gives a visible floor even with an empty bar. */
            if(!v->volume) {l[5]=0; l[6]=7;}
            else if(v->volume==100) {l[5]=7; l[6]=5;}
        } else if (v->mode != PS_LED_MINIMAL) {
            if (!v->game && !v->loading)
                l[5] = 1 + (phase <= 6 ? phase : 12 - phase);
            if (v->loading) {
                if (v->progress <= 100) bar(l, v->progress * 28 / 100);
                else l[visual_order[v->ms / 180 % 4]] = 7;
            } else if (v->mode == PS_LED_DIAGNOSTIC) {
                l[0] = v->frames & 16 ? 7 : 0;
                l[1] = v->video_ok ? 7 : 0;
                l[2] = v->audio_ok ? 7 : 0;
                l[3] = v->cart == CART_FAILURE ? 7 : 0;
            } else if (v->game && v->mode == PS_LED_MUSIC) {
                unsigned x = v->level;
                bar(l, x >= 16384 ? 28 : x >= 4096 ? 14 + (x-4096)/878 : x*14/4096);
            }
        }
        if (!v->video_ok) l[4] = 7;
        if (v->cart == CART_FAILURE) l[7] = 7;
        else if (v->cart == CART_WRITE) { l[7] = 7; l[8] = 3; }
        else if (v->cart == CART_OK) l[8] = 7;
        else if (v->loading && v->mode != PS_LED_MINIMAL) l[9] = 7;
    }
    for (unsigned i = 0; i < 10; ++i)
        l[i] = (l[i] * limit + 6) / 7;
    return led_word(LED_STEADY, l);
}
