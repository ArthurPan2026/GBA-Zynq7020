# Compatibility and Migration

## Release identity

| Item | 1.1.0 |
|---|---|
| Product package | EmbeddedVideoIP 1.1.0 |
| Vivado VLNV | panfpga.org:video:embedded_video_ip:2.0 |
| Required output mode | 640x480p60 / VIC 1 |
| Optional output modes | 1280x720p60 / VIC 4, 1920x1080p30 / VIC 34, 1920x1080p60 / VIC 16 |
| Video input | One 24-bit AMD AXI4-Stream Video interface, RBG packing |
| Scaling | External consumer subsystem, for example VPSS Scaler Only |

The IP VLNV major version changed from 1.0 to 2.0 because the top-level video interface and AXI-Lite register map changed. Vivado cannot automatically upgrade a 1.0.4 XCI to 2.0.

## 1.0.4 to 1.1.0 migration

1. Remove the old 1.0.4 IP instance and add the 2.0 IP from the 1.1.0 release package.
2. Reconnect its single S_AXIS_VIDEO input. Adapt the consumer's source to one 24-bit pixel per transfer, TUSER[0]=SOF, TLAST=EOL, AMD UG934 RBG component order, and TREADY backpressure.
3. Configure source or external VPSS output dimensions to equal the selected EVIP VIC. EVIP no longer accepts source format, stride, crop, fit/stretch or scaler geometry.
4. Reconnect S_AXI, clocks/reset and TMDS. Reconnect the PCM stream only for an HDMI-audio build.
5. Replace old PS VideoOutConfig source/format/stride/scale/aspect initialization with VideoOut_ConfigureMode and the explicit VideoOutBuildCapabilities matching the XGUI configuration.
6. Move physical HPD/DDC logic and EDID reads into the consumer/platform adapter, then pass the valid VideoEdidSelection to the PS API.

## Removed from EVIP

- BRAM RGB565, HLS AXIS and VDMA MM2S source ports and run-time source selection.
- RGB565/RGB888/XRGB/BGRX conversion, stride/frame-base configuration and VDMA setup adapter.
- EVIP nearest-neighbor scaler, line buffers, crop/fit/stretch geometry and scaler enable switch.
- Old AXI-Lite geometry/source registers and associated VideoOutConfig fields.

Consumers with a frame-buffer or another source format must convert it into the 24-bit AXI Video contract before EVIP. Consumers needing size conversion configure an AMD VPSS Scaler Only in their own Block Design; VPSS is not packaged with EVIP 1.1.0.

## DVI-only and EDID policy

DVI-only builds compile RGB/DVI behavior without HDMI packet/audio capability. They retain the selected output mode subset. In an HDMI-capable build, a valid EDID without HDMI VSDB is a normal DVI sink, not an EDID fault.

HPD low means disconnected and disables stream input. With HPD high, the portable policy retries invalid DDC/EDID reads three times before returning a 480p60 DVI-safe selection. The application configures its source or VPSS to 640x480 before committing that selection. A valid EDID with no common compiled VIC returns NO_COMMON_MODE and does not trigger fallback.

## Historical packages

The 1.0.4 release package, commit history and committed 1.0.4 GUI XPR remain historical records. They do not auto-upgrade into VLNV 2.0. Root-level 0.3.0-dev.28 component snapshots are removed to avoid duplicate/stale Catalog entries; the project TMDS interface definition remains available to the packager.
