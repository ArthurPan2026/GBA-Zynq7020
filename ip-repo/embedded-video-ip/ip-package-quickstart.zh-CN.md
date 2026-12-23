# EmbeddedVideoIP 发布包接入

[English](ip-package-quickstart.md) · **简体中文**

先用固定的 640 × 480 RGB 彩条验证视频通路，再启用自动选模和音频。以下步骤适用于 V3.0、Vivado 2025.2.1 和 Zynq-7000。

## RX 接收端

选择 DIRECTION=1。aclk 接 100 MHz 控制时钟，aresetn 低有效。rx_ref_clk 和 rx_axis_clk 分别接 200 MHz 参考时钟和流时钟。连接 tmds_rx、rx_ddc_scl、rx_ddc_sda 和 rx_hpd，按板级设计处理上拉和电平转换。m_axis_video 输出有效像素。启用音频时，m_axis_audio_pcm 每拍输出一对 24 位样本。下游需持续接收，监控丢帧和包错误。接收采样率由输入决定，连接独立播放时钟前需要缓冲与速率匹配。 RX 的 PCM、采样参考与 `aclk` 同步，视频与 `rx_axis_clk` 同步。

编译 Video/Lib/Src/video_rx.c。用 evip_rx_read 读取链路稳定后的尺寸、帧数、丢帧及估算采样率。用 evip_rx_set_edid 提交带两块校验和的 256 字节 EDID。每个实例只选择一个方向。

## TX 发送端

### 在 Vivado 中接线

对同一套硬件和驱动压缩包运行 `sha256sum -c SHA256SUMS`，两项通过后解压。

1. 添加 IP Repository，选择 `embedded-video-ip/ip_repo`。目录中应有 `ArthurPanFPGA/embedded_video_ip/component.xml`。实例化 `ArthurPanFPGA:video:embedded_video_ip:3.0`，核对 `coreRevision 1`。
2. DIRECTION=0, SUPPORTED_VICS=511. 保留 VIC 1，按需勾选其他模式。初次调试关闭 `ENABLE_HDMI_AUDIO`。若以后需要 HDMI，请保留 `DVI_ONLY=0`。此时仍可在运行时使用 DVI。
3. 将 `s_axi` 接到处理器的 AXI 互连，分配寄存器基地址。`aclk` 驱动控制和视频接口，`aresetn` 低有效。`hdmi_ref_clk` 输入 50 MHz，`tmds_tx` 接板上的时钟和数据差分对。按实际器件和原理图配置引脚与时序约束。
4. 将上游接到 `s_axis_video`。每拍 1 像素，遵循 AMD UG934。`TDATA[23:16]` 为 R，`[15:8]` 为 B，`[7:0]` 为 G。纯红、纯绿、纯蓝分别送 `0xFF0000`、`0x0000FF` 和 `0x00FF00`。
5. 仅发送有效像素。第一行第一个像素置 `TUSER[0]`，每行最后一个像素置 `TLAST`。当 `TVALID=1` 且 `TREADY=0` 时，保持数据和标志稳定。640 × 480 每行应有 640 次握手，每帧有 480 个行尾。

源尺寸不匹配时，先在上游缩放。HDMI 选择 YCbCr 4:4:4 时，输入仍为 RGB。XGUI 中的 `COLORIMETRY` 和 `YCC_RANGE` 决定转换矩阵和范围。

## 在 Vitis 中启动固定模式

将 PS 包内的 `Video/Lib` 加入应用。头文件目录为 `Video/Lib/Inc` 和 `Video/Lib/XilinxZynq7000`。编译以下文件。

```text
Video/Lib/Src/video_out.c
Video/Lib/Src/video_edid.c
Video/Lib/XilinxZynq7000/video_out_xilinx.c
```

用 `VideoOutXilinx_Bind(&adapter, base)` 绑定 Vivado 分配的基地址。返回 0 后调用 `VideoOutIo io = VideoOutXilinx_GetIo(&adapter);`。使用 `io` 期间要保持 `adapter` 有效。

下面的函数分两步调用。先用 `first=1` 提交模式。若返回 1，下一次任务调度时用 `first=0` 查询进度。应用应按系统时钟设置超时，超时后读取诊断状态。返回 0 表示已请求接收视频，负值表示配置失败。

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

