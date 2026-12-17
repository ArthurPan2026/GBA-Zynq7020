#include "Led/Inc/ps_led_policy.h"
#include "Led/Inc/ps_volume_keys.h"
#include "Led/Inc/ps_game_feedback.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    static uint32_t pixels[16*96];
    for(unsigned volume=0;volume<=100;volume++) {
        for(unsigned i=0;i<16*96;i++) pixels[i]=0x123456;
        PsHud_Paint(pixels+96,96,volume,0,16);
        unsigned count=0;
        for(unsigned i=0;i<16*96;i++) {
            if(i<96 || i>=15*96 || i%96>=80) assert(pixels[i]==0x123456);
            else if(pixels[i]==0x70d95e) count++;
        }
        assert(count==6*((volume+4)/5));
        PsHud_Paint(pixels+96,96,volume,1,0);
        assert(pixels[96]==0x314d3a);
        PsHud_Paint(pixels+96,96,volume,1,16);
        if(volume) assert(pixels[96*5+14]==0xf0b84d);
    }
    for(unsigned key=1;key<=2;key++) {
        int dir=key==1?1:-1;
        for(unsigned period=1;period<=17;period++) {
            PsVolumeKeys keys={0};
            unsigned count=0,volume=dir==1?0:100;
            for(unsigned t=0;t<2600;t+=period) {
                int step=PsVolumeKeys_Poll(&keys,key,UINT32_MAX-500+t);
                if(!step) continue;
                assert(step==dir && (count==0?t>=80:t>=400));
                count++;
                volume=PsVolumeKeys_Next(volume,step);
            }
            assert(count>=20 && volume==(dir==1?100:0));
            assert(PsVolumeKeys_Poll(&keys,key,5000)==dir);
            assert(!PsVolumeKeys_Poll(&keys,key,5010));
            assert(!PsVolumeKeys_Poll(&keys,0,5020));
            assert(!PsVolumeKeys_Poll(&keys,0,5060));
        }
        PsVolumeKeys keys={0};
        int sum=0;
        for(unsigned t=0;t<300;t+=5)
            sum+=PsVolumeKeys_Poll(&keys,t==5 || (t>=25 && t<75)?key:0,t);
        assert(sum==dir);
        for(unsigned t=300;t<2950;t+=5)
            assert(!PsVolumeKeys_Poll(&keys,t<365?key:t<2600?3:t<2800?3-key:0,t));
    }
    assert(PsVolumeKeys_Next(98,1)==100 && PsVolumeKeys_Next(2,-1)==0);
    puts("BTN4/5 passed tap, bounce, chord, repeat, saturation, jitter, wrap");
    for(unsigned b=25;b<=100;b+=25) {
        PsLedView boot={.mode=PS_LED_CLASSIC,.brightness=b,.video_ok=1,.test=10};
        unsigned seen=0,cap=(b*7+99)/100;
        for(unsigned t=0;t<PS_LED_INTRO_MS;t+=20) {
            uint32_t w=PsLed_Intro(&boot,t);
            for(unsigned i=0;i<10;i++) {
                unsigned x=(w>>(3*i))&7;
                assert(x<=cap);
                if(x) seen|=1U<<i;
            }
        }
        assert(seen==1023 && PsLed_Intro(&boot,3000)==PsLed_Render(&boot));
        for(unsigned i=0;i<4;i++)
            assert(((PsLed_Intro(&boot,60+180*i)>>(9-i*3))&7)==cap);
        assert((PsLed_Intro(&boot,840)>>24) && !(PsLed_Intro(&boot,840)&0x1ff000));
        assert((PsLed_Intro(&boot,1120)&(7U<<12))!=0);
        assert((PsLed_Intro(&boot,1600)&(7U<<21))!=0);
        assert((PsLed_Intro(&boot,1720)&(7U<<15))!=0);
        assert((PsLed_Intro(&boot,2040)&4095)==((cap<<6)|(cap<<3)));
        for(unsigned j=4;j<10;j++) assert(((PsLed_Intro(&boot,2040)>>(3*j))&7)==cap);
        boot.cart=CART_FAILURE;
        assert(PsLed_Intro(&boot,880)==PsLed_Render(&boot));
        boot.mode=PS_LED_OFF;
        assert(PsLed_Intro(&boot,880)==0);
    }
    PsLedView v = {.brightness=100, .game=1, .video_ok=1, .test=10};
    assert(PsLed_Render(&v) == (5U << 15));
    v.volume_bar = 1;
    assert((PsLed_Render(&v) & (7u<<18))==(7u<<18));
    for (unsigned n = 0; n <= 4; ++n) {
        v.volume = 25 * n;
        assert((PsLed_Render(&v) & 4095) == (4095U << (3 * (4 - n)) & 4095U));
    }
    v.loading = 1;
    v.progress = 50;
    assert((PsLed_Render(&v) & 4095) == 0xfc0);
    v.progress = 101;
    for (unsigned p = 0; p < 8; ++p) {
        v.ms = 180 * p;
        assert((PsLed_Render(&v) & 4095) == (7U << (3 * (3 - p % 4))));
    }
    assert((PsLed_Render(&v) >> 27) == 7);
    v.test = 5;
    v.cart = CART_WRITE;
    assert((PsLed_Render(&v) >> 21) == 31);
    v.cart = CART_FAILURE;
    assert((PsLed_Render(&v) >> 21) == 7);
    v.cart = CART_OK;
    assert((PsLed_Render(&v) >> 21) == 56);
    v.mode = PS_LED_OFF;
    assert(!PsLed_Render(&v));
    v.cart = CART_IDLE;
    const unsigned expected[] = {3,2,1,0,7,8,9,4,5,6};
    for (v.test = 0; v.test < 10; ++v.test)
        assert(PsLed_Render(&v) == (7U << (3 * expected[v.test])));
    v.mode = PS_LED_MUSIC;
    v.loading = v.volume_bar = 0;
    v.level = 2048;
    assert((PsLed_Render(&v) & 4095) == (7U << 9));
    v.level = PsLed_Envelope(0, 32768);
    assert((PsLed_Render(&v) & 4095) == 4095);
    for (int i = 0; i < 12; ++i) v.level = PsLed_Envelope(v.level, 0);
    assert(!(PsLed_Render(&v) & 4095));
    v.mode = PS_LED_MINIMAL;
    v.loading = 1;
    assert(PsLed_Render(&v) == (5U << 15));
    puts("LED policy passed");
    return 0;
}
