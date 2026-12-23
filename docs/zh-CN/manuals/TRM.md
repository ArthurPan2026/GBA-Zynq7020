# 01　项目与阅读路径

**第一篇　/　项目概述与技术成果**

| 篇 | 章 | 阅读目标 |
|---|---|---|
| 1 | 01–02 | 项目概述与技术成果 |
| 2 | 03–05 | 总体架构 |
| 3 | 06–10 | GBA 硬件 |
| 4 | 11–15 | 音视频 |
| 5 | 16–19 | 存储与状态 |
| 6 | 20–23 | 嵌入式软件 |
| 7 | 24–26 | 工程实现 |
| 8 | 27–30 | 验证、构建与部署 |
| 9 | 31–32 | 典型案例与演进 |

从存储卡读到 ROM、游戏核开始执行、帧写入内存和屏幕出现新画面是四个不同事件。遇到启动异常时先确定最后一个已确认的事件。第 5 章给出地址，第 11 章说明首帧交接，第 27 章列出发布证据。

# 02　贡献与复用边界

GBA 核心沿用既有 RTL，内置 BIOS 基于 Cult-of-GBA。阅读贡献时将上游处理器和图形逻辑、针对 Zynq 的移植、局部兼容性修正与工程自行设计的外围模块分开。以第 31 章的 BIOS 修正为例，可审查的改动是两个解压入口的源地址检查。

整机集成工作覆盖 PS 与 PL 的寄存器契约、游戏与菜单的帧提交、双路音频、档案与恢复。EVIP、EAIP 提供独立 IP 能力，FPGAFlow 负责构建和证据组织。审阅时以各自仓库的版本和许可核对归属。

# 03　Zynq 异构系统

**第二篇　/　总体架构**

::figure architecture/gba-overview.zh-CN.svg | PS、PL 与存储

::include zh-CN/architecture.md | PS、PL 与存储

# 04　时钟与复位

先分清控制寄存器侧、游戏核侧和显示侧。控制命令跨域后才作用到核心。显示端在模式变化时还必须等待输出恢复。禁止用软件写寄存器返回的时刻推断画面已经变化。

以暂停为例，zynq_gba_top.v 通过 pause_meta 与 pause_state 同步状态，只有状态有效且暂停位匹配才满足 pause_src_ready。复位清除确认载荷。排查超时时先看请求值，再查核心运行使能和复位，最后查返回状态。

# 05　地址与数据传输

config/ps-pl-contract.json 定义 ABI 0x00030000。PS 以字节寻址，PL 接口使用相对 DDR 基址的字偏移。以 STATE 为例，(0x14000000 − 0x10000000) ÷ 4 = 0x01000000。不要将这个结果再当作处理器地址。

| DDR | PS | PL |
|---|---|---|
| ROM | 0x100C0000 | 0x00030000 |
| STATE | 0x14000000 | 0x01000000 |
| REWIND | 0x15000000 | 0x01400000 |
| VIDEO | 0x18000000 | 0x02000000 |

# 06　游戏硬件与复位

**第三篇　/　GBA 硬件**

::include zh-CN/architecture.md | 内置 BIOS 与游戏复位

# 07　处理器与存储访问

::include zh-CN/architecture.md | 外部工作内存与观测

# 08　图层、精灵与合成

::figure architecture/video-zh-CN.svg | 按取样位置划分故障范围

从 src/rtl/gba-core/rtl 中的 gba_gpu_timing.vhd 确认当前扫描位置，再查 gba_gpu_drawer、gba_drawer_mode0、mode2、mode345 和 gba_drawer_obj，最后检查 gba_drawer_merge。将同一帧的原生画面与 HDMI 输出分开比较。若原生画面已错，先查图层输入和资源装载。若原生画面正确，沿第 11 章检查缓冲交接。

对话框能正确出现但背景错乱时，文字路径仍然可能工作。记录首个错误画面、背景模式、资源地址与复位状态，不宜直接把故障归因于色彩转换。

# 09　APU 与采样

沿 gba_sound.vhd 向下检查通道与 gba_sound_dma。上游游戏写入音频寄存器或更新样本的节拍与外部 48 kHz 传输节拍不同。对稳定保持的样本进行滤波与抽取后，双路共享同一个采样事件。定位失真时先确认两路是否在相同位置出现，再查单路增益与模拟负载。

# 10　DMA、定时器与外设

