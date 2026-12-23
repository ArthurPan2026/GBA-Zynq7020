# Composite IP interface

**English** · [简体中文](composite-ip-api.zh-CN.md)

[v3 audio wiring, clocking and control](audio-v3.md)

## RX receiver

Select DIRECTION=1. Supply 100 MHz aclk, active-low aresetn and 200 MHz each on rx_ref_clk and rx_axis_clk. Connect tmds_rx, rx_ddc_scl, rx_ddc_sda and rx_hpd with board-specific pull-ups and level translation. Drain m_axis_video and optional m_axis_audio_pcm continuously. PCM carries two 24-bit samples per beat. Monitor drops and packet errors. Buffer and adapt the incoming rate before playback on a separate clock.

`m_axis_audio_pcm`, `rx_audio_ref_ce` and `rx_audio_ref_valid` use `aclk`. Only the video stream uses `rx_axis_clk`.

Compile Video/Lib/Src/video_rx.c. Call evip_rx_read for locked dimensions, frames, drops and estimated sample rate. Submit a 256-byte EDID with both checksums via evip_rx_set_edid. Each instance has one direction.

## TX transmitter

| Port | Function |
|---|---|
| S_AXIS_VIDEO | One 24-bit pixel per accepted transfer |
| S_AXI | AXI-Lite controls, input dimensions, status and audio |
| S_AXIS_AUDIO_PCM | Optional stereo 24-bit PCM |
| aclk / aresetn | Video and control clock and active-low reset |
| audio_pcm_clk | PCM input clock |
| hdmi_ref_clk | Output timing reference |
| TMDS | Three differential data outputs and one clock pair |

Follow UG934 RBG ordering. TDATA[23:16], [15:8] and [7:0] carry R, B and G. TUSER[0] marks SOF and TLAST marks EOL. Hold pixel and flags while valid and stalled. The stream omits sync and blanking.

| Mode ID | VIC | Active size | Rate |
|---:|---:|---:|---|
| 0 | 1 | 640x480 | 60 Hz mandatory |
| 1 | 4 | 1280x720 | 60 Hz optional |
| 2 | 34 | 1920x1080 | 30 Hz optional |
| 3 | 16 | 1920x1080 | 60 Hz optional |
| 4 | 2 | 720x480 (4:3) | 60000/1001 Hz |
| 5 | 3 | 720x480 (16:9) | 60000/1001 Hz |
| 6 | 17 | 720x576 (4:3) | 50 Hz |
| 7 | 18 | 720x576 (16:9) | 50 Hz |
| 8 | 19 | 1280x720 | 50 Hz |

Selected modes determine maximum dimensions. DVI-only defaults off. Enabling it disables HDMI audio, rate and YCbCr controls, preserves saved audio values and removes packet and audio hardware. HDMI can switch between RGB and YCbCr 4:4:4 at runtime.

## PS sequence

1. Read HPD and EDID using platform callbacks.
2. Read the mode mask, DVI-only and audio with VideoOut_GetBuildCapabilities. Select the EDID intersection with VideoOut_SelectEdidMode.
3. Prepare matching 24-bit RBG frames upstream.
4. Pass selection, capabilities and actual dimensions to VideoOut_ConfigureMode.
5. Poll VideoOut_GetStatus until ready and idle. On rejection check dimensions and mask. See [registers](register-map.md) and [migration](compatibility.md).
