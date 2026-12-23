# V3.0 TX AXI-Lite 寄存器

[English](register-map.md) · **简体中文**

[v3 音频接线、时钟与运行控制](audio-v3.zh-CN.md)

地址均为字节偏移，数据宽度为 32 位，写操作遵循 WSTRB。模式不支持、输入尺寸不符、链路组合非法或字段越界时返回 SLVERR。

## 寄存器总览

| 偏移 | 名称 | 访问 | 含义 |
|---:|---|---|---|
| 0x00 | CONTROL | R/W | 视频使能、VIC、链路、色彩、音频、提交与清错 |
| 0x04 | INPUT_SIZE | R/W | [15:0] 输入宽度，[31:16] 输入高度 |
| 0x08 | STATUS | R | 流状态、模式掩码、链路能力、时钟诊断与 PHY 错误 |
| 0x0C | FRAME_COUNT | R | 已接受的帧首标志数量 |
| 0x10 | FRAME_ERRORS | R | SOF/EOL 尺寸监测的锁存错误 |
| 0x14 | AUDIO_GAIN_Q15 | R/W | 无符号 Q1.15 HDMI PCM 增益，范围 0～32768 |
| 0x18 | AUDIO_STATUS | R | 音频使能、FIFO 欠载或溢出、PHY 错误 |
| 0x1C | SUPPORTED_VICS | R | [8:0] |
| 0x20 | AUDIO_COMMAND | RW | [16:0] |
| 0x24 | AUDIO_ENGINE_STATUS | R | [16:0] |
| 0x28 | TX_ABI | R | 0x45560300 + MANAGED_AUDIO |

### CONTROL (0x00)

| Bits | 名称 | 含义 |
|---:|---|---|
| 0 | STREAM_ENABLE | 允许接收 AXI 视频输入 |
| 12:9 | MODE | ID 0–8 → VIC 1, 4, 34, 16, 2, 3, 17, 18, 19 |
| 3 | HDMI_LINK | 0 选 DVI，1 选 HDMI，DVI-only 不支持 1 |
| 4 | YCBCR | 0 选 RGB，1 选 YCbCr 4:4:4。DVI 安全模式和 DVI-only 忽略此位 |
| 5 | HDMI_AUDIO_ENABLE | 请求 HDMI 音频，需要硬件能力及 HDMI 链路 |
| 6 | AUDIO_MUTE | 请求静音 |
| 7 | MODE_COMMIT | 写 1 原子提交暂存尺寸及链路、模式和色彩 |
| 8 | CLEAR_ERRORS | 写 1 清除模式、帧和音频锁存错误 |

修改位 12:9, 4:3 必须在同一次写入中置 MODE_COMMIT。拒绝写入时保留原配置。时钟档位改变或失败重试时重新切换时钟。位 7、8 为脉冲，读回为零。

### STATUS (0x08)

| Bits | 含义 |
|---:|---|
| 0 | 输入流已启用 |
| 1 | 模式切换忙 |
| 2 | 模式切换错误 |
| 28:25 | 当前模式编号 |
| 5 | 暂存尺寸与已编入的模式匹配 |
| 10 | 仅支持 DVI |
| 11 | 软件请求的 HDMI 链路位 |
| 12 | 存在锁存的帧尺寸错误 |
| 18:13 | 发送器时钟和运行时诊断状态 |
| 20:19 | 同步后的 TMDS PHY 错误位 |
| 21 | 已编入 HDMI 音频能力 |
| 24:22 | ID 0–6 → 32, 44.1, 48, 96, 192, 88.2, 176.4 kHz |

### FRAME_ERRORS (0x10)

| Bit | 含义 |
|---:|---|
| 0 | 接收的行长度与设定宽度不同 |
| 1 | 帧行数与设定高度不同，在下一帧 SOF 检查 |
| 2 | 首个 SOF 前收到视频数据 |

仅在 TVALID 与 TREADY 同时有效时计数。尺寸错误只用于诊断，不裁剪输入。

### AUDIO_STATUS (0x18)

| Bit | 含义 |
|---:|---|
| 0 | HDMI 音频包已启用 |
| 1 | 音频 FIFO 欠载锁存 |
| 2 | 音频 FIFO 溢出锁存 |
| 4:3 | 同步后的 TMDS PHY 错误位 |

## 提交顺序

先配置视频源或 VPSS，再将目标宽高写入 INPUT_SIZE。将 VIC、链路、色彩、音频与 MODE_COMMIT 一并写入 CONTROL，等待 STATUS[1] 清零并检查错误。输入宽高必须与目标模式一致。

## V3.0 RX

偏移以字节为单位，完整枚举见 video_rx.h。

| Offset | Register |
|---|---|
| 0x00 | ID 0x45560300 |
| 0x04 / 08 / 0C / 10 / 14 | CONTROL / LINK / EVENTS / MASK / DDC_READS |
| 0x40 / 44 | CLOCK_KHZ / TAPS |
| 0x48 | REF_VALID [0] |
| 0x80 / 84 / 88 / 8C | SIZE / TOTAL / FRAMES / DROPS |
| 0x90 / 94 / 98 / 9C | AVI / N / CTS / PACKETS |
| 0xA0 / A4 / A8 / AC | ERRORS / CORRECTIONS / BAD_FRAMES / INFO |
| 0x100–0x1FF | EDID active |
| 0x200–0x2FF | EDID shadow |
