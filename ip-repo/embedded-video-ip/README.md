# EmbeddedVideoIP package quick start

**English** · [简体中文](ip-package-quickstart.zh-CN.md)

Bring up 640 × 480 RGB bars first, then enable automatic selection and audio. This guide targets V3.0, Vivado 2025.2.1 and Zynq-7000.

## RX receiver

Select DIRECTION=1. Supply 100 MHz aclk, active-low aresetn and 200 MHz each on rx_ref_clk and rx_axis_clk. Connect tmds_rx, rx_ddc_scl, rx_ddc_sda and rx_hpd with board-specific pull-ups and level translation. Drain m_axis_video and optional m_axis_audio_pcm continuously. PCM carries two 24-bit samples per beat. Monitor drops and packet errors. Buffer and adapt the incoming rate before playback on a separate clock. RX audio and its reference use aclk. Video uses rx_axis_clk.

Compile Video/Lib/Src/video_rx.c. Call evip_rx_read for locked dimensions, frames, drops and estimated sample rate. Submit a 256-byte EDID with both checksums via evip_rx_set_edid. Each instance has one direction.

## TX transmitter

### Vivado wiring

Verify both hardware and driver archives with `sha256sum -c SHA256SUMS` before extraction.

1. Add `embedded-video-ip/ip_repo` containing `ArthurPanFPGA/embedded_video_ip/component.xml`. Instantiate `ArthurPanFPGA:video:embedded_video_ip:3.0`, coreRevision 1.
2. DIRECTION=0, SUPPORTED_VICS=511. Keep VIC 1. Disable ENABLE_HDMI_AUDIO for bring-up. Keep DVI_ONLY=0 to retain HDMI for later.
3. Connect s_axi to the processor interconnect and assign a base address. Share aclk and active-low aresetn with video. Supply 50 MHz on hdmi_ref_clk and constrain tmds_tx data and clock pairs per schematic.
4. Drive s_axis_video with one active pixel per beat. Pack R in [23:16], B in [15:8], G in [7:0]. Red, green and blue are 0xFF0000, 0x0000FF and 0x00FF00 respectively.
5. Assert TUSER[0] on the first pixel and TLAST at every line end. Hold markers and data under backpressure. Expect 640 handshakes per line and 480 line ends per frame.

Scale upstream. Always feed RGB. COLORIMETRY and YCC_RANGE configure YCbCr output conversion.

## Fixed mode in Vitis

Add Video/Lib with include paths Video/Lib/Inc and Video/Lib/XilinxZynq7000. Compile these files.

```text
Video/Lib/Src/video_out.c
Video/Lib/Src/video_edid.c
Video/Lib/XilinxZynq7000/video_out_xilinx.c
```

Call `VideoOutXilinx_Bind(&adapter, base)`. On zero, use `VideoOutIo io = VideoOutXilinx_GetIo(&adapter);` and keep adapter alive. Submit with first=1. On return 1, poll on a later task invocation with first=0. Bound the wait and read diagnostics on timeout. Zero means reception requested. Negative values indicate failure.

```c
#include "video_out.h"

int start_vga_step(const VideoOutIo *io, int first)
{
    VideoOutBuildCapabilities caps;
    VideoOutStatus status;

    if (first) {
        if (VideoOut_GetBuildCapabilities(io, &caps) != 0 ||
            !(caps.output_mode_mask & VIDEO_OUT_MODE_VIC_1_MASK))
            return -1;
        if (VideoOut_Stop(io) != 0 || VideoOut_ForceDviSafe(io) != 0)
            return -2;
        return 1;
    }
    if (VideoOut_GetStatus(io, &status) != 0 || status.mode_error)
        return -3;
    if (status.mode_busy || !status.config_ready || status.active_mode != 0)
        return 1;
    return VideoOut_Start(io);
}
```

Start at a complete frame. Read VideoOut_GetStatus twice about 100 ms apart. Check enabled=1, increasing frame_count, frame_error_flags=0 and phy_errors=0. Inspect colors and edges on the display.

## Automatic mode selection

Supply HPD, DDC callbacks and transmitter capabilities. Initialize once with VideoOut_ConnectionInit. Read VideoOut_GetBuildCapabilities. Preserve state between VideoOut_UpdateConnection calls.

| Result without VIDEO_OUT_POLICY_ | Action |
|---|---|
| DISCONNECTED | HPD low, input disabled. Wait for reconnect |
| RETRYING | HPD high, retry failed read or validation |
| DVI_FALLBACK | After three failures set 640 × 480 upstream, VIC 1, RGB and no audio |
| NO_COMMON_MODE | Valid EDID but no overlap. Check mask and avoid forced fallback |
| READY | Prepare selection.vic upstream and check link and audio |
| ERROR | Inspect arguments, register access and callbacks |

Use VideoOut_SelectEdidMode for parsed EDID. Missing HDMI VSDB means DVI. Recommit only changes. Pause and configure upstream or VPSS to the selected active width and height.

```c
/* RGB, audio off, muted, video enabled. */
int rc = VideoOut_ConfigureMode(&io, &selection, &caps, width, height,
                                VIDEO_OUT_COLOR_RGB, 0, 1, 1);
```

On zero wait for mode_busy=0 and check active_mode before restarting at SOF. IDs 0–8 map to VIC 1, 4, 34, 16, 2, 3, 17, 18 and 19.

## Audio

Enable ENABLE_HDMI_AUDIO, choose rate and connect audio_pcm_clk and s_axis_audio_pcm. Each handshake carries signed left [23:0] and right [47:24]. In managed mode, use VideoOut_SetAudioStream with a local or external sampling reference. The handshake rate can be bursty. Confirm sink support for 24-bit stereo. Use `1, 0, 1` as the final VideoOut_ConfigureMode arguments. Use VideoOut_SetAudioMute and VideoOut_SetAudioGainQ15 with 32768 for unity.

## Troubleshooting

Check mask, size, DVI-only, mode ID and capabilities for failed commits. For a stalled frame count check reset, enable, handshake and TUSER[0]. Swapped green and blue suggest incorrect RBG packing. FRAME_ERRORS bits 0, 1 and 2 indicate width, height checked at next SOF and data before SOF. For blank output check reference, PHY, TMDS constraints, sink and routing. For silence inspect HDMI, EDID, mute, gain and AUDIO_STATUS. See the [register map](https://github.com/ArthurPan2026/EmbeddedVideoIP/blob/main/docs/register-map.md) or docs/register-map.md in the ZIP.
