#ifndef PS_APP_VIDEO_MODE_LOGIC_H
#define PS_APP_VIDEO_MODE_LOGIC_H

#include "xil_types.h"
#include "Hdmi/Inc/ps_app_edid.h"
#include "video_out.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
#define GBA_VIDEO_MODE(name, w, h, hz, khz, vic) PS_APP_VIDEO_MODE_##name,
#include "video_modes.def"
#undef GBA_VIDEO_MODE
    PS_APP_VIDEO_MODE_COUNT
} PsAppVideoModeId;

typedef struct {
    u8 mode_id;
    u8 vic;
    u16 output_width;
    u16 output_height;
    u16 active_width;
    u16 active_height;
    u16 x_offset;
    u16 y_offset;
} PsAppVideoModeProfile;

typedef VideoOutStatus PsAppVideoModeStatus;

u8 PsAppVideoMode_OutputMatches(const VideoOutStatus *status, u8 mode,
                                VideoEdidLinkProtocol protocol, u8 streaming);

typedef enum {
    PS_APP_VIDEO_MODE_OK = 0,
    PS_APP_VIDEO_MODE_ERR_ARGUMENT = -1,
    PS_APP_VIDEO_MODE_ERR_BUSY = -2,
    PS_APP_VIDEO_MODE_ERR_TIMEOUT = -3
} PsAppVideoModeResult;

#define PS_APP_VIDEO_CANVAS_MASK 0x0fU
u8 PsAppVideoMode_SelectSink(const PsAppHdmiEdidInfo *edid,
                             const VideoOutBuildCapabilities *capabilities,
                             VideoEdidSelection *selection);
u8 PsAppVideoMode_SinkSupports(const PsAppHdmiEdidInfo *edid,
                               const VideoOutBuildCapabilities *capabilities,
                               u8 mode);
u8 PsAppVideoMode_SelectMode(const PsAppHdmiEdidInfo *edid,
                             const VideoOutBuildCapabilities *capabilities,
                             u8 mode,
                             VideoEdidSelection *selection);
u8 PsAppVideoMode_Preferred(const PsAppHdmiEdidInfo *edid,
                            const VideoOutBuildCapabilities *capabilities);
int PsAppVideoMode_ComputeNative(u8 mode_id, PsAppVideoModeProfile *profile);

int PsAppVideoMode_Select(const PsAppHdmiEdidInfo *edid,
                          u16 source_width,
                          u16 source_height,
                          PsAppVideoModeProfile *profile);

/* Compute full output size and the centered aspect-fit game-active window. */
int PsAppVideoMode_Compute(u8 mode_id,
                           u16 source_width,
                           u16 source_height,
                           PsAppVideoModeProfile *profile);

#ifdef __cplusplus
}
#endif
#endif
