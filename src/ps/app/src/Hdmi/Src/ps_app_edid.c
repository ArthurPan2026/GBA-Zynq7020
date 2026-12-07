#include "Hdmi/Inc/ps_app_edid.h"

#include <string.h>

void PsAppHdmiEdid_ResetInfo(PsAppHdmiEdidInfo *info) {
    if (info == NULL) {
        return;
    }
    memset(info, 0, sizeof(*info));
    info->required_cea_block_index = VIDEO_EDID_NO_BLOCK;
}

u8 PsAppHdmiEdid_ChecksumValid(const u8 block[PS_APP_EDID_BLOCK_SIZE]) {
    u32 sum = 0U;
    u32 index;
    if (block == NULL) {
        return 0U;
    }
    for (index = 0U; index < PS_APP_EDID_BLOCK_SIZE; ++index) {
        sum += block[index];
    }
    return ((sum & 0xffU) == 0U) ? 1U : 0U;
}

u8 PsAppHdmiEdid_GetEddcLocation(u16 block_index, u8 *segment, u8 *offset) {
    if ((segment == NULL) || (offset == NULL) || (block_index > 255U)) {
        return 0U;
    }
    *segment = (u8)(block_index >> 1);
    *offset = ((block_index & 1U) != 0U) ? 128U : 0U;
    return 1U;
}

u8 PsAppHdmiEdid_IsValid(const PsAppHdmiEdidInfo *info) {
    return ((info != NULL) && (info->base_valid != 0U)) ? 1U : 0U;
}

u8 PsAppHdmiEdid_SinkType(const PsAppHdmiEdidInfo *info) {
    return ((info != NULL) && (info->hdmi_vsdb_present != 0U)) ?
           (u8)PS_APP_HDMI_SINK_HDMI : (u8)PS_APP_HDMI_SINK_DVI;
}

u8 PsAppHdmiEdid_LpcmSupports(const PsAppHdmiEdidInfo *info,
                               u8 channels,
                               u8 sample_rate_mask,
                               u8 sample_size_mask) {
    u16 index;

    if ((info == NULL) || (info->base_valid == 0U) ||
        (channels == 0U) || (sample_rate_mask == 0U) ||
        (sample_size_mask == 0U)) {
        return 0U;
    }
    for (index = 0U; index < info->audio_sad_count; ++index) {
        const PsAppEdidAudioSad *sad = &info->audio_sads[index];
        if ((sad->format_code == 1U) && (sad->channels >= channels) &&
            ((sad->sample_rates & sample_rate_mask) == sample_rate_mask) &&
            ((sad->format_specific & sample_size_mask) == sample_size_mask)) {
            return 1U;
        }
    }
    /* CTA Basic Audio guarantees 2-channel 16-bit LPCM at 32/44.1/48 kHz. */
    if ((info->basic_audio != 0U) &&
        (channels <= 2U) &&
        ((sample_rate_mask & 0x07U) == sample_rate_mask) &&
        ((sample_size_mask & PS_APP_EDID_SAMPLE_SIZE_16) != 0U) &&
        ((sample_size_mask & (PS_APP_EDID_SAMPLE_SIZE_20 |
                              PS_APP_EDID_SAMPLE_SIZE_24)) == 0U)) {
        return 1U;
    }
    return 0U;
}

u8 PsAppHdmiEdid_LpcmMaxChannels(const PsAppHdmiEdidInfo *info) {
    u16 index;
    u8 channels = 0U;
    if (info == NULL) {
        return 0U;
    }
    for (index = 0U; index < info->audio_sad_count; ++index) {
        const PsAppEdidAudioSad *sad = &info->audio_sads[index];
        if ((sad->format_code == 1U) && (sad->channels > channels)) {
            channels = sad->channels;
        }
    }
    if ((info->basic_audio != 0U) && (channels < 2U)) {
        channels = 2U;
    }
    return channels;
}

u8 PsAppHdmiEdid_LpcmSampleRates(const PsAppHdmiEdidInfo *info) {
    u16 index;
    u8 rates = 0U;
    if (info == NULL) {
        return 0U;
    }
    for (index = 0U; index < info->audio_sad_count; ++index) {
        const PsAppEdidAudioSad *sad = &info->audio_sads[index];
        if (sad->format_code == 1U) {
            rates = (u8)(rates | sad->sample_rates);
        }
    }
    if (info->basic_audio != 0U) {
        rates = (u8)(rates | 0x07U);
    }
    return rates;
}

u8 PsAppHdmiEdid_LpcmSampleSizes(const PsAppHdmiEdidInfo *info) {
    u16 index;
    u8 sizes = 0U;
    if (info == NULL) {
        return 0U;
    }
    for (index = 0U; index < info->audio_sad_count; ++index) {
        const PsAppEdidAudioSad *sad = &info->audio_sads[index];
        if (sad->format_code == 1U) {
            sizes = (u8)(sizes | sad->format_specific);
        }
    }
    if (info->basic_audio != 0U) {
        sizes = (u8)(sizes | PS_APP_EDID_SAMPLE_SIZE_16);
    }
    return sizes;
}

const char *PsAppHdmiEdid_SinkName(u8 sink_type) {
    return (sink_type == (u8)PS_APP_HDMI_SINK_HDMI) ? "HDMI" : "DVI";
}

const char *PsAppHdmiEdid_LinkModeName(u8 link_mode) {
    return (link_mode == (u8)PS_APP_HDMI_SINK_HDMI) ? "HDMI" : "DVI";
}