游戏内部 DMA 由 gba_dma 和 gba_dma_module 描述，计时相关入口为 gba_timer 与 gba_timer_module。游戏 DMA 影响模拟机内的存储访问。VDMA 则读取显示帧。排查音频 FIFO 补充时检查前者，排查屏幕停留在菜单时检查后者。

# 11　帧缓冲交接

**第四篇　/　音视频**

::figure architecture/frame-handoff.zh-CN.svg | 首帧扫描确认

菜单从受控入口调用 LVGL 绘制并提交画布。LVGL 刷新定时器保留对象、清除自动回调，使任务调度与手动绘制共用一个提交入口。

ROM 加载成功后，菜单保留最后一张完整加载画面。视频任务把稳定的 240×160 游戏源帧转换并提交到 VDMA 目标帧，持续请求首帧直至 VDMA 当前扫描索引匹配且通道运行。PL 视频路由与 `gba_axis_nn_canvas` 扩展游戏源帧并生成活动窗口外的边框，再送入 EmbeddedVideoIP 输出。确认后记录 generation 并继续游戏换帧，UI 读取确认状态更新模式。

# 12　视频模式与热插拔

::include zh-CN/architecture.md | 模式与恢复

# 13　HDMI 音频与采样参考

::figure architecture/audio-zh-CN.svg | 音频时基与两路输出

100 MHz × 3 ÷ 6250 = 48 kHz。样本序号描述源时间线。输出端暂时停收时，后续序号可能出现间隙。若把握手频率当作采样参考，接收端背压就会污染时基。

EVIP 根据音频参考与视频时钟组织时钟再生信息及数据岛。切换模式时分别核对采样事件、序号、PCM 接纳、音频包和接收端播放。板内计数正常只能覆盖所观测节点。

# 14　EAIP 与模拟音频

耳机路径接到 SSM2603。先检查系统选择和静音，再用 audio status 比较 PCM 源溢出及接口状态。诊断左右通道时执行 audio swap on，观察异常跟随数据还是留在同一侧，之后用 audio swap off 恢复。保留相同音量与负载进行比较。

EAIP v1.2.0 提供可选 ASRC。整机的同源分发未串入 ASRC。耳机模拟失真需要单独的模拟测量，不能从 HDMI 数字采集推出。

# 15　双路独立输出

::include zh-CN/architecture.md | 音频路径

# 16　文件系统与写保护

**第五篇　/　存储与状态**

::include zh-CN/architecture.md | SD 存档保护

# 17　游戏库与 ROM 身份

::include zh-CN/build-and-test.md | 游戏显示名与文件身份

# 18　虚拟卡带

::figure architecture/save-zh-CN.svg | 同一档案中的两类进度

::include zh-CN/v2-preview.md | 游戏进度与恢复

# 19　即时存档与安全暂停

::include zh-CN/architecture.md | 即时存档与卡带兼容性

## 保护性暂停需要等待什么

在 gba_top.vhd 中，pause_boundary 由 cpu_jump 或 cpu_debug_local(0) 触发。只有 GBA 运行、请求有效、出现安全边界、DMA 与存档维护均不忙，gba_pause_boundary 才能拉高 hold。此时仍不能立即保存。此前发出的存储请求可能尚未返回。

| 锁定后的事件 | 动作 |
|---|---|
| 出现 DMA | 解除锁定，清零 quiet，等 DMA 排空后重新捕获边界 |
| 有新请求、未完成事务或指令退休 | 保持锁定，清零 quiet |
| 持续静默 | 每拍累加，达到 100 时确认 |
| 请求撤销或核心关闭 | 清除锁定和静默计数 |

在 100 MHz 下，100 个静默周期约为 1 μs。总响应时间还包括等待边界、事务排空与跨域返回。逻辑规定 issue 优先于 completion，二者同拍时保留未完成标志。quiet 已经达到 100 后确认保持到撤销。

## 形式化性质与边界

tests/formal/rtl/pause_boundary.sby 将 gba_statemanager.vhd 中的暂停单元交给 GHDL 展开。prove 采用 ABC PDR，cover 采用 Bitwuzla，覆盖深度为 110。检查 acknowledged 蕴含 hold、初次进入锁定的上一拍具备安全边界，以及确认能在请求保持时稳定。覆盖点为 acknowledged 可达。

