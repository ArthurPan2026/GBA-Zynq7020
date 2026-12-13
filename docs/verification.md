# 验证矩阵

## EmbeddedAudioIP 接入记录

2026-12-13 在 Zybo Z7-20 上经 JTAG 下载同一组 PL 与 PS 产物，使用 MechPlatoon 开场场景。Board Smoke 中 ROM 加载后 3 秒的完整欠拍计数从 0 到 0。下表每行是一次独立的 10 秒窗口，四次均返回菜单并卸载 ROM。

| HDMI | 捕获 FPS | PS 提交 FPS | EVIP 输入 FPS | 欠拍 / 目标周期 | 欠拍 ppm（向下取整） |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.20 | 59.80 | 57636 / 166585467 | 345 |
| 720p60 | 59.30 | 59.20 | 59.90 | 57583 / 166585825 | 345 |
| 1080p30 | 59.30 | 59.10 | 29.90 | 57623 / 166582313 | 345 |
| 1080p60 | 59.30 | 59.20 | 59.80 | 57540 / 166582365 | 345 |

按时间顺序把 Board Smoke、四个 video_mode 和 runtime_health 的 stdout.log 传给 [音频检查脚本](../tests/board/check_audio_bridge.py)。8 次快照均在 epoch 2。首次和末次之间，帧与播放计数均增加 14492965，TX 欠流、监听丢弃、最长连续欠流及故障标志均为 0。切换 HDMI → I²S → HDMI 时硬件静音引脚状态符合路由。UART 统计无法测量耳机端电压、失真或 HDMI 音质。

整机布线后 WNS +0.504 ns、WHS +0.243 ns、TNS 和 THS 均为 0，DRC 错误 0。音频 IP 三组邮箱偏斜裕量分别为 +3.760、+3.764、+3.973 ns。HDMI FIFO 格雷码指针每模式 2 项 CDC-4，合并 8 项。1080p60 仍有 8 项 OSERDESE2 脉宽违例。

| 产物 | SHA-256 |
|---|---|
| bitstream.bit | `a790219f96506794bece8e5e5312eacec2de63199dc0bc80c3b5d461fb939174` |
| hardware.xsa | `9dffc02b85192f9c06ba90956239d86b213fd113520b10f7cedfae361ff1eeea` |
| app.elf | `c9d6ef4ace290fe08d1b08d820ba4d64728cdabb9e61c48d4ad262f86b12373b` |

### 音频集成后的 QSPI 写入

2026-12-13 使用上表的 bitstream 和 ELF 及对应 FSBL 生成 BOOT.BIN（9,511,344 字节，SHA-256 为 `b297ee3cfdd5086bdc32103baf13569015d6530f7d6b3a96fd4c670924a44131`）。Zybo Z7-20 的 W25Q128JV 从偏移 0 写入，空白检查通过，291 段读回比对共覆盖 9,511,344 字节，全部一致。写入时板卡选择 JTAG，此处记录仅覆盖烧录及读回。

## 验证层级

| 层级 | 内容 | 结果归档 |
|---|---|---|
| 主机 | EDID、模式选择、ROM 进度、CMake、流程与 QoR 解析 | host 测试日志 |
| 形式化 | 系统 RTL（`tests/formal/rtl/`）与 GBA 核心子模块（`tests/formal/gba_core/`）属性证明 | SymbiYosys + GHDL 日志 |
| RTL | GBA 核心 golden 场景、系统接口、视频缩放路由和 PCM 采样节奏 | Vivado/GHDL testbench 记录 |
| 实现 | route 后 setup/hold、bus-skew、DRC、时钟拓扑 | hardware run 报告 |
| 软件 | platform、FSBL、应用 ELF 与 BOOT 身份 | stage run 与 bundle |
| 运行 | UART、帧计数、HDMI、VDMA 和音频状态 | `board-runtime` UART run |
| 采集 | 四模式尺寸、扫描率、图像和 PCM | Windows DirectShow 或显式 Linux ALSA suite |
| 人工 | 菜单交互、残影、滚动及显示观察 | 日期与确认项目 |
| QSPI | 指定器件写入与 blank-check | `deploy_qspi` 关闭回读，`deploy_qspi_release` 开启回读 Verify |

每份记录关联源码或输入树哈希、工具、目标板、run ID 和产物 SHA-256。完整输出保存在 `build/fpga-flow/`，精简结果进入文档。

最终实现门禁要求 setup WNS、hold WHS 严格为正，TNS/THS 为 0，bus-skew 通过，实际 DRC Error 为 0。1080p60 OSERDESE2 pulse-width 以超频实验项记录。

## 2026-12-12 性能修复验证

板卡为 Zybo Z7-20，工具链为 Vivado/Vitis 2025.2.1。基线为 53a637e 加当时未提交的性能修复。测试使用 FPGAFlow 6ad16e5 加 UART 扩展和 EmbeddedVideoIP 1.1.2。构建输入指纹、产物哈希和逐窗口结果见[可机读汇总](evidence/verification-summary.json)。

| 同场景对照 | 优化前 | 优化后 |
|---|---:|---:|
| MechPlatoon 首个重负载窗口欠拍次数 | 188417 | 57516 |
| 欠拍比例 | 1130 ppm | 345 ppm |
| 《我们的太阳》冷启动欠拍 | 3928 | 0 |
| CPU Turbo | 关闭 | 关闭 |
| cycle_precalc | 4096 | 4096 |

