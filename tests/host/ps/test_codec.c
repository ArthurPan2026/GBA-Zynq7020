// SPDX-License-Identifier: Apache-2.0
#include <assert.h>
#include <sys/mman.h>
#include "Audio/Inc/ps_audio_codec.h"
#include "Audio/Lib/ea.h"
#include "xparameters.h"

static AudioIP device={XPAR_EMBEDDED_AUDIO_IP_0_BASEADDR};
static unsigned polls, finish, writes, fail, dac_mute;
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
    if (fail) return XST_FAILURE;
    if ((bytes[0]>>1)==5) dac_mute=bytes[1];
    return 0;
}
void test_usleep(unsigned us) {
    if (us==100 && ++polls==finish) {
        ea_write(device,EA_STATUS,1);
        ea_write(device,EA_GUARD,EA_QUIET);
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
    ea_write(device,EA_CAPS,7);
    ea_write(device,EA_FORMAT,0x2018);
    ea_write(device,EA_RATE,48000);
    ea_write(device,EA_STATUS,1);
    ea_write(device,EA_DEPTH,32);
    assert(PsAudioCodec_ProgramPlayback(&c,48000,24)==XST_FAILURE);
    ea_write(device,EA_BUILD,0x10000);
    assert(PsAudioCodec_ProgramPlayback(&c,44100,24)==XST_INVALID_PARAM);
    assert(!writes && !PsAudioCodec_ProgramPlayback(&c,48000,24));
    assert(ea_read(device,EA_CONTROL)==0x45 && dac_mute==8);
    assert(ea_read(device,EA_CEILING)==EA_MINUS_4_DB);
    fail=1;
    assert(PsAudioCodec_SetMute(&c,0)==XST_FAILURE && c.is_muted);
    assert(ea_read(device,EA_CONTROL)==0x45);
    fail=0;
    assert(!PsAudioCodec_SetMute(&c,0) && !dac_mute && !c.is_muted);
    assert(ea_read(device,EA_CONTROL)==0x49);
    ea_write(device,EA_STATUS,3);
    finish=42;
    assert(!PsAudioCodec_SetMute(&c,1) && polls==42 && dac_mute==8);
    assert(ea_read(device,EA_CONTROL)==0x4d);
    assert(!PsAudioCodec_SetMute(&c,0));
    polls=finish=0;
    ea_write(device,EA_STATUS,3);
    ea_write(device,EA_GUARD,0);
    assert(PsAudioCodec_SetMute(&c,1)==XST_FAILURE && polls==200);
    assert(c.is_muted && dac_mute==8 && ea_read(device,EA_CONTROL)==5);
    assert(PsAudioCodec_SetMute(&c,0)==XST_FAILURE && dac_mute==8);
    finish=polls+1;
    assert(!PsAudioCodec_ProgramPlayback(&c,48000,24));
    assert(!PsAudioCodec_SetMute(&c,0) && !dac_mute);
    assert(ea_read(device,EA_CONTROL)==0x49);
    return munmap(base,4096);
}
