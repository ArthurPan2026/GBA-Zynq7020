# GBA-Zynq7020

GBA-Zynq7020 是基于 Digilent Zybo Z7-20 的开源 FPGA 掌机系统。PL 运行 16.78 MHz GBA 核心、内置 Cult-of-GBA Open BIOS 与音视频输出管线，PS 运行 FreeRTOS 应用，提供中文 LVGL 菜单、USB 手柄、SD 卡 ROM 与存档管理。硬件使用 Vivado 2025.2.1，软件使用 Vitis 2025.2.1，构建与验证由 FPGAFlow 1.1.0 编排。

## 系统架构

![GBA 系统架构](docs/architecture/gba-overview.svg)

图 1 PS 管理应用、输入和存储，PL 执行 GBA 核心与音视频输出。PS 将 SD 卡 ROM 装入 DDR ROM 区，GBA 核心经 SDRAM 通道读取；DDR 同时保存 LVGL 菜单画布与 VDMA 使用的 XRGB8888 游戏帧。PL Capture BRAM 暂存 240×160 RGB565 帧，PS 经 AXI 读取并转换后提交，VDMA 将选定帧送入 PL 最近邻画布缩放与模式路由模块（`gba_axis_nn_canvas` / `gba_axis_video_mode_route`），再由 EmbeddedVideoIP 1.1.2 输出 HDMI 视频与 PCM 音频。帧交接见[架构说明](docs/architecture.md)。

## 使用功能

- 中文 LVGL 复古像素菜单、卡带详情、系统设置、关于与免责声明页，支持长路径水平滚动。
- SD 卡 ROM 加载、多类型存档自动识别与串口诊断，USB 手柄（XInput）及板载按键操作。
- 内置 MIT 协议 Cult-of-GBA Open BIOS，16.78 MHz 周期精确 GBA 核心运行。
- 480p60、720p60、1080p30 和 1080p60 输出，支持 EDID 协商、模式预览倒计时与 DVI 兼容恢复。
- HDMI 双声道 PCM 与板载 I²S 音频路由，菜单与游戏共享帧缓冲的首帧确认交接。

最新硬件签核（1080p60 在 XC7Z020-1 上使用超频串行化配置）：全局 post-route setup WNS 为 `+0.559 ns`，hold WHS 为 `+0.228 ns`，TNS/THS 为 `0`，DRC Error 为 `0`。历史四模式采集与资源明细见[2026-12-03 dev28 验证记录](docs/validation-2026-12-03-dev28.md)，近期核心与 BIOS 专项排查见[2026-12-10 核心排查](docs/investigation-2026-12-10-boktai-core-fixes.md)与[2026-12-10 BIOS 与时序排查](docs/investigation-2026-12-10-bios-and-cputurbo-fixes.md)。

## 开始构建

克隆本仓库，安装 [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow)（`v1.1.0`），配置 Vivado/Vitis 路径与开发板连接后运行：

```sh
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage boot --with-deps
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

仓库附带锁定版本的 EmbeddedVideoIP。更新 IP 时，在相邻目录克隆 [EmbeddedVideoIP](https://github.com/ArthurPan2026/EmbeddedVideoIP)，通过 workspace 完成验证、打包和导入：

```sh
fpga-flow --workspace fpga-workspace.toml plan --json
fpga-flow --workspace fpga-workspace.toml run --allow-side-effects --allow-destructive
```

GBA host/RTL 回归节点为可选项，使用 `--include-optional` 加入。环境准备见[开始开发](docs/getting-started.md)，阶段、缓存、验证与烧录见[构建和部署](docs/build-and-test.md)。

## 工程与依赖

| 位置 | 内容 |
|---|---|
| `vivado/gba-zynq7020.xpr` | Vivado 工程入口与 Block Design 引用 |
| `src/rtl/` | GBA 核心（含 Cult-of-GBA BIOS）、视频缩放路由与系统 RTL |
| `src/ps/app/src/` | FreeRTOS 应用、LVGL 9.6 UI、USB、FatFs 存储与音视频管理 |
| `ip-repo/embedded-video-ip/` | 从 canonical release 导入的 EmbeddedVideoIP 硬件 IP |
| `tests/` | 主机测试、RTL 仿真、GBA 核心与系统 RTL 形式化验证（SymbiYosys） |
| `fpga-project.toml`、`fpga-workspace.toml` | 阶段、验证套件、依赖与跨项目工作流定义 |

EmbeddedVideoIP 当前锁定 `1.1.2 / coreRevision 5`（VLNV `panfpga.org:video:embedded_video_ip:2.0`），发布包与目录树哈希保存在 `ip-repo/embedded-video-ip-DEPENDENCY-LOCK.json`。字体生成与维护流程见[维护说明](docs/fpga-flow-maintainer.md)。

## 验证与固化

- **形式化验证与仿真**：覆盖系统 RTL 形式化属性（`tests/formal/rtl/`）、GBA 核心子模块形式化属性（`tests/formal/gba_core/`）及定向 RTL golden 仿真（`tests/rtl/`）。
- **历史 QSPI Flash 固化记录**：此前的 `BOOT.BIN`（SHA-256 `6FC8DFA2CF6B84436453AD7765B9F79EB78E7BDE0E32FBB8B90407E66B41F14B`）已通过 `deploy_qspi_release`（`w25q128jv-qspi-x4-single`，offset `0`，开启 `blank-check` 与回读 `verify`）烧写并验证。v1.0.1 完成 JTAG 实板验收，QSPI 烧写未执行。

## 文档与许可

[系统架构](docs/architecture.md) · [构建和部署](docs/build-and-test.md) · [验证矩阵](docs/verification.md) · [2026-12-10 核心与 BIOS 排查](docs/investigation-2026-12-10-bios-and-cputurbo-fixes.md) · [维护说明](docs/fpga-flow-maintainer.md)

自有 RTL 使用 CERN-OHL-W-2.0，自有 PS 应用使用 Apache-2.0，文档使用 CC-BY-4.0。GBA 核心、开源 BIOS、字体与第三方组件的许可归属见[许可范围](LICENSES/README.md)。

## 免责声明 / Legal Notice

1. **非官方项目与商标声明**：本项目为个人开源 FPGA 学习与技术研究项目，与 Nintendo Co., Ltd. 无任何隶属、授权或赞助关系。Game Boy Advance / GBA 为 Nintendo Co., Ltd. 的注册商标。
2. **无版权 ROM 与专有 BIOS**：本仓库及发布固件不包含任何商业游戏 ROM 或官方专有 BIOS（仅内置 MIT 协议开源 Cult-of-GBA BIOS）。使用者须自行确保所用 ROM 镜像来源合法。
3. **非商业与现状条款（AS-IS）**：本项目仅供学习与技术交流使用，所有软硬件设计均按“现状（AS-IS）”提供，不作任何明示或默示担保，使用风险与责任由使用者自行承担。
