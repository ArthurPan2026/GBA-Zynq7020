#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "Hdmi/Inc/ps_app_edid.h"

#define FORMAL_MAX_REACHABLE_CTA_SADS 40U

extern uint8_t nondet_uchar(void);
extern uint16_t nondet_ushort(void);

void harness_lpcm_same_descriptor_all_reachable_sads(void)
{
    static PsAppHdmiEdidInfo sink;
    uint16_t index;
    uint8_t channels = nondet_uchar();
    uint8_t rate_mask = nondet_uchar();
    uint8_t size_mask = nondet_uchar();
    uint8_t expected_descriptor_match = 0U;
    uint8_t expected_basic_audio = 0U;
    uint8_t actual;
    uint16_t sad_count = nondet_ushort();

    __CPROVER_assume(sad_count <= FORMAL_MAX_REACHABLE_CTA_SADS);
    memset(&sink, 0, sizeof(sink));
    sink.base_valid = nondet_uchar();
    sink.basic_audio = nondet_uchar();
    sink.audio_sad_count = sad_count;
    for (index = 0U; index < FORMAL_MAX_REACHABLE_CTA_SADS; ++index) {
        sink.audio_sads[index].format_code = nondet_uchar();
        sink.audio_sads[index].channels = nondet_uchar();
        sink.audio_sads[index].sample_rates = nondet_uchar();
        sink.audio_sads[index].format_specific = nondet_uchar();
    }

    actual = PsAppHdmiEdid_LpcmSupports(
        &sink, channels, rate_mask, size_mask);

    if ((sink.base_valid != 0U) && (channels != 0U) &&
        (rate_mask != 0U) && (size_mask != 0U)) {
        if ((sink.basic_audio != 0U) && (channels <= 2U) &&
            ((rate_mask & 0x07U) == rate_mask) &&
            ((size_mask & PS_APP_EDID_SAMPLE_SIZE_16) != 0U) &&
            ((size_mask & (PS_APP_EDID_SAMPLE_SIZE_20 |
                           PS_APP_EDID_SAMPLE_SIZE_24)) == 0U)) {
            expected_basic_audio = 1U;
        }
        for (index = 0U; index < sad_count; ++index) {
            const PsAppEdidAudioSad *sad = &sink.audio_sads[index];
            if ((sad->format_code == 1U) && (sad->channels >= channels) &&
                ((sad->sample_rates & rate_mask) == rate_mask) &&
                ((sad->format_specific & size_mask) == size_mask)) {
                expected_descriptor_match = 1U;
            }
        }
    }

    assert(actual == ((expected_basic_audio != 0U ||
                       expected_descriptor_match != 0U) ? 1U : 0U));
    if ((sink.base_valid == 0U) || (channels == 0U) ||
        (rate_mask == 0U) || (size_mask == 0U)) {
        assert(actual == 0U);
    }
}

void harness_lpcm_summary_all_reachable_sads(void)
{
    static PsAppHdmiEdidInfo sink;
    uint16_t index;
    uint16_t sad_count = nondet_ushort();
    uint8_t expected_channels = 0U;
    uint8_t expected_rates = 0U;
    uint8_t expected_sizes = 0U;

    __CPROVER_assume(sad_count <= FORMAL_MAX_REACHABLE_CTA_SADS);
    memset(&sink, 0, sizeof(sink));
    sink.audio_sad_count = sad_count;
    sink.basic_audio = nondet_uchar();
    for (index = 0U; index < FORMAL_MAX_REACHABLE_CTA_SADS; ++index) {
        sink.audio_sads[index].format_code = nondet_uchar();
        sink.audio_sads[index].channels = nondet_uchar();
        sink.audio_sads[index].sample_rates = nondet_uchar();
        sink.audio_sads[index].format_specific = nondet_uchar();
    }

    for (index = 0U; index < sad_count; ++index) {
        const PsAppEdidAudioSad *sad = &sink.audio_sads[index];
        if ((sad->format_code == 1U) && (sad->channels > expected_channels))
            expected_channels = sad->channels;
        if (sad->format_code == 1U) {
            expected_rates = (uint8_t)(expected_rates | sad->sample_rates);
            expected_sizes = (uint8_t)(expected_sizes | sad->format_specific);
        }
    }
    if ((sink.basic_audio != 0U) && (expected_channels < 2U))
        expected_channels = 2U;
    if (sink.basic_audio != 0U) {
        expected_rates = (uint8_t)(expected_rates | 0x07U);
        expected_sizes = (uint8_t)(expected_sizes | PS_APP_EDID_SAMPLE_SIZE_16);
    }

    assert(PsAppHdmiEdid_LpcmMaxChannels(&sink) == expected_channels);
    assert(PsAppHdmiEdid_LpcmSampleRates(&sink) == expected_rates);
    assert(PsAppHdmiEdid_LpcmSampleSizes(&sink) == expected_sizes);
}
