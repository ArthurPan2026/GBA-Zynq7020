#include "App/Inc/ps_play_control.h"
#include <assert.h>
int main(void) {
    PlayControl p={0};
    VirtualPad v={.keys=1,.key_at=UINT32_MAX-100};
    VirtualExpire(&v,148); assert(v.keys);
    VirtualExpire(&v,149); assert(!v.keys);
    v.session=1; v.keys=3; v.heartbeat=500;
    VirtualExpire(&v,999); assert(v.keys==3 && v.session);
    VirtualExpire(&v,1000); assert(!v.keys && !v.session);
    assert(PlayMerge(17,34)==3 && PlayMerge(64,128)==0);
    for (unsigned a=0;a<1024;a++) for (unsigned b=0;b<1024;b++) {
        unsigned m=PlayMerge(a,b);
        assert(m==PlayMerge(b,a) && (m&48)!=48 && (m&192)!=192);
    }
    p.serial=0x7fffffffu;
    assert(!PlayPoll(&p,0,1,0,8,0));
    assert(PlayPoll(&p,1,0,1,8,3)==5);
    p.reasons|=PLAY_MEDIA;
    assert(!PlayPoll(&p,2,1,0,9,5) && !p.paused);
    assert(!PlayPoll(&p,3,1,0,12,3) && !p.paused);
    assert(!PlayPoll(&p,4,1,1,12,5) && p.paused);
    assert(!PlayPoll(&p,5,1,1,12,5) && p.reasons==3);
    assert(!PlayPoll(&p,6,1,0,12,5) && p.reasons==PLAY_MEDIA);
    p.reasons=0;
    assert(PlayPoll(&p,7,1,0,12,5)==6);
    assert(!PlayPoll(&p,8,1,0,8,6) && !p.paused);
    assert(PlayPoll(&p,UINT32_MAX-20,0,0,8,6)==9);
    assert(!PlayPoll(&p,479,0,0,9,6) && p.fault==2);
    PlayControl media={.paused=1};
    PlayMedia(&media,1,1,2); PlayMedia(&media,2000,1,2);
    assert(media.reasons==PLAY_MEDIA && !media.volatile_play);
    PlayMedia(&media,2001,1,0); PlayMedia(&media,2002,1,2);
    PlayMedia(&media,3201,1,2); assert(media.reasons==PLAY_MEDIA);
    PlayMedia(&media,3202,1,2); assert(!media.reasons && media.volatile_play);
    PlayMedia(&media,3203,1,0); assert(!media.reasons);
    PlayMedia(&media,3204,0,0); assert(!media.volatile_play && !media.armed);
    media.reasons=PLAY_PAD|PLAY_MEDIA;
    PlayMedia(&media,3205,0,0); assert(media.reasons==PLAY_PAD);
    PlayToken t={1,2,3}, stale={1,1,3}, other={1,2,4}, r=t;
    assert(!PlayConsume(&t,stale) && !PlayConsume(&t,other));
    assert(PlayConsume(&t,r) && !PlayConsume(&t,r));
    p=(PlayControl){.paused=1,.reasons=PLAY_COPY};
    PlayCopy(&p,1); assert(!p.copy_yes);
    PlayCopy(&p,0); PlayCopy(&p,1); assert(p.copy_yes);
    p.reasons|=PLAY_MEDIA;
    PlayCopy(&p,1); assert(!p.copy_yes && p.reasons==PLAY_MEDIA);
    p.reasons=PLAY_COPY;
    PlayCopy(&p,2); assert(!p.copy_yes && !p.reasons);
    return 0;
}
