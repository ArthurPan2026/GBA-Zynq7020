# EmbeddedVideoIP V3.0.0 集成要求

[English](compatibility.md) · **简体中文**

Vivado 2025.2.1 使用 ArthurPanFPGA:video:embedded_video_ip:3.0，coreRevision 1。硬件和驱动必须来自同一套 SHA256SUMS。每实例选择一个方向，寄存器定义按方向区分。TX 模式掩码为 1 至 511 的奇数，位 0 必选。DVI_ONLY=1 时关闭 ENABLE_HDMI_AUDIO。

如果本机 FPGAFlow 目录已登记 3.0 版 IP，运行 `fpga-flow ip add EmbeddedVideoIP --local /path/to/packages --offline --set EmbeddedVideoIP.DIRECTION=1` 安装 RX。TX 改用 0。执行 `fpga-flow ip validate`、`fpga-flow ip sync --offline` 和 `fpga-flow ip generate`。在空白 BD 中加载 .fpga-flow-ip/integrate.tcl，按 drivers.json 接线。TX 与 EmbeddedAudioIP 的监视输出必须同采样率。RX 和监视端均为源，需由应用提供速率适配和播放路径。无需 FPGAFlow 时按接入指南手动实例化。
