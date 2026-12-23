# GBA-Zynq7020

[English](README.md) · **简体中文**

在 **Digilent Zybo Z7-20** 上用 FPGA 实现 Game Boy Advance。Zynq-7020 的可编程逻辑（PL）运行游戏硬件，ARM 处理系统（PS）运行 FreeRTOS，管理 USB 手柄、存储和 LVGL 菜单。界面默认使用英文，可在系统设置中切换为简体中文。

**v2.0.1**　耳机和 HDMI 可分别调节音量与静音，快捷键控制哪一路由你决定。在游戏库按 SELECT 收藏，按两次左键从全部游戏进入收藏。 [手柄操作](docs/zh-CN/input.md) · [游戏库与存档指南](docs/zh-CN/v2-preview.md)

> **升级前请完整备份 SD 卡。** v2.0.0 更改了硬件接口、存档格式和目录结构。请使用整套新版镜像。固件不会自动导入 v1.x 存档、即时存档或设置。

[下载 v2.0.1](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v2.0.1) · [首次启动](docs/zh-CN/getting-started.md) · [构建与测试](docs/zh-CN/build-and-test.md) · [实测记录](docs/zh-CN/verification.md) · [更新日志](CHANGELOG.zh-CN.md)

HDMI 和耳机可同时播放，音量和静音独立控制。游戏时建议使用 **720p60**。 [手柄设置](docs/zh-CN/input.md)

## 技术规格与功能

| 子系统 | 实现 |
|---|---|
| 游戏硬件 | GBA 核心，内置经本地修订的 Cult-of-GBA BIOS，默认关闭 Turbo |
| 显示 | 240 × 160 源画面，最近邻缩放，HDMI 输出和 DVI 回退 |
| 模式 | 480p60、720p60、1080p30、1080p60（自动首选，有串行器时序例外） |
| 音频 | 48 kHz、每声道 24 位立体声 PCM，HDMI 和 I²S 输出，SSM2603 驱动 J5 |
| 输入 | 板载按键、USB HID、XUSB、部分 Switch 模式和实验性专用协议 |
| 存储 | FAT32、exFAT 数据卡，独立卡带档案、即时存档和回溯 |
| 开发工具 | Vivado/Vitis 2025.2.1、Python 3.15、FPGAFlow 2.0.1 |

## 系统架构

![游戏像素从采集 RAM 经 PS 进入 DDR 和 VDMA，I²S 与 HDMI 共用 PCM。](docs/architecture/gba-overview.zh-CN.svg)

*图 1　PS 转换采集帧并写入显示缓冲，音频处理在 PL 内完成。箭头只表示数据流向。* [架构说明](docs/zh-CN/architecture.md)

## 性能实测

下表为 v1.1.7 四模式历史实测。v2.0.0 的验证范围见[版本记录](docs/zh-CN/verification.md)。

**表 1　v1.1.7 在 Zybo Z7-20 上的四档实测。** 每档用 `rom fresh` 从头载入 MechPlatoon 后独立测量 10 秒。输入列按 EmbeddedVideoIP 接收的帧起始事件统计。

| 模式 | 捕获 (fps) | PS 提交 (fps) | 输入 (fps) | 欠拍 / 目标周期 | 比例 (ppm) |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.30 | 59.90 | 33049 / 166670265 | 198 |
| 720p60 | 59.40 | 59.30 | 60.00 | 33064 / 166670266 | 198 |
| 1080p30 | 59.30 | 59.30 | 30.00 | 32839 / 166670260 | 197 |
| 1080p60 | 59.40 | 59.30 | 60.00 | 33031 / 166670276 | 198 |

四档欠拍率均低于 600 ppm，未记录 DMA 错误或故障。[测量方法](docs/zh-CN/performance.md) · [运行编号及范围](docs/zh-CN/verification.md)

## 快速开始

**从 SD 启动**　将 [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v2.0.1/BOOT.BIN) 放在第一个 FAT32 分区的根目录，将自行合法取得的 `.gba` 放在 `games/` 下。断电选择 SD 启动，连接 HDMI 后上电。

**从 QSPI 启动**　先将同一镜像写入板载 Flash，断电选择 QSPI。系统可无卡启动，也能使用 FAT32 或 exFAT 数据卡。单分区 exFAT 卡无法直接引导 Zynq-7000。

## 源码构建

[安装工具](docs/zh-CN/getting-started.md)后，在仓库根目录运行以下命令。

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

## 验证范围与限制

![布线后资源用量](docs/architecture/resource-use.svg)

布线后使用 121.5/140 块 BRAM、67.44% LUT 和 36.66% FF，Slice 占用 96.26%。WNS +0.503 ns，WHS +0.237 ns。**推荐 720p60**。自动模式优先 1080p60，但该档独立场景仍有 9 处脉宽违例，最差 −0.320 ns。[时序、资源及验证范围](docs/zh-CN/verification.md)

## 工程与文档

| 内容 | 入口 |
|---|---|
| 硬件 | `vivado/gba-zynq7020.xpr`、`src/rtl/` · [系统架构](docs/zh-CN/architecture.md) |
| FreeRTOS 应用 | `src/ps/app/src/` · [软件架构](docs/zh-CN/software-architecture.md) · [USB 输入](docs/zh-CN/input.md) |
| 集成 | `ip-repo/`、`fpga-project.toml`、`fpga-workspace.toml` · [构建与测试](docs/zh-CN/build-and-test.md) |
| 回归 | `tests/` · [性能测量](docs/zh-CN/performance.md) · [验证记录](docs/zh-CN/verification.md) |
| 版本 | [更新日志](CHANGELOG.zh-CN.md) |

## 致谢与许可

项目使用 [Cult-of-GBA BIOS](https://github.com/Cult-of-GBA/BIOS)、[EmbeddedVideoIP](https://github.com/ArthurPan2026/EmbeddedVideoIP) 3.0.0、[EmbeddedAudioIP](https://github.com/ArthurPan2026/EmbeddedAudioIP) 1.2.0 和 [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow)。GBA 核心、自有 RTL、PS 代码、文档和第三方组件见[许可范围](LICENSES/README.zh-CN.md)。

1. **非官方项目与商标声明**：本项目为个人开源 FPGA 学习与技术研究项目，与 Nintendo Co., Ltd. 无任何隶属、授权或赞助关系。Game Boy Advance / GBA 为 Nintendo Co., Ltd. 的注册商标。
2. **无版权 ROM 与专有 BIOS**：本仓库及发布固件不包含任何商业游戏 ROM 或官方专有 BIOS（仅内置 MIT 协议开源 Cult-of-GBA BIOS）。使用者须自行确保所用 ROM 镜像来源合法。
3. **非商业与现状条款（AS-IS）**：本项目仅供学习与技术交流使用，所有软硬件设计均按“现状（AS-IS）”提供，不作任何明示或默示担保，使用风险与责任由使用者自行承担。
