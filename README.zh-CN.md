# GBA-Zynq7020

[English](README.md) · **简体中文**

在 **Digilent Zybo Z7-20** 上用 FPGA 实现 Game Boy Advance。Zynq-7020 的可编程逻辑（PL）运行游戏硬件，ARM 处理系统（PS）运行 FreeRTOS，管理 USB 手柄、存储和 LVGL 菜单。v1.1.3 默认使用英文，可在系统设置中切换为简体中文。

[已发布版本 v1.1.3](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.3) · [首次启动](docs/zh-CN/getting-started.md) · [构建与测试](docs/zh-CN/build-and-test.md) · [实测记录](docs/zh-CN/verification.md)

**v1.1.3**　支持通用 USB HID 手柄、按键学习、摇杆校准、游戏内音量条、双语菜单、三秒开机灯效和五种灯光模式。自动显示模式优先选择 1080p60，保留双键安全启动。[操作说明](docs/zh-CN/getting-started.md) · [手柄与兼容性](docs/zh-CN/input.md)

## 技术规格与功能

| 子系统 | 实现 |
|---|---|
| 游戏硬件 | GBA 核心，内置经本地修订的 Cult-of-GBA BIOS，默认关闭 Turbo |
| 显示 | 240 × 160 源画面，最近邻缩放，HDMI 输出和 DVI 回退 |
| 模式 | 480p60、720p60、1080p30、1080p60（自动首选，有串行器时序例外） |
| 音频 | 48 kHz、每声道 24 位立体声 PCM，HDMI 和 I²S 输出，SSM2603 驱动 J5 |
| 输入 | 板载按键、USB HID、XUSB、部分 Switch 模式和实验性专用协议 |
| 存储 | SD 卡、FAT32 检查、卡带存档和首次覆盖前备份 |
| 开发工具 | Vivado/Vitis 2025.2.1、Python 3.15、FPGAFlow 1.5.0 |

## 系统架构

![游戏像素从采集 RAM 经 PS 进入 DDR 和 VDMA，I²S 与 HDMI 共用 PCM。](docs/architecture/gba-overview.zh-CN.svg)

*图 1　PS 转换采集帧并写入显示缓冲，音频处理在 PL 内完成。箭头只表示数据流向。* [架构说明](docs/zh-CN/architecture.md)

## 性能实测

**表 1　Zybo Z7-20 上的 MechPlatoon 开场动画，v1.1.0 性能构建。** 每行对应独立的 10 秒窗口。输入帧率按 EmbeddedVideoIP 接收的帧起始事件统计。

| 模式 | 捕获 (fps) | PS 提交 (fps) | 输入 (fps) | 欠拍 / 目标周期 | 比例 (ppm) |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.20 | 59.80 | 57467 / 166585516 | 344 |
| 720p60 | 59.30 | 59.30 | 59.90 | 57519 / 166585751 | 345 |
| 1080p30 | 59.30 | 59.10 | 30.00 | 57631 / 166670656 | 345 |
| 1080p60 | 59.20 | 59.30 | 59.90 | 57583 / 166582354 | 345 |

另一组同场景对照中，欠拍比例从 1130 降至 345 ppm。六款游戏加载后的前 3 秒均为零欠拍。[测量方法](docs/zh-CN/performance.md) · [运行编号及范围](docs/zh-CN/verification.md)

## 快速开始

先备份存档。从[发布页](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.3)下载 `BOOT.BIN` 和 `SHA256SUMS`。将镜像放在 FAT32 SD 卡根目录，合法取得的游戏放入 `games/`。断电时选择 SD 启动，连接 HDMI 后上电。[配置与排错](docs/zh-CN/getting-started.md)

## 源码构建

[安装工具](docs/zh-CN/getting-started.md)后，在仓库根目录运行以下命令。

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

## 验证范围与限制

v1.1.3 布线后 WNS 为 +0.524 ns，WHS 为 +0.240 ns。**1080p60 仍有串行器最小周期违例，最差裕量为 −0.320 ns。** 已通过 JTAG 运行并写入 QSPI，未做 Flash 读回或断电启动验证。上表为历史性能数据。

## 工程与文档

| 内容 | 入口 |
|---|---|
| 硬件 | `vivado/gba-zynq7020.xpr`、`src/rtl/` · [系统架构](docs/zh-CN/architecture.md) |
| FreeRTOS 应用 | `src/ps/app/src/` · [软件架构](docs/zh-CN/software-architecture.md) · [USB 输入](docs/zh-CN/input.md) |
| 集成 | `ip-repo/`、`fpga-project.toml`、`fpga-workspace.toml` · [构建与测试](docs/zh-CN/build-and-test.md) |
| 回归 | `tests/` · [性能测量](docs/zh-CN/performance.md) · [验证记录](docs/zh-CN/verification.md) |
| 版本 | [更新日志](CHANGELOG.zh-CN.md) |

## 致谢与许可

项目使用 [Cult-of-GBA BIOS](https://github.com/Cult-of-GBA/BIOS)、[EmbeddedVideoIP](https://github.com/ArthurPan2026/EmbeddedVideoIP) 2.1.0、[EmbeddedAudioIP](https://github.com/ArthurPan2026/EmbeddedAudioIP) 0.3.0 和 [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow)。GBA 核心、自有 RTL、PS 代码、文档和第三方组件见[许可范围](LICENSES/README.zh-CN.md)。

1. **非官方项目与商标声明**：本项目为个人开源 FPGA 学习与技术研究项目，与 Nintendo Co., Ltd. 无任何隶属、授权或赞助关系。Game Boy Advance / GBA 为 Nintendo Co., Ltd. 的注册商标。
2. **无版权 ROM 与专有 BIOS**：本仓库及发布固件不包含任何商业游戏 ROM 或官方专有 BIOS（仅内置 MIT 协议开源 Cult-of-GBA BIOS）。使用者须自行确保所用 ROM 镜像来源合法。
3. **非商业与现状条款（AS-IS）**：本项目仅供学习与技术交流使用，所有软硬件设计均按“现状（AS-IS）”提供，不作任何明示或默示担保，使用风险与责任由使用者自行承担。