上述内容来自断言和任务文件。即使覆盖点可达，也不保证持续 DMA 下每次请求都能完成。结论还需关联对应提交的运行记录。

# 20　FreeRTOS 任务与所有权

**第六篇　/　嵌入式软件**

::include zh-CN/software-architecture.md | 模块与所有权

## 栈与调度预算

下表来自 main.c 和 Common/Inc/ps_project_config.h。栈以 configMINIMAL_STACK_SIZE 的倍数表示，优先级为相对空闲任务的增量。它们是配置值，实际占用需测栈水位。

| Task | Stack | Priority |
|---|---|---|
| Monitor | 32 | +3 |
| Video | 8 | +2 |
| Console | 10 | +2 |
| UI | 14 | +2 |
| Storage | 32 | +2 |
| Save | 32 | +1 |
| LED | 6 | +1 |

存储和保存命令队列深度均为 4，入队等待预算为 1000 ms。快照确认等待为 100 ms。分析界面迟滞时分别记录等待队列、硬件应答和介质写入，不能将单个等待预算当成完整操作耗时。

# 21　USB 输入交接

::include zh-CN/input.md | 从菜单进入游戏

::include zh-CN/input.md | 配置和诊断

# 22　LVGL 与游戏切换

::include zh-CN/software-architecture.md | 关键流程

::include zh-CN/build-and-test.md | 中文字体

# 23　系统服务与指示灯

::include zh-CN/architecture.md | LedController 1.0.0

# 24　RTL 变更与实现范围

**第七篇　/　工程实现**

::include zh-CN/build-and-test.md | 限制综合和实现范围

# 25　布线后资源

来自硬件运行 {{release.hardware_run}} 的 hold_util_after.rpt。下表四类资源中 BRAM 使用率最高。图中的 Slice 占用已超过 96%，新增逻辑还要关注打包和布局。若增加完整帧缓存，先计算宽度、深度和端口导致的实际块数，再核对布局约束。

| Resource | Used | Device | % |
|---|---|---|---|
| LUT | {{hold_util_after.lut.used}} | {{hold_util_after.lut.available}} | {{hold_util_after.lut.percent}} |
| FF | {{hold_util_after.ff.used}} | {{hold_util_after.ff.available}} | {{hold_util_after.ff.percent}} |
| BRAM | {{hold_util_after.bram.used}} | {{hold_util_after.bram.available}} | {{hold_util_after.bram.percent}} |
| DSP | {{hold_util_after.dsp.used}} | {{hold_util_after.dsp.available}} | {{hold_util_after.dsp.percent}} |

::figure architecture/resource-use.svg | v1.1.15 → v2.0.0

# 26　分模式时序审查

下表前三项裕量单位均为 ns，末列为脉宽检查失败的端点数。各行来自独立的 timing_summary.rpt。汇总场景与单模式分析约束上下文不同，不能累加端点或选较小的数字代表全部模式。

1080p60 的建立与保持裕量为正，串行器最小周期仍存在例外。实际显示器成功出图不能消除这一例外。优先采用 720p60。

| Mode | WNS | WHS | WPWS | Fail |
|---|---|---|---|---|
| 480p60 | {{480p60.wns}} | {{480p60.whs}} | {{480p60.wpws}} | {{480p60.fail}} |
| 720p60 | {{720p60.wns}} | {{720p60.whs}} | {{720p60.wpws}} | {{720p60.fail}} |
| 1080p30 | {{1080p30.wns}} | {{1080p30.whs}} | {{1080p30.wpws}} | {{1080p30.fail}} |
| 1080p60 | {{1080p60.wns}} | {{1080p60.whs}} | {{1080p60.wpws}} | {{1080p60.fail}} |
| Combined | {{timing_summary.wns}} | {{timing_summary.whs}} | {{timing_summary.wpws}} | {{timing_summary.fail}} |

Vivado 2025.2.1  ·  Zybo Z7-20  ·  Physopt postRoute

## 两条路径的时序解读

::include zh-CN/manuals/paths.md | 精灵地址计算与串行器周期

# 27　发布验证与限制

**第八篇　/　验证、构建与部署**

::include zh-CN/verification.md | v2.0.0 · Zybo Z7-20

::include zh-CN/v2-preview.md | 2026-12-23 实板记录

# 28　FPGAFlow 与构建复用

::include zh-CN/build-and-test.md | 调试时按影响选测

