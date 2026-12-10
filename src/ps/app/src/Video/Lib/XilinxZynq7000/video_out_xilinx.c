#include "video_out_xilinx.h"

#include "xil_io.h"

static uint32_t VideoOutXilinx_ReadReg(void *context, uint32_t offset)
{
    VideoOutXilinx *adapter = (VideoOutXilinx *)context;
    return Xil_In32(adapter->core_register_base + offset);
}

static void VideoOutXilinx_WriteReg(void *context, uint32_t offset,
                                    uint32_t value)
{
    VideoOutXilinx *adapter = (VideoOutXilinx *)context;
    Xil_Out32(adapter->core_register_base + offset, value);
}

int VideoOutXilinx_Bind(VideoOutXilinx *adapter, UINTPTR core_register_base)
{
    if (adapter == 0 || core_register_base == 0U)
        return -1;
    adapter->core_register_base = core_register_base;
    return 0;
}

VideoOutIo VideoOutXilinx_GetIo(VideoOutXilinx *adapter)
{
    VideoOutIo io;
    io.read_reg = VideoOutXilinx_ReadReg;
    io.write_reg = VideoOutXilinx_WriteReg;
    io.context = adapter;
    return io;
}
