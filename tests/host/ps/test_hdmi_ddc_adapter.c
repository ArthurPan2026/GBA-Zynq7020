#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "Hdmi/Inc/ps_app_edid.h"

static void test_absolute_block_to_segment_offset(void) {
    uint16_t block;
    for (block = 0U; block <= 255U; ++block) {
        uint8_t segment = 0xFFU;
        uint8_t offset = 0xFFU;
        assert(PsAppHdmiEdid_GetEddcLocation(block, &segment, &offset) == 1U);
        assert(segment == (uint8_t)(block / 2U));
        assert(offset == ((block & 1U) != 0U ? 128U : 0U));
    }
    {
        uint8_t segment = 0U, offset = 0U;
        assert(PsAppHdmiEdid_GetEddcLocation(256U, &segment, &offset) == 0U);
        assert(PsAppHdmiEdid_GetEddcLocation(2U, NULL, &offset) == 0U);
        assert(PsAppHdmiEdid_GetEddcLocation(2U, &segment, NULL) == 0U);
    }
}

static void test_lpcm_rate_size_must_be_in_same_sad(void) {
    PsAppHdmiEdidInfo caps;
    memset(&caps, 0, sizeof(caps));
    caps.base_valid = 1U;
    caps.hdmi_vsdb_present = 1U;
    caps.audio_sad_count = 2U;
    caps.audio_sads[0].format_code = 1U;
    caps.audio_sads[0].channels = 2U;
    caps.audio_sads[0].sample_rates = PS_APP_EDID_RATE_48000;
    caps.audio_sads[0].format_specific = PS_APP_EDID_SAMPLE_SIZE_16;
    caps.audio_sads[1].format_code = 1U;
    caps.audio_sads[1].channels = 2U;
    caps.audio_sads[1].sample_rates = PS_APP_EDID_RATE_96000;
    caps.audio_sads[1].format_specific = PS_APP_EDID_SAMPLE_SIZE_24;

    assert(PsAppHdmiEdid_LpcmSupports(&caps, 2U,
             PS_APP_EDID_RATE_48000, PS_APP_EDID_SAMPLE_SIZE_24) == 0U);
    assert(PsAppHdmiEdid_LpcmSupports(&caps, 2U,
             PS_APP_EDID_RATE_96000, PS_APP_EDID_SAMPLE_SIZE_24) == 1U);
    assert(PsAppHdmiEdid_LpcmSupports(&caps, 2U,
             PS_APP_EDID_RATE_48000, PS_APP_EDID_SAMPLE_SIZE_16) == 1U);
}

static void test_basic_audio_guarantees_only_16_bit(void) {
    PsAppHdmiEdidInfo caps;
    memset(&caps, 0, sizeof(caps));
    caps.base_valid = 1U;
    caps.basic_audio = 1U;

    assert(PsAppHdmiEdid_LpcmSupports(&caps, 2U,
             PS_APP_EDID_RATE_32000 | PS_APP_EDID_RATE_44100 |
             PS_APP_EDID_RATE_48000, PS_APP_EDID_SAMPLE_SIZE_16) == 1U);
    assert(PsAppHdmiEdid_LpcmSupports(&caps, 2U,
             PS_APP_EDID_RATE_48000, PS_APP_EDID_SAMPLE_SIZE_24) == 0U);
}

int main(void) {
    test_absolute_block_to_segment_offset();
    test_lpcm_rate_size_must_be_in_same_sad();
    test_basic_audio_guarantees_only_16_bit();
    puts("TEST_PASS: GBA DDC block adapter and LPCM capability checks");
    return 0;
}
