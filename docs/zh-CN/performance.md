# 性能测量与优化

[English](../en/performance.md) · **简体中文** · [首页](../../README.zh-CN.md)

## 测量对象与周期

捕获帧率来自 PL 发布的帧序号，提交帧率来自 PS 成功提交次数。EmbeddedVideoIP 的 FRAME_COUNT 统计接受的 SOF。1080p30 下前两项仍约为 59 fps，第三项约为 30 fps。

旧 STATUS1 只有低 14 位。一次测量实际欠拍 188411，旧值为 8187。独立快照按实际调度事件统计有效目标周期，不使用标称频率估算。窗口差采用 32 位无符号模减，最长窗口为 120 秒。

```text
ppm = floor(delta_missing * 1000000 / delta_target)
通过条件为 delta_missing * 10000 < delta_target * 6
```

比较前扩展至 64 位。599 ppm 可以通过，600 ppm 失败。活跃游戏必须有正的分母。冷启动另要求首次有效运行至检查结束的累计欠拍为零。

## 硬件契约

ABI 2.1 的 PERF_SNAPSHOT 位为 5。旧 STATUS1 仍保留低 14 位欠拍值，运行诊断使用独立的 32 位快照。新应用启动时校验契约 Build ID 和能力位。

| 地址 | 数据 |
| --- | --- |
| 0x294、0x298 | 请求序号和翻转位 |
| 0x29C、0x2A0 | 应答序号和翻转位 |
| 0x2A4 | bit 0 为核心使能，bit 1 为复位，bit 2 为锁速，bit 3 表示已开始有效周期 |
| 0x2A8 | 退出有效周期状态的累计次数 |
| 0x2AC、0x2B0 | 欠拍和目标周期累计值 |
| 0x2B4 | 当前观测区间的最长连续欠拍 |
| 0x2B8、0x2BC | 捕获帧序号和 ROM 代次 |
| 0x2C0 | 快照时的预计算余量 |

由 PS 通过 PsGbaRegs_Perf 独占发起请求。请求序号最高位表示开始新的观测区间，快照采样后只重置峰值和连续长度。累计计数继续运行。调用者等待两个应答字段都匹配后再读取结果。视频复制仍使用独立的帧邮箱。

寄存器定义以[PS–PL 契约](../../config/ps-pl-contract.json)为准。

## 窗口有效性与时间基准

监测 ROM generation、硬件 epoch、视频模式请求及热插拔代次。退出、重启、复位、模式切换或握手失败使窗口失效。跨退出测试应报告 `valid=0 reason=runtime_changed`。菜单只验证显示健康和欠拍归零。

FreeRTOS tick 用于窗口计时。XTime 换算将整个 COUNTS_PER_SECOND 宏作为除数，避免宏内部除法改变运算顺序。主机收到提示符的时间还包含串口输出。视频任务维护 64 位累计复制耗时，诊断读取已发布的单字平均值，窗口使用独立的模差。

## 两个独立瓶颈

运行中的长串口诊断曾让提交间隔达到约 150 ms。精简自动输出后提交间隔降至约 20 ms，核心仍有约 1130 ppm 欠拍。保留手动诊断入口。

原有 EWRAM 窄写路径读取完整字、合并目标字节再写回。Zynq 实现通过 AXI WSTRB 直接更新目标字节，减少 8 位和 16 位写入产生的 DDR 事务。保留仲裁策略、核心周期调度、帧银行一致性检查和非原生字节选通实例的读改写路径。

## 手动复测

在稳定菜单运行 `rom list` 获取本次 SD 卡扫描的文件列表。使用 `rom index N` 加载编号 N 的游戏，编号从 0 开始。先通过 `rom status` 确认路径，再运行 `fps 3 100` 检查冷启动，随后运行 `fps 10 100`。游戏运行期间不要切换显示模式或退出游戏。

FPS_RESULT 仅在 valid=1 时可用于验收。10 秒游戏窗口内，捕获与提交各为 58.00～60.50 fps，输入 SOF 按显示模式分别为 29～31 或 59～61 fps。欠拍比例使用实际目标周期计数，严格小于 600 ppm。峰值超过 16666 个连续目标周期时需检查长停顿。捕获间隔由 RTOS 周期采样观测，提交间隔由视频任务记录，任一达到 100 ms 即失败。

BLIT_WINDOW 的 unsafe、timeout、bank、rom、writer、descriptor、submit 分别统计无安全显示缓冲、快照超时、银行代次变化、ROM 切换、写入冲突、描述符异常和提交错误。不要将安全丢弃计作成功提交。

## 回归

- 在 OSS CAD Suite 环境执行 `python3 tests/formal/rtl/check_perf_window.py`，从实际顶层提取观测逻辑执行 Icarus 仿真与 Yosys 归纳证明。
- 在项目根目录执行 `python3.15 -m unittest discover -s tests/board` 检查两套配置一致性、串口模拟和错误窗口拒绝。
- 使用 tests/host/ps/test_perf_budget.c 做主机测试和 CBMC 检查，包含 tests/host/ps/stubs、src/ps/app/src 和 src/generated/ps 三个头文件目录。

## 独立复核

使用 `python3 scripts/board/check_perf_evidence.py --count 1 metrics.json` 复核单个 60 Hz 模式窗口，30 Hz 时增加 `--hz 30`。多步记录按实际窗口数指定 count。该工具读取原始 UART 或 FPGAFlow 指标文件。[脱敏汇总](../evidence/verification-summary.json)另按 series、game、mode 和 window 标识窗口，window 为 0 表示 ROM 冷启动检查。
