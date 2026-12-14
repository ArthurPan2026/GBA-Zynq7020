# GBA-Zynq7020

GBA-Zynq7020 在 Digilent Zybo Z7-20 上运行 Game Boy Advance 游戏。FPGA 逻辑执行 GBA 核心并输出音视频，ARM 处理器运行 FreeRTOS，负责中文菜单、USB 手柄、SD 卡和存档管理。

## 版本状态

[下载 v1.1.1 启动镜像及完整工程产物](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.1)。本版改善 J5 耳机播放和 HDMI 音频，已在 Zybo Z7-20 上完成 QSPI 写入。本次未做 Flash 读回校验或断电冷启动验证。

## 主要功能

- 内置 MIT 许可的 Cult-of-GBA Open BIOS，支持 SD 卡加载游戏和管理存档。
- 中文 LVGL 菜单提供游戏列表、卡带详情和系统设置，支持 USB 手柄和板载按键。
- 支持 480p60、720p60、1080p30 和 1080p60，提供 EDID 协商、模式预览和 DVI 恢复。
- HDMI 和板载 SSM2603 共用 48 kHz、24 位双声道 PCM，支持直流阻断、抗混叠滤波、耳机静音渐变和 UART 诊断。

## 系统架构

![GBA 系统架构](docs/architecture/gba-overview.svg)

PS 将游戏装入 DDR。PL 捕获 240×160 帧，PS 检查帧银行并转换像素。VDMA 送出选定帧，画布模块完成缩放，EmbeddedVideoIP 负责显示输出。

## 快速开始

安装 Vivado/Vitis 2025.2.1、Python 3.15 和 [FPGAFlow v1.2.0](https://github.com/ArthurPan2026/FPGAFlow)。按[开始使用](docs/getting-started.md)配置工具和板卡，在仓库根目录运行以下命令。

```sh
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

## 工程与依赖

| 位置 | 内容 |
|---|---|
| `vivado/gba-zynq7020.xpr` | Vivado 工程入口与 Block Design 引用 |
| `src/rtl/` | GBA 核心（含 Cult-of-GBA BIOS）、视频缩放路由与系统 RTL |
| `src/ps/app/src/` | FreeRTOS 应用、LVGL 9.6 UI、USB、FatFs 存储与音视频管理 |
| `ip-repo/embedded-video-ip/` | 从 canonical release 导入的 EmbeddedVideoIP 硬件 IP |
| `ip-repo/embedded-audio-ip/` | [EmbeddedAudioIP 0.2.0](https://github.com/ArthurPan2026/EmbeddedAudioIP/releases/tag/v0.2.0) 硬件 IP，配套驱动在 `src/ps/app/src/Audio/Lib/` |
| `tests/` | 主机测试、RTL 仿真、GBA 核心与系统 RTL 形式化验证（SymbiYosys） |
| `fpga-project.toml`、`fpga-workspace.toml` | 阶段、验证套件、依赖与跨项目工作流定义 |

EmbeddedVideoIP 当前锁定 `1.1.2 / coreRevision 5`（VLNV `panfpga.org:video:embedded_video_ip:2.0`），发布包与目录树哈希保存在 `ip-repo/embedded-video-ip-DEPENDENCY-LOCK.json`。

## 验证范围

v1.1.1 在 MechPlatoon 开场及战斗场景完成 J5 实听，原先的左声道反复爆音未再出现。升级时请使用同一版本的 bitstream、XSA 和 ELF。

此前版本已完成 Zybo Z7-20 的 JTAG 板级验证，覆盖游戏加载、输入、返回菜单、四档 HDMI 输出及性能测量。1080p60 使用实验性串行化配置，已知时序限制、测试场景及测量数据见[验证说明](docs/verification.md)。

## 文档导航

| 任务 | 文档 |
|---|---|
| 配置开发环境、首次下载 | [开始使用](docs/getting-started.md) |
| 理解 PL、PS 和显示链路 | [系统架构](docs/architecture.md) · [PS 软件架构](docs/software-architecture.md) |
| 接入或调试手柄 | [输入与 USB Host](docs/input.md) |
| 更新依赖、编译、仿真及部署 | [构建与测试](docs/build-and-test.md) |
| 测量帧率和欠拍、核对结果 | [性能测量](docs/performance.md) · [验证说明](docs/verification.md) |
| 查询版本变化 | [更新日志](CHANGELOG.md) |

## 许可与免责声明

自有 RTL 使用 CERN-OHL-W-2.0，自有 PS 应用使用 Apache-2.0，文档使用 CC-BY-4.0。GBA 核心、开源 BIOS、字体与第三方组件的许可归属见[许可范围](LICENSES/README.md)。

### 免责声明 / Legal Notice

1. **非官方项目与商标声明**：本项目为个人开源 FPGA 学习与技术研究项目，与 Nintendo Co., Ltd. 无任何隶属、授权或赞助关系。Game Boy Advance / GBA 为 Nintendo Co., Ltd. 的注册商标。
2. **无版权 ROM 与专有 BIOS**：本仓库及发布固件不包含任何商业游戏 ROM 或官方专有 BIOS（仅内置 MIT 协议开源 Cult-of-GBA BIOS）。使用者须自行确保所用 ROM 镜像来源合法。
3. **非商业与现状条款（AS-IS）**：本项目仅供学习与技术交流使用，所有软硬件设计均按“现状（AS-IS）”提供，不作任何明示或默示担保，使用风险与责任由使用者自行承担。
