#ifndef PS_APP_EDID_H
#define PS_APP_EDID_H

#include "xil_types.h"
#include "Video/Lib/Inc/video_edid.h"

#ifdef __cplusplus
extern "C" {
#endif

#define PS_APP_EDID_BLOCK_SIZE VIDEO_EDID_BLOCK_SIZE
#define PS_APP_EDID_NO_BLOCK VIDEO_EDID_NO_BLOCK

#define PS_APP_EDID_RATE_32000  (1U << 0)
#define PS_APP_EDID_RATE_44100  (1U << 1)
#define PS_APP_EDID_RATE_48000  (1U << 2)
#define PS_APP_EDID_RATE_88200  (1U << 3)
#define PS_APP_EDID_RATE_96000  (1U << 4)
#define PS_APP_EDID_RATE_176400 (1U << 5)
#define PS_APP_EDID_RATE_192000 (1U << 6)

#define PS_APP_EDID_SAMPLE_SIZE_16 (1U << 0)
#define PS_APP_EDID_SAMPLE_SIZE_20 (1U << 1)
#define PS_APP_EDID_SAMPLE_SIZE_24 (1U << 2)

typedef enum {
    PS_APP_HDMI_SINK_DVI = VIDEO_EDID_LINK_DVI,
    PS_APP_HDMI_SINK_HDMI = VIDEO_EDID_LINK_HDMI
} PsAppHdmiSinkType;

typedef VideoEdidSinkCaps PsAppHdmiEdidInfo;
typedef VideoEdidAudioSad PsAppEdidAudioSad;
typedef VideoEdidStatus PsAppEdidError;

#define PS_APP_EDID_OK VIDEO_EDID_STATUS_OK
#define PS_APP_EDID_DEGRADED VIDEO_EDID_STATUS_DEGRADED
#define PS_APP_EDID_ERR_ARGUMENT VIDEO_EDID_STATUS_INVALID_ARGUMENT
#define PS_APP_EDID_ERR_HEADER VIDEO_EDID_STATUS_BAD_HEADER
#define PS_APP_EDID_ERR_CHECKSUM VIDEO_EDID_STATUS_BAD_CHECKSUM
#define PS_APP_EDID_ERR_READ VIDEO_EDID_STATUS_READ_ERROR
#define PS_APP_EDID_ERR_MALFORMED VIDEO_EDID_STATUS_MALFORMED

void PsAppHdmiEdid_ResetInfo(PsAppHdmiEdidInfo *info);
u8 PsAppHdmiEdid_ChecksumValid(const u8 block[PS_APP_EDID_BLOCK_SIZE]);
u8 PsAppHdmiEdid_GetEddcLocation(u16 block_index, u8 *segment, u8 *offset);
u8 PsAppHdmiEdid_IsValid(const PsAppHdmiEdidInfo *info);
u8 PsAppHdmiEdid_SinkType(const PsAppHdmiEdidInfo *info);
u8 PsAppHdmiEdid_LpcmSupports(const PsAppHdmiEdidInfo *info,
                               u8 channels,
                               u8 sample_rate_mask,
                               u8 sample_size_mask);
u8 PsAppHdmiEdid_LpcmMaxChannels(const PsAppHdmiEdidInfo *info);
u8 PsAppHdmiEdid_LpcmSampleRates(const PsAppHdmiEdidInfo *info);
u8 PsAppHdmiEdid_LpcmSampleSizes(const PsAppHdmiEdidInfo *info);
const char *PsAppHdmiEdid_SinkName(u8 sink_type);
const char *PsAppHdmiEdid_LinkModeName(u8 link_mode);

#ifdef __cplusplus
}
#endif

#endif
