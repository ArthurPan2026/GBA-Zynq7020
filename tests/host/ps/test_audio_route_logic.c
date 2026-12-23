#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "Common/Inc/ps_app_audio_route_logic.h"

static void test_default_i2s_and_request_are_nonblocking_state_changes(void) {
    PsAppAudioRouteState state;
    PsAppAudioRouteLogic_Init(&state, PS_APP_AUDIO_PATH_I2S_CODEC);
    assert(state.active_path == PS_APP_AUDIO_PATH_I2S_CODEC);
    assert(state.status == PS_APP_AUDIO_ROUTE_IDLE);
    assert(PsAppAudioRouteLogic_Request(&state, PS_APP_AUDIO_PATH_HDMI) ==
           PS_APP_AUDIO_ROUTE_RESULT_OK);
    assert(state.active_path == PS_APP_AUDIO_PATH_I2S_CODEC);
    assert(state.requested_path == PS_APP_AUDIO_PATH_HDMI);
    assert(state.status == PS_APP_AUDIO_ROUTE_PENDING);
    assert(PsAppAudioRouteLogic_Request(&state, PS_APP_AUDIO_PATH_I2S_CODEC) ==
           PS_APP_AUDIO_ROUTE_RESULT_BUSY);
}

static void test_launch_waits_for_audio_route_transition(void) {
    PsAppAudioRouteState state;
    PsAppAudioRouteLogic_Init(&state, PS_APP_AUDIO_PATH_I2S_CODEC);
    assert(PsAppAudioRouteLogic_IsTransitionInProgress(&state) == 0U);
    assert(PsAppAudioRouteLogic_Request(&state, PS_APP_AUDIO_PATH_HDMI) ==
           PS_APP_AUDIO_ROUTE_RESULT_OK);
    assert(PsAppAudioRouteLogic_IsTransitionInProgress(&state) == 1U);
    state.status = (uint8_t)PS_APP_AUDIO_ROUTE_SWITCHING;
    assert(PsAppAudioRouteLogic_IsTransitionInProgress(&state) == 1U);
    state.status = (uint8_t)PS_APP_AUDIO_ROUTE_FAILED;
    assert(PsAppAudioRouteLogic_IsTransitionInProgress(&state) == 0U);
}

typedef struct { unsigned mask,calls,touched,fail; } Device;
static int apply(void *opaque,uint8_t route,uint8_t path) {
    Device *d=opaque;
    assert(path<2);
    d->touched|=1U<<path;
    d->mask=(d->mask & ~(1U<<path)) | ((route==2 || route==path)<<path);
    return (d->fail>>d->calls++)&1U;
}
static void test_dual(void) {
    for(unsigned old=0;old<3;old++) for(unsigned next=0;next<3;next++) {
        Device d={old+1,0,0,0};
        assert(!PsAppAudioRouteLogic_Transition(old,next,apply,&d));
        assert(d.mask==next+1 && d.touched==((old+1)^(next+1)));
        for(unsigned i=0;i<d.calls;i++) {
            Device e={old+1,0,0,1U<<i};
            assert(PsAppAudioRouteLogic_Transition(old,next,apply,&e)==PS_APP_AUDIO_ROUTE_ERROR_SELECT_TARGET);
            assert(e.mask==old+1 && !(e.touched & ~d.touched));
        }
    }
    Device e={3,0,0,3};
    assert(PsAppAudioRouteLogic_Transition(2,0,apply,&e)==PS_APP_AUDIO_ROUTE_ERROR_ROLLBACK);
    assert(e.touched==2);
    assert(PsAudioKeys(2,0)==0 && PsAudioKeys(2,1)==0);
    for(unsigned f=0;f<256;f++) {
        assert(PsAudioFlagsValid(f)==(f<32 && f%4!=3));
        assert(PsAudioKeys(0,f)==0 && PsAudioKeys(1,f)==1);
        assert(PsAudioKeys(2,f)==((f>>2)&1));
    }
}
static void test_volume_conversion_uses_linear_hdmi_gain(void) {
    uint16_t previous_gain = 0U;
    unsigned int volume;


    assert(PsAppAudioRouteLogic_VolumeToGainQ15(0U) == 0U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(1U) == 328U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(25U) == 8192U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(45U) == 14746U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(50U) == 16384U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(75U) == 24576U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(100U) == 32768U);
    assert(PsAppAudioRouteLogic_VolumeToGainQ15(255U) == 32768U);

    /* Check the full range, including monotonicity and the Q15 unity ceiling. */
    for (volume = 0U; volume <= 100U; ++volume) {
        uint16_t gain = PsAppAudioRouteLogic_VolumeToGainQ15((uint8_t)volume);
        assert(gain >= previous_gain);
        assert(gain <= 32768U);
        assert(gain == (uint16_t)((volume * 32768U + 50U) / 100U));
        previous_gain = gain;
    }
}

int main(void) {
    test_default_i2s_and_request_are_nonblocking_state_changes();
    test_launch_waits_for_audio_route_transition();
    test_dual();
    test_volume_conversion_uses_linear_hdmi_gain();
    puts("Audio output route logic tests passed");
    return 0;
}