::include zh-CN/build-and-test.md | Vivado 续跑判定

# 29　从源码到启动镜像

::include zh-CN/getting-started.md | 从源码构建

::include zh-CN/build-and-test.md | FPGAFlow 构建

# 30　调试、部署与恢复

> 高级操作会中断当前程序。先确认板型、目标、匹配的 FSBL 与启动镜像，保存重要数据，并准备可用的 SD 启动卡。写入异常时先断电选择 SD 启动，查明错误后再处理 Flash。

## JTAG

::include zh-CN/getting-started.md | 通过 JTAG 运行

## QSPI

::include zh-CN/build-and-test.md | QSPI

# 31　案例与复核路径

**第九篇　/　典型案例与演进**

## 01　《耀西岛》首段对白

从 FILE A 的 NEW 进入游戏，背景错乱但文本仍能显示。将板内原生帧和参考画面对齐到同一段对白，可绕开 HDMI 缩放及显示器色彩处理。检查提交 05970c1 中 lz77.s 的两个入口，源地址低于 0x02000000 时在解析长度前返回，避免把复位向量误作压缩头后覆盖工作内存。

以下历史记录验证修复后的场景。它不能直接证明全部关卡或其他 BIOS 的行为。若要进一步确认首次错误写入，仍需配对的 SWI 参数和 EWRAM 写轨迹。

::include zh-CN/verification.md | v1.1.9 发布验证

## 02　资源与时序的取舍

从 v1.1.15 到 v2.0.0，LUT 增加 143，寄存器增加 80，BRAM 保持 121.5。该对比涉及整版功能变化，不能单独归因于暂停逻辑。参阅第 25、26 章。分析高分辨率问题时，先区分最小周期检查与数据通路建立时间，再决定应调整时钟结构还是逻辑级数。

## 03　HDMI 热插拔与声音

拔出并接回相同显示器时，模式编号可能不变。若只依据编号跳过恢复，已经停流的路径会继续等待。参阅 f212925 的同模式启动修正，按完整帧边界停流并重绘。LD5 变绿仅证明板端出帧，声音连续性还要单独检查第 13 章的采样参考与接收端。

::include zh-CN/verification.md | v1.1.14 HDMI 回归

## 04　暂停确认与档案保护

PAUSE_REQ、PAUSE_ACK 和 PAUSE_STATUS 的偏移依次是 0x2C4、0x2C8 和 0x2CC。发送请求后检查本次应答。退出状态保存还需等待载荷完整，不能用一次总线活动替代。按第 19 章检查长度、身份和校验值。切换到 P2 时须防止恢复 P1 的快照。

## 05　可追溯的构建复用

以第 27 章的三件产物为索引。先对照 hardware_run 及位流哈希，再查 app_run 的 ELF 和 boot_run 的启动镜像。只修改文档无需重建三件产物。只修改应用时，先核对平台契约及缓存，再决定是否需要重新实现 PL。

# 32　工程演进与复核索引

第 31 章集中讨论五个案例。显示模式演进见第 12 章，采样与音频输出见第 13 至 15 章，ROM 性能见下方历史测量，USB 交接见第 21 章。热插拔与音频时钟需分别复核。

本稿待补实物接线、配套固件双语截图和关键路径详图。最终引用以原始报告、源码提交和可复现实验为准。HDMI 协议相关验证不能视作正式认证。

## ROM 加载的历史基线

::include zh-CN/performance.md | v1.1.12 ROM 加载