在 MechPlatoon 开场动画的同场景对照中，10 秒测量窗口内的欠拍次数减少约 69.5%。以上为定位阶段对照，其他游戏和场景需要分别测量。参阅[统计口径和优化说明](performance.md)。

### 四档正式测量

每行一个 10 秒窗口。间隔单位为 ms，捕获使用 10 ms 采样，提交使用视频任务时间戳。欠拍比例按实际分子和分母复算。

| 模式 | 捕获 fps | 提交 fps | EVIP fps | 欠拍 / 目标周期 | ppm | 连续欠拍峰值 | 捕获 / 提交间隔 | 运行编号 |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| 480p60 | 59.30 | 59.20 | 59.80 | 57467 / 166585516 | 344 | 9 | 20 / 30 | 20261212T100201Z-b7bb4d6b33 |
| 720p60 | 59.30 | 59.30 | 59.90 | 57519 / 166585751 | 345 | 9 | 20 / 30 | 20261212T100303Z-765bf5aa24 |
| 1080p30 | 59.30 | 59.10 | 30.00 | 57631 / 166670656 | 345 | 8 | 20 / 40 | 20261212T100409Z-f26107513d |
| 1080p60 | 59.20 | 59.30 | 59.90 | 57583 / 166582354 | 345 | 9 | 30 / 20 | 20261212T100520Z-5ba1f4a89e |

Board Smoke 和 Board Runtime 通过。四个模式分别返回菜单并额外验证一次 ROM 冷启动及三个 10 秒窗口。各档冷启动为零，首窗为 345 ppm，后两窗为零。一次辅助查询超时，已排除并重新加载。跨退出测量正确失效。

### 游戏和输入

MechPlatoon、我们的太阳、电梯大战、白金光、缩小帽及黄金太阳各检查一次 3 秒冷启动和三个 10 秒窗口。冷启动均为零欠拍。18 个长窗口中仅 MechPlatoon 首窗有欠拍，57392 / 166670256，344 ppm。捕获和提交均为 59.30～59.40 fps，最长间隔分别为 20 和 30 ms。各游戏退出前检查 HDMI、VDMA、DMA 和 PCM，未见错误或溢出。

缩小帽选档、黄金太阳读档与方向输入、白金光进出建筑及我们的太阳读档使用同一硬件和更早的诊断 ELF（哈希前缀 691ce811）。不能将这些交互记录归到后续 ELF。

### 实现和回归

| 指标 | 发布硬件 20261211T103712Z-c88b3faaff | v1.1.0 20261212T065936Z-c4653a6a64 |
|---|---:|---:|
| LUT | 33682 | 33885 |
| FF | 33003 | 33712 |
| BRAM | 132 / 140 | 132 / 140 |
| WNS / WHS (ns) | 0.589 / 0.233 | 0.522 / 0.204 |
| TNS / THS (ns) | 0 / 0 | 0 / 0 |
| DRC 错误 | 0 | 0 |
| CDC-4 / CDC-6 | 8 / 8 | 8 / 8 |
| CDC-15 | 2456 | 2668 |

Bus-skew 通过。CDC-15 增加 212 项。1080p60 仍保留 8 条 OSERDESE2 最小周期实验例外。Host 12 项、PS CBMC 22 项、性能断言 9 项及板测脚本 8 项通过。RTL 工程、冒烟、顶层、存储、CPU 和系统阶段均通过，部分阶段按指纹复用。AXI-Lite 与 DDR 仲裁完成局部安全性和可达性检查，性能窗口通过定向仿真与归纳证明。上述验证不覆盖整个 SoC 的形式化等价性。

### 构建身份与限制

- 性能数据对应硬件 20261212T065936Z-c4653a6a64、应用 20261212T095944Z-fffb5792d5。
- 后续应用 20261212T103702Z-671abd5908 在系统设置的“关于”页显示 v1.1.0。已通过 JTAG 下载和页面显示、返回检查。该 ELF 的四模式复测已停止，未计入上表。
- ROM 冷启动指从菜单加载游戏。整板断电启动单独记录。

## v1.1.0 QSPI 烧录记录

2026-12-12，Zybo Z7-20 使用硬件 `20261212T065936Z-c4653a6a64`、平台 `20261212T074917Z-91560e7bf8` 和包含版本显示的应用 `20261212T103702Z-671abd5908` 生成 [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.0/BOOT.BIN)。

- 镜像为 9,496,752 字节，SHA-256 为 `ad636b09ffaa3025bef8e218f1b585ab6334b0a5452fa4529aced9ee36c8ac6e`。
- `program_flash` 从偏移 0 写入，启用 `-blank_check -verify`，写入与读回校验均成功。
- 整板断电后从 QSPI 启动成功，由板端操作者人工确认。

## v1.0.1 QSPI 烧录记录

2026-12-11，Zybo Z7-20 使用 Vitis 2025.2.1 的 `program_flash` 执行 `deploy_qspi_release`（运行编号 `20261211T131542Z-e288a8d99b`）。此次写入的 [v1.0.1 BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.0.1/BOOT.BIN) 对应提交 `31c379e062f813d57aa2c7dfce758a9cde3e121f`，SHA-256 为 `90fd329bf15bf068f513f903048525b96d23db848a856f02ae08f606d009c747`。

- Flash 型号为 `w25q128jv-qspi-x4-single`，写入偏移为 `0`。
- 擦除后空白检查与整镜像回读校验均通过，编程器报告 `Flash Operation Successful`。
- QSPI 断电冷启动尚待验证。
