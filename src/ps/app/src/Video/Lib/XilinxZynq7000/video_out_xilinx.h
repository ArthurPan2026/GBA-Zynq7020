#ifndef VIDEO_OUT_XILINX_H
#define VIDEO_OUT_XILINX_H

#include "video_out.h"
#include "xil_types.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    UINTPTR core_register_base;
} VideoOutXilinx;

int VideoOutXilinx_Bind(VideoOutXilinx *adapter, UINTPTR core_register_base);
VideoOutIo VideoOutXilinx_GetIo(VideoOutXilinx *adapter);

#ifdef __cplusplus
}
#endif
#endif
