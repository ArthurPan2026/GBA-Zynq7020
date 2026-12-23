#include "App/Inc/ps_state_image.h"
#include "Rom/Inc/ps_cart_detect.h"
#include "Rom/Inc/ps_cart_compat.h"
#include <assert.h>
#include <stdio.h>
static uint32_t state[PS_PL_DDR_SLOT_SIZE / 4U];
static uint8_t rom[65542U];

int main(void) {
    char profile[]="1111111111111111111111111111111111111111111111111111111111111111-00002000-P1";
    unsigned i;
    uint32_t hash[8];
    PsCart_Hash((const uint8_t *)"abc",3U,hash);
    assert(hash[0]==0xba7816bfU && hash[7]==0xf20015adU);
    assert(!PsCart_ApplyStartupFix(rom, sizeof rom));
    assert(!PsState_Seal(state, 42U, 8192U, profile));
    state[1]=PS_STATE_WORDS;
    assert(PsState_Seal(state, 42U, 8192U, profile));
    assert(PsState_Valid(state, PS_STATE_FILE_BYTES, 42U, 8192U, profile));
    assert(!PsState_Valid(state, PS_STATE_FILE_BYTES-1U, 42U, 8192U, profile));
    assert(!PsState_Valid(state, PS_PL_DDR_SLOT_SIZE, 42U, 8192U, profile));
    assert(!PsState_Valid(state, PS_STATE_FILE_BYTES, 43U, 8192U, profile));
    assert(!PsState_Valid(state, PS_STATE_FILE_BYTES, 42U, 8193U, profile));
    profile[75]='2';
    assert(!PsState_Valid(state, PS_STATE_FILE_BYTES, 42U, 8192U, profile));
    profile[75]='1';
    for (i=0;i<PS_STATE_WORDS;i+=4096U) {
        state[i]^=1U;
        assert(!PsState_Valid(state, PS_STATE_FILE_BYTES, 42U, 8192U, profile));
        state[i]^=1U;
    }
    for (i=PS_STATE_WORDS-1U;i<PS_STATE_WORDS+24U;++i) {
        state[i]^=1U;
        assert(!PsState_Valid(state, PS_STATE_FILE_BYTES, 42U, 8192U, profile));
        state[i]^=1U;
    }
    assert(!PsCart_HasRtc(NULL, 0));
    assert(!PsCart_HasRtc(rom, 193));
    memcpy(rom+65531U,"SIIRTC_V001",11);
    assert(!PsCart_HasRtc(rom,sizeof rom));
    for (i=0;i<3;i++) {
        rom[512U+i*4U]=(uint8_t)(196U+2U*i);
        rom[515U+i*4U]=8;
        assert(PsCart_HasRtc(rom,sizeof rom)==(i==2));
    }
    assert(!PsCart_HasRtc(rom,sizeof rom-1));
    rom[0xC4U]=1;
    assert(!PsCart_HasRtc(rom,sizeof rom));
    puts("CART_STATE_PASS");
    return 0;
}
