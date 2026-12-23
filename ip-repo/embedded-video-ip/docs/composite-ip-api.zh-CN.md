# 组合 IP 接口

[English](composite-ip-api.md) · **简体中文**

[v3 音频接线、时钟与运行控制](audio-v3.zh-CN.md)

## RX 接收端

DIRECTION=1 时，aclk 为 100 MHz 控制时钟，rx_ref_clk 和 rx_axis_clk 分别接 200 MHz 参考时钟与流时钟。连接 tmds_rx、rx_ddc_scl、rx_ddc_sda 和 rx_hpd。持续接收 m_axis_video 和可选的 m_axis_audio_pcm。音频每拍传输两个 24 位样本，实际采样率由输入决定。跨到独立播放时钟前需要缓冲与速率适配。使用 video_rx.h 中的接口读取状态和更新 EDID。

`m_axis_audio_pcm`、`rx_audio_ref_ce` 和 `rx_audio_ref_valid` 同步于 `aclk`。`rx_axis_clk` 只负责视频流。

## TX 端口与像素

| 接口 | 方向与用途 |
|---|---|
| S_AXIS_VIDEO | 输入，每次有效传输一个 24 位像素 |
| S_AXI | AXI-Lite 控制、输入尺寸、状态及音频寄存器 |
| S_AXIS_AUDIO_PCM | 编入音频能力时接收双声道 24 位 PCM |
| aclk / aresetn | 视频与控制时钟、低有效复位 |
| audio_pcm_clk | PCM 输入时钟 |
| hdmi_ref_clk | 输出时序参考时钟 |
| TMDS | 三对差分数据和一对差分时钟输出 |

遵循 AMD UG934 的 RBG 分量顺序，TDATA[23:16]、[15:8]、[7:0] 分别为 R、B、G。TUSER[0] 标记帧首，TLAST 标记行尾。TVALID 为 1 且 TREADY 为 0 时保持数据与标志稳定。视频流不携带独立的行场同步及消隐字段。

## 输出能力

| Mode ID | VIC | 有效区域 | 刷新率 |
|---:|---:|---:|---:|
| 0 | 1 | 640x480 | 60 Hz, 必选 |
| 1 | 4 | 1280x720 | 60 Hz, 可选 |
| 2 | 34 | 1920x1080 | 30 Hz, 可选 |
| 3 | 16 | 1920x1080 | 60 Hz, 可选 |
| 4 | 2 | 720x480 (4:3) | 60000/1001 Hz |
| 5 | 3 | 720x480 (16:9) | 60000/1001 Hz |
| 6 | 17 | 720x576 (4:3) | 50 Hz |
| 7 | 18 | 720x576 (16:9) | 50 Hz |
| 8 | 19 | 1280x720 | 50 Hz |

最大宽高由所选模式推导。DVI-only 默认关闭。勾选后禁用 HDMI 音频、采样率和 YCbCr 相关控件，保留音频选项的原值。综合删除 HDMI 音频及数据包逻辑。支持 HDMI 时可以运行时选择 RGB 或 YCbCr 4:4:4。

## PS 配置顺序

1. 消费端平台适配器读取 HPD 与 EDID。
2. 调用 VideoOut_GetBuildCapabilities 读取实例化的 XGUI 模式掩码、DVI-only 和音频能力，再调用 VideoOut_SelectEdidMode 选择 EDID 与已编译模式的交集。
3. 先把源或 VPSS 配置成选定 VIC 的尺寸和 24-bit RBG AXI Video 输出。
4. 调用 VideoOut_ConfigureMode，传入 selection、build capabilities 和实际输入宽高。
5. 轮询 VideoOut_GetStatus，确认配置就绪且模式切换不再 busy。

配置被拒绝时检查输入宽高和能力掩码，详见[寄存器](register-map.zh-CN.md)与[迁移说明](compatibility.zh-CN.md)。
