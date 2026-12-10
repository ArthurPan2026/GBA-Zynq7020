# EmbeddedVideoIP 1.1.0 Package Quickstart

1. Download the Vivado-compatible 1.1.0 hardware package ZIP and verify it using SHA256SUMS.
2. Extract it and add its ip_repo directory to Vivado IP Repository.
3. Refresh the catalog and add VLNV panfpga.org:video:embedded_video_ip:2.0 to the Block Design.
4. Select the required output modes in XGUI. 640x480p60/VIC 1 is always present; the maximum input dimensions are derived from the checked modes.
5. Connect one AMD AXI4-Stream Video input, AXI-Lite control, clocks/reset and TMDS. Connect PCM/audio clock only for an HDMI-audio-capable design.
6. Configure the consumer source or VPSS output to the same width/height and RBG 24-bit stream contract as the selected EVIP mode.
7. Install the matching PS library ZIP and call VideoOut_SelectEdidMode followed by VideoOut_ConfigureMode after source/VPSS configuration.

## AXI Video input

- One pixel per beat; TDATA is 24 bits.
- AMD UG934 RBG component packing: TDATA[23:16]=R, [15:8]=B, [7:0]=G.
- TUSER[0] indicates Start of Frame.
- TLAST indicates End of Line.
- The source must hold TDATA, TUSER and TLAST stable while TVALID=1 and TREADY=0.
- Input dimensions must equal the output mode selected through the PS API.

## Consumer scaling

EmbeddedVideoIP contains no scaler. For dimension conversion, add AMD Video Processing Subsystem in Scaler Only mode upstream, connect its AXI4-Stream output to EVIP S_AXIS_VIDEO and let the consumer application configure/reset VPSS. See [VPSS integration contract](vpss-integration.md).

## DVI-only and HDMI capability

DVI-only fixes RGB/DVI framing and removes active HDMI packet and audio logic from synthesis. Selecting DVI-only disables the Include HDMI Audio checkbox and the audio sample-rate and YCbCr-only controls while preserving the audio selection. Clearing DVI-only re-enables the controls. A new HDMI-capable instance defaults to audio enabled at 48 kHz and keeps runtime DVI/HDMI and RGB/YCbCr selection. HPD/DDC/EDID electrical handling and source/VPSS setup remain in the consumer system.

An opened project example for 1.1.0 can be generated with examples/vivado/zybo_z7_20/create_gui_project.tcl. The repository's committed GUI_1_0_4 XPR is retained as a historical 1.0.4 project.
