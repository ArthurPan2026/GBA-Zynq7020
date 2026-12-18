// SPDX-License-Identifier: Apache-2.0
#include <assert.h>
#include <sys/mman.h>
#include "Audio/Inc/ps_audio_codec.h"
#include "Audio/Lib/ea.h"
#include "Audio/Inc/ps_hp_sequence.h"
#include "xparameters.h"

static AudioIP device={XPAR_EMBEDDED_AUDIO_IP_0_BASEADDR};
static unsigned polls, finish, writes, fail, dac_mute;
static unsigned resets,hp,power,waited,fail_at;
XIicPs_Config *XIicPs_LookupConfig(u32 base) {
    static XIicPs_Config cfg;
    cfg.BaseAddress=base;
    return &cfg;
}
XStatus XIicPs_CfgInitialize(XIicPs *b,XIicPs_Config *c,u32 a) {
    return !(b && c && a==c->BaseAddress);
}
XStatus XIicPs_SetSClk(XIicPs *bus,u32 hz) {return !(bus && hz);}
int XIicPs_BusIsBusy(XIicPs *bus) {assert(bus); return 0;}
int XIicPs_MasterSendPolled(XIicPs *bus,u8 *bytes,unsigned n,u8 address) {
    assert(bus && n==2 && address==0x1a);
    writes++;
    if (fail || writes==fail_at) return XST_FAILURE;
    unsigned reg=bytes[0]>>1;
    if(reg==15){resets++; waited=0;}
    if(reg==9)assert(waited>=100000 && (power&16) && dac_mute && !hp);
    if(reg==6)power=bytes[1];
    if(reg==2){
        assert(bytes[0]&1);
        hp=bytes[1];
        assert(!hp || (hp==121 && dac_mute && !(power&16)));
    }
    if ((bytes[0]>>1)==5) dac_mute=bytes[1];
    return 0;
}
void test_usleep(unsigned us) {
    waited+=us;
    if (us==100) {
        unsigned command=ea_read(device,EA_OUT_CMD);
        unsigned op=command&3;
        ++polls;
        if(op==EA_CLOSE && polls!=finish)return;
        ea_write(device,EA_STATUS,op==EA_CLOSE?1:3);
        ea_write(device,EA_GUARD,op==EA_OPEN?0:EA_QUIET);
        ea_write(device,EA_OUT_STATUS,((command>>2)<<8) |
                 (op==EA_OPEN?67:op==EA_CLOSE?48:86));
    }
}
int main(void) {
    void *base=(void *)device.base;
    assert(mmap(base,4096,PROT_READ|PROT_WRITE,
                MAP_PRIVATE|MAP_ANONYMOUS|MAP_FIXED_NOREPLACE,-1,0)==base);
    PsAudioCodec c={0};
    assert(!PsAudioCodec_Init(&c,1,0x1a,0));
    ea_write(device,EA_ID,0x45414950);
    ea_write(device,EA_ABI,0x10000);
    ea_write(device,EA_CAPS,15);
    ea_write(device,EA_FORMAT,0x2018);
    ea_write(device,EA_RATE,48000);
    ea_write(device,EA_STATUS,1);
    ea_write(device,EA_DEPTH,32);
    assert(PsAudioCodec_ProgramPlayback(&c,48000,24)==XST_FAILURE);
    ea_write(device,EA_BUILD,0x10000);
    assert(PsAudioCodec_ProgramPlayback(&c,48000,24)==XST_FAILURE);
    ea_write(device,EA_BUILD,0x10001);
    ea_write(device,EA_OUT_STATUS,EA_CLOSED);
    assert(PsAudioCodec_ProgramPlayback(&c,44100,24)==XST_INVALID_PARAM);
    assert(!writes && !PsAudioCodec_ProgramPlayback(&c,48000,24));
    assert(ea_read(device,EA_CONTROL)==0x45 && dac_mute==8);
    assert(ea_read(device,EA_CEILING)==EA_MINUS_4_DB);
    assert(resets==2 && hp==0 && (power&16));
    unsigned setup_writes=writes;
    ea_write(device,EA_GUARD,EA_QUIET);
    for(unsigned i=1;i<=setup_writes+1;i++){
        fail_at=writes+i;
        assert(PsAudioCodec_ProgramPlayback(&c,48000,24)==XST_FAILURE);
        assert(c.is_muted && !c.prepared && (ea_read(device,EA_CONTROL)&EA_MUTE));
        assert(PsAudioCodec_SetMute(&c,0)==XST_FAILURE);
    }
    fail_at=0;
    assert(!PsAudioCodec_ProgramPlayback(&c,48000,24));
    fail=1;
    assert(PsAudioCodec_SetMute(&c,0)==XST_FAILURE && c.is_muted);
    assert(ea_read(device,EA_CONTROL)==0x45);
    fail=0;
    assert(!PsAudioCodec_SetMute(&c,0) && !dac_mute && !c.is_muted);
    assert(hp==121);
    unsigned before=writes;
    assert(!PsAudioCodec_SetDigitalMute(&c,1) && c.holding && !dac_mute);
    assert(!PsAudioCodec_SetDigitalMute(&c,0) && !c.holding && !dac_mute);
    for(unsigned i=0;i<2020;i++){
        unsigned v=i%101;
        assert(!PsAudioCodec_SetHeadphoneVolume(&c,v));
        assert(ea_read(device,EA_GAIN)==PsHp_Gain(v));
        if(v)assert(PsHp_Gain(v)>=PsHp_Gain(v-1));
    }
    assert(writes==before && PsHp_Gain(0)==0 && PsHp_Gain(60)==734 &&
           PsHp_Gain(95)==13045 && PsHp_Gain(100)==20675);
    assert(PsAudioCodec_SetHeadphoneVolume(&c,101)==XST_FAILURE);
    assert(ea_read(device,EA_CONTROL)==0x49);
    ea_write(device,EA_STATUS,3);
    polls=0;
    finish=42;
    ea_write(device,EA_GUARD,0);
    assert(!PsAudioCodec_SetMute(&c,1) && polls==42 && dac_mute==8);
    assert(ea_read(device,EA_CONTROL)==0x4d);
    assert(!PsAudioCodec_SetMute(&c,0));
    polls=finish=0;
    ea_write(device,EA_STATUS,3);
    ea_write(device,EA_GUARD,0);
    assert(PsAudioCodec_SetMute(&c,1)==XST_FAILURE && polls==400);
    assert(c.is_muted && dac_mute==8 && ea_read(device,EA_CONTROL)==5);
    assert(PsAudioCodec_SetMute(&c,0)==XST_FAILURE && dac_mute==8);
    finish=polls+1;
    assert(!PsAudioCodec_ProgramPlayback(&c,48000,24));
    assert(!PsAudioCodec_SetMute(&c,0) && !dac_mute);
    assert(ea_read(device,EA_CONTROL)==0x49);
    return munmap(base,4096);
}
