# EmbeddedVideoIP 1.1.0 Composite IP Interface

## Scope

Instantiate VLNV panfpga.org:video:embedded_video_ip:2.0. Product package version is 1.1.0. The core accepts one normalized video stream and drives the selected display timing and TMDS output. Source conversion, frame-buffer/VDMA setup, VPSS scaling and DDC/HPD electrical access belong to the consumer project.

This is an intentional breaking change from 1.0.4. The old multi-source, pixel-format and scaler geometry registers are gone. Vivado does not upgrade a 1.0.4 XCI to this interface.

## Interfaces

| Interface or pins | Direction | Contract |
|---|---|---|
| S_AXIS_VIDEO | Input | AMD AXI4-Stream Video; one 24-bit pixel per accepted transfer |
| S_AXI | Input/control | AXI-Lite mode, input-size, status and audio registers |
| S_AXIS_AUDIO_PCM | Input | Stereo 24-bit PCM samples when HDMI audio is compiled |
| aclk / aresetn | Input | AXI Video/control clock and active-low reset |
| audio_pcm_clk | Input | PCM input clock |
| hdmi_ref_clk | Input | Clock source for the four display timing profiles |
| TMDS | Output | Three differential data lanes and one differential clock pair |

For S_AXIS_VIDEO, TUSER[0] marks Start of Frame, TLAST marks End of Line, and TREADY applies standard AXI backpressure. There are no video hsync, vsync or blanking fields in the stream. Pixel components follow AMD UG934 RBG packing:

| TDATA bits | Component |
|---|---|
| 23:16 | R |
| 15:8 | B |
| 7:0 | G |

The EVIP forwards the stream and checks accepted line/frame dimensions. It does not convert memory formats, select among sources, crop, scale or change aspect ratio.

## Output mode capabilities

XGUI always includes 640x480p60/VIC 1. The user can compile any subset of the other modes:

| Mode ID | VIC | Active size | Refresh |
|---:|---:|---:|---:|
| 0 | 1 | 640x480 | 60 Hz, required |
| 1 | 4 | 1280x720 | 60 Hz, optional |
| 2 | 34 | 1920x1080 | 30 Hz, optional |
| 3 | 16 | 1920x1080 | 60 Hz, optional |

The XGUI displays maximum input width and height derived from the enabled modes. Runtime selection is the intersection of this compile-time set and the valid EDID capabilities. The source or VPSS output dimensions must exactly match the selected output mode.

If a consumer needs scaling, place an AMD Video Processing Subsystem in Scaler Only mode before S_AXIS_VIDEO. The consumer configures the scaler and resets it as required by PG231 whenever its input/output geometry changes. Keep scaler mode, video format and dimensions coordinated with the selected EVIP output mode. EVIP does not package VPSS or a source adapter.

## HDMI and DVI

The DVI-only XGUI option defaults off.

| Build selection | Runtime behavior |
|---|---|
| DVI-only | RGB and DVI-compatible framing only. Selecting it disables the Include HDMI Audio checkbox and the sample-rate and YCbCr-only controls while preserving the stored audio selection. Clearing DVI-only re-enables the controls. HDMI audio and HDMI packet generation are removed from the synthesized path. The same compiled output modes remain available. |
| HDMI-capable | PS selects DVI or HDMI after reading EDID. RGB and YCbCr 4:4:4 can be selected at runtime. HDMI audio is present only when its compile-time option is enabled. |

The transmitter starts in DVI-safe RGB framing. A valid EDID without an HDMI VSDB is a normal DVI sink. A valid EDID with no common output mode returns NO_COMMON_MODE and does not select an arbitrary timing. HPD low means disconnected: the PS library disables the incoming stream and waits without switching to a 480p fallback.

When HPD is high but DDC/EDID read or validation repeatedly fails, VideoOut_UpdateConnection reports DVI_FALLBACK after three attempts and returns VIC 1/DVI. The application first configures its source or VPSS to 640x480, then commits the fallback with VideoOut_ConfigureMode. If an HDMI session is already active, the API moves the link to DVI-safe RGB and mute on that observable fault. A display that is black while HPD, DDC and EDID remain valid cannot be detected by EVIP.

## PS library flow

The portable C library reads the instantiated XGUI output-mode mask, DVI-only flag and HDMI-audio/sample-rate capability from STATUS. VideoOut_GetBuildCapabilities returns this build contract. The mode API accepts a VideoEdidSelection and expected input width/height; it validates the selected VIC and exact dimensions before programming. The output VIC, DVI/HDMI framing and runtime color mode commit together through CONTROL.MODE_COMMIT.

Recommended order:

1. Read HPD and EDID using the platform's DDC adapter.
2. Call VideoOut_GetBuildCapabilities, then call VideoOut_SelectEdidMode with those capabilities.
3. Configure the source adapter or VPSS to emit the selected mode size and the RBG 24-bit stream contract.
4. Call VideoOut_ConfigureMode to atomically commit VIC and link/color/audio policy.
5. Poll VideoOut_GetStatus until the transition is idle; inspect frame error flags if the sink does not display expected content.

See the [register map](register-map.md), [migration guide](compatibility.md) and [package quickstart](ip-package-quickstart.md).