[GBA-Zynq7020 v2.0.0](https://github.com/ArthurPan2026/GBA-Zynq7020/tree/v2.0.0) · [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow)

# 附录 A　PS 与 PL 寄存器偏移

偏移以字节为单位，均相对控制块基址。ABI_MAGIC 预期为 0x5A474241，ABI_VERSION 为 0x00030000。先核对 ABI_CAPS 和 ABI_BUILD_ID，再解释各状态字。以下清单按 v2.0.0 的 config/ps-pl-contract.json 排列。

| Offset | Register | Offset | Register |
|---|---|---|---|
| 0x200 | ABI_MAGIC | 0x268 | SNAP_SAVE_STATUS |
| 0x204 | ABI_VERSION | 0x26C | SNAP_SAVE_SRAM_GEN |
| 0x208 | ABI_CAPS | 0x270 | SNAP_SAVE_FLASH_GEN |
| 0x20C | ABI_BUILD_ID | 0x274 | SNAP_SAVE_EEPROM_GEN |
| 0x210 | MEM_CMD | 0x27C | SAVE_ACK_KIND |
| 0x214 | MEM_CMD_SEQ | 0x280 | SAVE_ACK_GEN |
| 0x218 | MEM_CMD_REQ_TOGGLE | 0x284 | SAVE_ACK_SEQ |
| 0x21C | MEM_CMD_ACK_SEQ | 0x288 | SAVE_ACK_REQ_TOGGLE |
| 0x220 | MEM_STATUS | 0x28C | SAVE_ACK_ACK_SEQ |
| 0x224 | MEM_ERROR | 0x290 | SAVE_ACK_ACK_TOGGLE |
| 0x228 | MEM_ERROR_ADDR | 0x294 | PERF_SNAP_REQ_SEQ |
| 0x22C | ROM_EPOCH | 0x298 | PERF_SNAP_REQ_TOGGLE |
| 0x230 | FRAME_SNAP_REQ_SEQ | 0x29C | PERF_SNAP_ACK_SEQ |
| 0x234 | FRAME_SNAP_REQ_TOGGLE | 0x2A0 | PERF_SNAP_ACK_TOGGLE |
| 0x238 | FRAME_SNAP_ACK_SEQ | 0x2A4 | SNAP_PERF_STATUS |
| 0x23C | FRAME_SNAP_ACK_TOGGLE | 0x2A8 | SNAP_PERF_EPOCH |
| 0x240 | SNAP_FRAME_STATUS | 0x2AC | SNAP_PERF_MISSING |
| 0x244 | SNAP_FRAME_SEQ | 0x2B0 | SNAP_PERF_TARGET_CYCLES |
| 0x248 | SNAP_FRAME_BANK0_GEN | 0x2B4 | SNAP_PERF_MAX_MISS_RUN |
| 0x24C | SNAP_FRAME_BANK1_GEN | 0x2B8 | SNAP_PERF_FRAME_SEQ |
| 0x250 | SNAP_FRAME_ROM_EPOCH | 0x2BC | SNAP_PERF_ROM_EPOCH |
| 0x254 | SAVE_SNAP_REQ_SEQ | 0x2C0 | SNAP_PERF_CYCLES_AHEAD |
| 0x258 | SAVE_SNAP_REQ_TOGGLE | 0x2C4 | PAUSE_REQ |
| 0x25C | SAVE_SNAP_ACK_SEQ | 0x2C8 | PAUSE_ACK |
| 0x260 | SAVE_SNAP_ACK_TOGGLE | 0x2CC | PAUSE_STATUS |
| 0x264 | SNAP_SAVE_COUNTERS | — | — |

# 附录 B　状态位与命令

表中数字是位序号。内存命令使用掩码，QUIESCE、FLUSH_ROM、RESUME 和 CLEAR_ERROR 分别为 1、2、4、8。

| Group | Signal | Bit |
|---|---|---|
| capabilities | MEMORY_LIFECYCLE | 0 |
| capabilities | ATOMIC_SNAPSHOT | 1 |
| capabilities | FRAME_BANK_GENERATION | 2 |
| capabilities | SAVE_DIRTY_GENERATION | 3 |
| capabilities | CONTRACT_BUILD_ID | 4 |
| capabilities | PERF_SNAPSHOT | 5 |
| capabilities | SAFE_PAUSE | 6 |
| memory_status_bits | QUIESCED | 0 |
| memory_status_bits | DRAINED | 1 |
| memory_status_bits | FLUSH_BUSY | 2 |
| memory_status_bits | FAULTED | 3 |
| memory_status_bits | FATAL_FAULT | 4 |
| frame_status_bits | VALID | 0 |
| frame_status_bits | BANK0_WRITING | 1 |
| frame_status_bits | BANK1_WRITING | 2 |
| frame_status_bits | PARTIAL | 3 |
| frame_status_bits | ERROR | 4 |
| frame_status_bits | PUBLISHED_BANK1 | 5 |
| save_status_bits | DIRTY_SRAM | 0 |
| save_status_bits | DIRTY_FLASH | 1 |
| save_status_bits | DIRTY_EEPROM | 2 |
| save_status_bits | BUSY_SRAM | 3 |
| save_status_bits | BUSY_FLASH | 4 |
| save_status_bits | BUSY_EEPROM | 5 |
