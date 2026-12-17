#pragma once
#include <stdint.h>

/* One owner polls the MIO pair. Use elapsed time, never replay missed
 * repeats after the audio owner has been blocked by another operation. */
typedef struct {
    uint32_t changed, start, last;
    unsigned raw, stable, chord, fired, repeating;
} PsVolumeKeys;

static inline int PsVolumeKeys_Poll(PsVolumeKeys *k,unsigned mask,uint32_t now) {
    if(mask!=k->raw) {
        k->raw=mask;
        k->changed=now;
    }
    /* Even a slightly staggered release must not turn into a volume tap. */
    if(mask==3) k->chord=1;
    if(k->chord) {
        k->stable=0;
        if(!mask && now-k->changed>=20) k->chord=0;
        return 0;
    }
    if(mask!=k->stable) {
        if(now-k->changed<20) return 0;
        int tap=k->stable && !k->fired ? (k->stable==1 ? 1:-1) : 0;
        k->stable=mask;
        k->start=k->changed;
        k->fired=k->repeating=0;
        return tap;
    }
    if(!mask) return 0;
    uint32_t held=now-k->start;
    if(!k->fired) {
        if(held<80) return 0;
        k->fired=1;
    } else {
        if(held<400 || now-k->last<(held>=1200 ? 75u:120u)) return 0;
        k->repeating=1;
    }
    k->last=now;
    return mask==1 ? 1:-1;
}

static inline unsigned PsVolumeKeys_Next(unsigned current,int direction) {
    if(direction>0) return current>=95 ? 100 : current+5;
    if(direction<0) return current<=5 ? 0 : current-5;
    return current;
}

void PsLed_ShowVolume(unsigned volume);
