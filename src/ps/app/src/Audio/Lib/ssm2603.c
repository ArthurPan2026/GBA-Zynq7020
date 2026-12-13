// SPDX-License-Identifier: Apache-2.0
#include "ssm2603.h"

// Normal mode, 12.288 MHz MCLK. The caller must check the active PL profile.
int ssm_rate(unsigned hz, uint16_t *value) {
    if (!value) return -1;
    switch (hz) {
    case 8000:  *value=12; break;
    case 12000: *value=16; break;
    case 16000: *value=20; break;
    case 24000: *value=56; break;
    case 32000: *value=24; break;
    case 48000: *value=0; break;
    case 96000: *value=28; break;
    default: return -1;
    }
    return 0;
}
int ssm_word(unsigned bits, uint16_t *value) {
    if (!value || (bits!=16 && bits!=24)) return -1;
    *value=(bits==24 ? 2:0);
    return 0;
}
int ssm_set(const SsmBus *b, unsigned reg, unsigned val) {
    if (!b || !b->write || reg>127 || val>511 ||
        (b->address!=0x1a && b->address!=0x1b)) return -1;
    uint8_t bytes[2]={(uint8_t)((reg<<1)|(val>>8)),(uint8_t)val};
    return b->write(b->arg,b->address,bytes,2);
}
int ssm_volume(const SsmBus *b, unsigned code) {
    // LRHPBOTH updates the second output atomically. Bit 7 is reserved.
    return code>127 ? -1:ssm_set(b,2,256|code);
}
int ssm_input_gain(const SsmBus *b, unsigned gain) {
    return gain>63 ? -1:ssm_set(b,0,256|gain);
}
int ssm_mute(const SsmBus *b, int mute) {
    return ssm_set(b,5,mute ? 8:0);
}
int ssm_init(const SsmBus *b, unsigned rate, unsigned bits, unsigned input) {
    uint16_t sr,wl;
    if (!b || !b->wait_us || input>EA_MIC || ssm_rate(rate,&sr) ||
        ssm_word(bits,&wl)) return -1;
    unsigned power=input==EA_LINE ? 0x62:(input==EA_MIC ? 0x61:0x67);
    unsigned path=input==EA_MIC ? 0x14:0x12;
    if (ssm_set(b,15,0)) return -2;
    b->wait_us(b->arg,1000);
    if (ssm_set(b,6,power|16) || ssm_mute(b,1) ||
        ssm_set(b,0,input==EA_LINE ? 0x117:0x197) ||
        ssm_volume(b,0x60) || ssm_set(b,4,path) ||
        ssm_set(b,7,2|(wl<<2)) || ssm_set(b,8,sr)) return -3;
    // Zybo Z7 C41+C42 = 10.1 uF. Wait before ACTIVE (Rev D pp.11,17).
    b->wait_us(b->arg,100000);
    if (ssm_set(b,9,1) || ssm_set(b,6,power)) return -4;
    return 0; // Leave DAC muted until application has primed playback.
}
