# EmbeddedVideoIP V3.0.0 integration requirements

**English** · [简体中文](compatibility.zh-CN.md)

Use Vivado 2025.2.1 and ArthurPanFPGA:video:embedded_video_ip:3.0, coreRevision 1. Match both archives to one SHA256SUMS. Each instance selects one direction and register map. TX masks are odd integers from 1 through 511. Turn off ENABLE_HDMI_AUDIO when selecting DVI_ONLY=1.

If your local FPGAFlow catalog already includes the 3.0 VLNV, run `fpga-flow ip add EmbeddedVideoIP --local /path/to/packages --offline --set EmbeddedVideoIP.DIRECTION=1` for RX. Use 0 for TX. Run `fpga-flow ip validate`, `fpga-flow ip sync --offline` and `fpga-flow ip generate`. Source .fpga-flow-ip/integrate.tcl in an empty BD and follow drivers.json. Match TX and EmbeddedAudioIP monitor rates. RX and the monitor are both sources. Provide rate adaptation and playback in the application. Manual instantiation works independently of FPGAFlow.
