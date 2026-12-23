#ifndef PS_PLAY_CONTROL_H
#define PS_PLAY_CONTROL_H
#include <stdint.h>

enum { PLAY_PAD=1u, PLAY_MEDIA=2u, PLAY_USER=4u, PLAY_MAINT=8u, PLAY_COPY=16u };
enum { PLAY_BUSY=1u, PLAY_ERROR=2u, PLAY_HELD=4u, PLAY_ENABLED=8u };
typedef struct {
    uint32_t keys, key_at, heartbeat;
    uint8_t session;
} VirtualPad;

typedef struct {
    uint32_t reasons, command, sent_at, serial;
    uint8_t paused, fault, had_source, neutral_wait;
    uint8_t confirm, volatile_play, hold_active, armed;
    uint32_t pad_generation;
    uint8_t physical_seen, confirm_ready;
    uint32_t hold_at, copy_epoch, copy_crc;
    uint8_t copy_slot, copy_armed, copy_yes;
} PlayControl;

typedef struct {
    uint64_t request, media, game;
} PlayToken;

static inline int PlayConsume(PlayToken *active, PlayToken result) {
    if (!active->request || active->request!=result.request ||
        active->media!=result.media || active->game!=result.game) return 0;
    active->request=0;
    return 1;
}

static inline void VirtualExpire(VirtualPad *v, uint32_t now) {
    if (v->session && now-v->heartbeat>=500u) {
        v->session=0;
        v->keys=0;
    }
    if (!v->session && now-v->key_at>=250u) v->keys=0;
}

static inline uint32_t PlayMerge(uint32_t usb, uint32_t serial) {
    uint32_t keys=(usb|serial)&1023u;
    if ((keys&48u)==48u) keys &= ~48u;
    if ((keys&192u)==192u) keys &= ~192u;
    return keys;
}

/* Only a new A edge while this is the sole warning can accept risk. */
static inline void PlayCopy(PlayControl *p, uint32_t keys) {
    if (!(p->reasons&PLAY_COPY)) return;
    if (p->fault || (p->reasons&~PLAY_COPY)) {
        p->reasons &= ~PLAY_COPY;
        p->copy_armed=p->copy_yes=0;
        return;
    }
    if (!p->paused || p->command) return;
    if (!keys) p->copy_armed=1;
    else if (p->copy_armed && keys==1u) p->copy_yes=1;
    else if (keys&2u) { p->reasons &= ~PLAY_COPY; p->copy_yes=0; }
    else p->copy_armed=0;
}

/* A B button already down at media loss must not accept the warning. */
static inline void PlayMedia(PlayControl *p, uint32_t now, int failed, uint32_t keys) {
    if (!failed) {
        p->reasons&=~PLAY_MEDIA;
        p->volatile_play=p->hold_active=p->armed=0;
        return;
    }
    if (p->volatile_play) return;
    p->reasons|=PLAY_MEDIA;
    if (!p->paused || (p->reasons&PLAY_PAD)) return;
    if (!keys) p->armed=1;
    if (!p->armed || keys!=2u) { p->hold_active=0; return; }
    if (!p->hold_active) { p->hold_at=now; p->hold_active=1; }
    if (now-p->hold_at>=1200u) {
        p->volatile_play=1;
        p->reasons&=~PLAY_MEDIA;
        p->hold_active=0;
    }
}

/* Owner task only. A timeout latches diagnostics until explicit intervention. */
static inline uint32_t PlayPoll(PlayControl *p, uint32_t now, int source,
                                uint32_t keys, uint32_t status, uint32_t ack) {
    if (p->had_source && !source) {
        p->reasons |= PLAY_PAD;
        p->neutral_wait=1;
    }
    p->had_source=!!source;
    if (p->fault) return 0;
    if (p->command) {
        if ((status&PLAY_ERROR) || !(status&PLAY_ENABLED)) p->fault=1;
        else if (!(status&PLAY_BUSY) && ack==p->command &&
                 !!(status&PLAY_HELD)==(p->command&1u)) {
            p->paused=p->command&1u;
            p->command=0;
        } else if (now-p->sent_at>=500u) p->fault=2;
        return 0;
    }
    if (source && !keys && p->paused && !p->confirm) {
        p->neutral_wait=0;
        p->reasons &= ~PLAY_PAD;
    }
    if (!!p->reasons==p->paused || (!p->reasons && (p->neutral_wait || keys))) return 0;
    if (!(status&PLAY_ENABLED) || (status&PLAY_BUSY)) {
        p->fault=3;
        return 0;
    }
    p->serial=(p->serial+1u)&0x7fffffffu;
    if (!p->serial) p->serial=1;
    p->command=(p->serial<<1)|!!p->reasons;
    if (p->command==ack) {
        p->serial=p->serial==0x7fffffffu ? 1u : p->serial+1u;
        p->command=(p->serial<<1)|!!p->reasons;
    }
    p->sent_at=now;
    return p->command;
}
#endif
