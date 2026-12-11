# 验证矩阵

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

较早的交付记录见[2026-11-25 dev.15 交付验证](validation-2026-11-25-delivery.md)，历史模式恢复见[1080p30 切换记录](validation-2026-11-22-1080p30.md)。

dev28 四模式板端/采集卡数据见[2026-12-03 验证记录](validation-2026-12-03-dev28.md)，2026-12-10 形式化验证、核心修复与 BIOS 切换记录见[核心排查](investigation-2026-12-10-boktai-core-fixes.md)与[BIOS 与时序排查](investigation-2026-12-10-bios-and-cputurbo-fixes.md)。

## v1.0.1 QSPI 烧录记录

2026-12-11，Zybo Z7-20 使用 Vitis 2025.2.1 的 `program_flash` 执行 `deploy_qspi_release`（运行编号 `20261211T131542Z-e288a8d99b`）。此次写入的 [v1.0.1 BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.0.1/BOOT.BIN) 对应提交 `31c379e062f813d57aa2c7dfce758a9cde3e121f`，SHA-256 为 `90fd329bf15bf068f513f903048525b96d23db848a856f02ae08f606d009c747`。

- Flash 型号为 `w25q128jv-qspi-x4-single`，写入偏移为 `0`。
- 擦除后空白检查与整镜像回读校验均通过，编程器报告 `Flash Operation Successful`。
- QSPI 断电冷启动尚待验证。