让视频源从完整帧开始发送。间隔约 100 ms 读两次 `VideoOut_GetStatus`，确认 `enabled=1`、`frame_count` 增长、`frame_error_flags=0` 和 `phy_errors=0`。帧计数只说明 IP 接受了帧首，还要在显示器上检查彩条和边界。

## 改用显示器自动选模

平台提供 HPD 电平、DDC 读回调和发送端能力。用 `VideoOut_ConnectionInit` 初始化一次连接状态，用 `VideoOut_GetBuildCapabilities` 读取硬件能力。每轮调用一次 `VideoOut_UpdateConnection`，跨轮保留连接状态。

| 返回状态（省略 `VIDEO_OUT_POLICY_`） | 应用处理 |
|---|---|
| `DISCONNECTED` | HPD 低，输入已关闭。等待重新连接 |
| `RETRYING` | HPD 高，读取或校验失败。下一轮重试 |
| `DVI_FALLBACK` | 连续 3 次失败。上游切到 640 × 480，提交 VIC 1、RGB、无音频 |
| `NO_COMMON_MODE` | EDID 有效，但与硬件没有共同模式。检查模式掩码，不强制回退 |
| `READY` | 按 `selection.vic` 准备上游，检查链路和音频能力后提交 |
| `ERROR` | 检查参数、寄存器访问和平台回调 |

已有解析好的 EDID 时，可直接调用 `VideoOut_SelectEdidMode`。有效 EDID 缺少 HDMI VSDB 时按 DVI 处理。只在选定配置变化时重新提交。暂停上游，配置源或 VPSS 后调用以下接口。`width` 和 `height` 必须等于所选 VIC 的有效尺寸。

```c
/* RGB, audio off, muted, video enabled. */
int rc = VideoOut_ConfigureMode(&io, &selection, &caps, width, height,
                                VIDEO_OUT_COLOR_RGB, 0, 1, 1);
```

返回 0 后等待 `mode_busy=0`，确认 `active_mode` 与目标模式编号一致，再从帧首恢复视频。注意 `active_mode` 是 0～8 的编号，对应 VIC 1、4、34、16、2、3、17、18、19。

## 加入 HDMI 音频

启用 `ENABLE_HDMI_AUDIO`，选择采样率，连接 `audio_pcm_clk` 和 `s_axis_audio_pcm`。每次有效握手传一对有符号样本，`TDATA[23:0]` 为左声道，`TDATA[47:24]` 为右声道。管理模式下调用 `VideoOut_SetAudioStream` 指定本地或外部采样参考。突发握手频率不能代表采样率。

确认显示器支持所选采样率下的双声道 24 位 LPCM。将 `VideoOut_ConfigureMode` 最后三个参数改为 `1, 0, 1`。用 `VideoOut_SetAudioMute` 控制静音，用 `VideoOut_SetAudioGainQ15` 设置增益，32768 为原幅度。

## 按现象排查

| 现象 | 优先检查 |
|---|---|
| 模式提交失败 | 检查硬件模式掩码、输入宽高、DVI-only、色彩和音频能力。确认没有把 VIC 当作模式编号 |
| 计数不增长 | 检查 `aresetn`、`enabled`、`TVALID/TREADY` 和首像素的 `TUSER[0]` |
| 绿蓝互换 | 检查 RBG 字节顺序。先用纯色验证 |
| `FRAME_ERRORS` 非零 | 位 0 查行宽，位 1 查帧高，位 2 查首个 SOF 前的数据。帧高在下一帧 SOF 才检查 |
| 帧计数增长但无画面 | 检查参考时钟、PHY 错误、TMDS 约束、显示器支持的模式和布线后时序 |
| 有画面但无声音 | 检查 HDMI 链路、EDID、静音、增益和 `AUDIO_STATUS` 的欠载或溢出位 |

寄存器偏移见[寄存器表](https://github.com/ArthurPan2026/EmbeddedVideoIP/blob/main/docs/register-map.md)。硬件 ZIP 内也有 `docs/register-map.md`。
