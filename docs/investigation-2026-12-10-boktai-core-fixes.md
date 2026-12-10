# 《我们的太阳（Boktai）》异常加速/闪烁调查与 GBA 核心系统性修复报告

- **日期**：2026-12-10
- **测试对象**：`boktsolr.gba`（《我们的太阳 / Boktai》，Game Code `U3IJ`，16 MiB）
- **问题范围**：仅《我们的太阳》在硬件上出现**游戏加快**与**画面闪烁**，其余游戏均正常运行；经边界确认，故障位于 GBA 核内部，与视频帧链路及 HDMI 输出后端无关。

---

## 一、故障现象与核心行为解析

对上传的 ROM（`boktsolr.gba`）及核心内嵌 BIOS（`src/rtl/gba-core/rtl/gba_bios.mem`）进行静态反汇编解析后，关键运行机制如下：

1. **ROM 补丁特征**：该 ROM 应用了入口位于 `0x080000D4` 的 Prof.9 日照补丁（支持按 `L/R + Select` 在软件层调节光照强度），但**并未移除原版游戏的硬件定时器、RTC 与显示调度框架**，仍完整启用 `GPIO (0x080000C4..0x080000C8)` 相关逻辑。
2. **多路并发中断调度**：与多数仅在消隐期依赖单一 `VBlank` 中断的游戏不同，《我们的太阳》在正常主循环期间至少并发激活三类硬件中断：
   - **VBlank ISR（`0x081BDB38`）**：每帧 `LY >= 160` 触发，置位 `BIOS_IF (0x03007FF8)` `bit 0`，执行主画面同步与 DMA3/OAM 刷新；
   - **VCount ISR（`0x081BDBCC`，`LYC = 10`）**：每帧活跃显示阶段 `LY = 10` 触发，向 `0x03007FF8` 写入 `4`（用于音频引擎 M4A 混音与分时任务调度）；
   - **Timer 3 高频采样中断（初始化 `0x081C3910`，ISR `0x081C3A14`）**：装载重装值 `-0x3128`（`0xCED8` -> `TM3CNT_L`、`0x00C0` -> `TM3CNT_H`，使能 `REG_IE` `bit 6`），在 16.777216 MHz 下每 12,584 个 GBA 周期触发一次（约 **1.333 kHz**，即每帧约 22.3 次）。
3. **主任务 `Task0`（`0x081BDBEC`）的帧同步与显示开关操作**：
   - `Task0` 通过 `0x081BDBEE` 调用 `SWI #0x05 (VBlankIntrWait)` 等待下一帧 `VBlank`；
   - 返回后立即执行场景状态推进、DMA 传输，并于 `0x081BDC2C..0x081BDC4C` 使用掩码 `0x0000E0FF` 对 `DISPCNT` 执行“关闭 BG0..BG3 与 OBJ 使能位 -> 更新显示对象 -> 重新打开使能位”的原子刷新动作（该操作仅允许在 `VBlank` 消隐期内完成）。

---

## 二、根本原因定位

### 2.1 `gba_memorymux.vhd` 对 `0x03007FF8 (BIOS_IF)` 的错误篡改（唯一主因）

在修复前的 `src/rtl/gba-core/rtl/gba_memorymux.vhd` 中存在两处非标准的自定义黑客逻辑（原注释误称为 *"Custom BIOS mutex fix: force IWRAM[0x1FFE] bit0=1 only when PC in BIOS"*）：

1. **核心清零阶段错误初始化**：在 `VIDEO_MEM_CLEAR` 阶段将 `IWRAM[0x1FFE]`（字节地址 `0x03007FF8`）固定写为 `x"00000001"` 而非全 0；
2. **BIOS 读路径强行篡改 `bit 0`**：在 `READSMALLRAM` 状态中，只要当前访问 `adr_save(14 downto 2) = 16#1FFE#` 且 `PC_in_BIOS = '1'`，就无条件将返回给 CPU 的 `bit 0` 强制拉高为 `'1'`。

经逐字检查全套 16 KiB `gba_bios.mem` 反汇编确认：**BIOS 中根本不存在任何“互斥锁”；唯一读取 `0x03007FF8`（经由镜像地址 `0x03FFFFF8`，见 `0x045C` 与 `0x04A4` 指令 `ldrh r3, [r4, #-7]`）的例程是 `SWI #0x04 (IntrWait)` 与 `SWI #0x05 (VBlankIntrWait)`**。根据 GBA 硬件架构，该半字实为 **`BIOS_IF`（Interrupt Check Flags）**，其 `bit 0` 专指 `VBlank` 中断标志。

### 2.2 故障传播链与“为什么仅《我们的太阳》暴露”

| 对比维度 | 普通 GBA 游戏 | 《我们的太阳（Boktai）》 |
| :--- | :--- | :--- |
| 等待 `VBlankIntrWait` 期间的唤醒中断 | 通常仅开启 `VBlank (bit 0)` | 并发开启 `VCount (LYC=10)` 与约 1.33 kHz `Timer 3` |
| 从 `HALT` 返回 `BIOS (0x04A4)` 时的 `BIOS_IF` | 实际即为 `bit 0 = 1` | 实际仅为 `bit 2 (0x0004)` 或 `bit 6 (0x0040)`，**`bit 0 = 0`** |
| 受 `gba_memorymux` 黑客篡改后的结果 | 行为被恰好掩盖 | `BIOS` 读到的 `BIOS_IF` 被强制变为 `... \| 0x0001`，**首次任意中断唤醒即误判 `VBlank` 已到达而提前返回** |

**直接双重故障表现**：

1. **游戏加快**：原本每 16.74 ms 仅返回一次的 `VBlankIntrWait`，在 `VCount (LY=10)` 与高频 `Timer 3` 触发下，变为每帧多次返回甚至接近 CPU 算力上限持续推进主逻辑，游戏运行速率成倍失控。
2. **画面闪烁**：`VBlankIntrWait` 在 `LY = 10` 等**活跃扫描期间**提前返回后，`Task0` 在扫描线正处于画面输出阶段执行 `DISPCNT &= 0xE0FF` 关屏/重开；不仅直接打断当前行渲染与造成 VRAM/OAM 撕裂，还会命中 `src/rtl/gba-core/rtl/gba_gpu_drawer.vhd` 中的 `on_delay_bg0..3`（每次重新使能图层后需经连续 3 条扫描线才逐级恢复显示），肉眼直接表现为整屏剧烈闪烁。

---

## 三、潜在次级核心隐患深度审计与修复

在全核逐模块审计中，我们一并定位并消除了以下 4 类虽然尚未在旧测试集中报错、但具有明确规范违反或硬件风险的次级隐患：

### 3.1 `gba_cpu.vhd` & `gba_top.vhd`：过期中断锁存残留与 `IME = 0` 下 `HALT` 规范语义缺失

- **隐患 1（虚假 IRQ 风险）**：`gba_cpu.vhd` 中断延迟计数器 `irq_delay` 与锁存标志 `irq_triggerhold` 在 `cpu_IRP = '0'`（例如程序在临界区/中断应答清理 `IF`、禁用 `IE` 或关闭 `IME`）时未撤回；一旦 `settle` 或 `DMA` 退出后 `FETCH_OP` 恢复执行，即使 `cpu_IRP` 已跌回 `'0'` 仍可能触发一次已取消的过期中断。
- **隐患 2（`HALTCNT` 语义违背）**：GBA 架构规范要求写入 `HALTCNT (0x04000301)` 进入 `HALT` 后，只要 **`(IE & IF) /= 0`** 就必须唤醒 CPU（即使 `IME = 0` 或 `CPSR.I = 1` 时仅顺序执行而不跳入 IRQ 向量）；修复前 `gba_cpu.vhd` 仅依赖受 `REG_IME(0)` 门控的 `cpu_IRP` 唤醒，导致任何软件在 `IME = 0` 下调用 `SWI #0x02 (Halt)` 或写 `HALTCNT` 时会永久死锁。
- **隐患 3（`new_cycles_ahead` 溢出截断）**：`gba_top.vhd` 周期调度进程中的局部变量 `new_cycles_ahead` 原定义为 `integer range 0 to 1023`，而所赋值的信号 `cycles_ahead` 范围为 `0 to 131071`，在高预计算或连发突发访问场景下存在 10 位截断风险。
- **修复方案**：
  - 在 `gba_cpu.vhd` 增加 `if (cpu_IRP = '0') then irq_delay <= 0; irq_triggerhold <= '0'; end if;` 并在 `FETCH_OP` 入口显式门控 `cpu_IRP = '1'`；
  - 新增兼容默认输入端口 `halt_wake : in std_logic := '0'`（由 `gba_top.vhd` 中 `(irp_next and REG_IRP_IE) /= x"0000"` 寄存器化输出 `cpu_halt_wake` 驱动）：当 `cpu_IRP = '0' or IRQ_disable = '1'` 时允许 `halt_wake = '1'` 直接清除 `halt`；当 `cpu_IRP = '1' and IRQ_disable = '0'` 时保持 `halt = '1'` 直至上方 `irq_triggerhold` 先行进入 `IRQ`，严格确保不抢先执行 `HALT` 下一条指令；
  - 将 `gba_top.vhd` 中 `new_cycles_ahead` 范围同步拓宽至 `0 to 131071`。

### 3.2 `gba_gpioRTCSolarGyro.vhd`：卡带太阳传感器、RTC（S-3511A）与陀螺仪串扰及残留位泄漏

- **隐患分析**（针对《我们的太阳》专用外设路径）：
  1. **光照输出 `bit 3` 高电平残留**：当 `selected = x"7"` 读取光照输出 `0x080000C4` 时，原代码仅在 `clockslow >= solarsensor` 时赋值 `GPIO_Din(3) <= '1'`；当光照计数未达阈值时未驱动 `'0'`，导致此前由 RTC 阶段写入的 `retval(3)` 直接透传泄露，读出虚假高/低状态；
  2. **Solar 与 RTC 状态机/计数器共址互相踩踏**：《我们的太阳》卡带在方向寄存器 `selected = x"7"` 下同时挂接 RTC 与太阳传感器，区别在于太阳传感器采样时保持 RTC 片选 `CS (GPIO_Dout(2)) = '0'`。原代码既未用 `GPIO_Dout(2) = '0'` 门控 `clockslow`（导致 RTC 时钟脉冲误推进光照计数器），也未在 `CS = '0'` 时按 S-3511A 协议复位 RTC 状态机（导致约 1.33 kHz 的太阳传感器轮询脉冲直接驱动/破坏 RTC 命令解析）；
  3. **陀螺仪模式写越界**：`selected = x"B"` 分支的写操作还会继续流经 RTC 的 `else retval <= GPIO_Dout` 分支并覆盖 `retval`。
- **修复方案**：
  - 读分支 `selected = x"7"` 在 `< solarsensor` 时显式驱动 `GPIO_Din(3) <= '0'`；
  - 写分支采用 `selected = x"7" and GPIO_Dout(2) = '0'` 严格隔离太阳传感器计数器；
  - `selected = x"B"` 与 RTC 分支互斥（`if ... elsif`），并在 RTC 片选拉低（`GPIO_Dout(2) = '0'`）时规范复位 `state <= IDLE`、`bits <= 0`、`saveRTC/saveCTL <= '0'`。

### 3.3 `cache.vhd`：7 系列 Block RAM 同周期读写同址冲突隐患

- **隐患分析**：`i_gamepak_cache` 的两路数据存储体 `iRamMem0`、`iRamMem1` 实例化 `mem.SyncRamDual` 并固定使用 `MEMORY_PRIMITIVE => "block"`（`WRITE_MODE` 默认随 `"block"` 取 `"write_first"`）。在 `READCACHE_SECOND -> IDLE` 完成填充并返回数据时，Port A 连续读出地址同时命中 Port B 写回地址，若综合映射到 Xilinx 7 系列 BRAM（参考 AMD UG473 `WRITE_FIRST` 冲突规范），在同一时钟沿发生 Port-B 写、Port-A 同址读存在不可预测冲突风险。
- **修复方案**：在 `cache.vhd` 为 `iRamMem0` 与 `iRamMem1` 显式配置 `WRITE_MODE => "read_first"`，在硬件与行为仿真中保持完全一致的读优先确定性，且不改变上层缓存命中/缺失的 2 周期访问时序契约。

### 3.4 `gba_gpu_timing.vhd` & `gba_gpu_drawer.vhd`：首帧第 0 行漏画及 Mosaic 子类型边界不一致

- **隐患分析**：
  1. `gba_gpu_timing.vhd` 在核心复位进入 `VISIBLE` 状态时未置位 `drawsoon <= '1'`，导致第 1 帧跳过第 0 行（仅输出 38,160 像素而非完整 38,400 像素），并遗留给第 2 帧 `linesDrawn = 159` 与 `lineUpToDate` 未全清零的错位；
  2. `gba_gpu_drawer.vhd` 中 `linecounter_mosaic_bg` / `linecounter_mosaic_obj` 声明为 `integer range 0 to 239`，而上游赋值为 `0..159` 且下游消费端 `ypos_mosaic` 亦为 `integer range 0 to 159`，在严格 VHDL-2008 边界检查下存在声明冗余不一致。
- **修复方案**：`gba_gpu_timing.vhd` 复位处于 `VISIBLE` 时同步置位 `drawsoon <= '1'`；`gba_gpu_drawer.vhd` 将上述两个信号的范围统一收紧为 `integer range 0 to 159`。

---

## 四、修改文件清单

| 文件路径 | 修改性质 | 核心改动 |
| :--- | :--- | :--- |
| `src/rtl/gba-core/rtl/gba_memorymux.vhd` | 根因修复 | 移除 `VIDEO_MEM_CLEAR` 处对 `0x1FFE` 置 1 与 `READSMALLRAM` 中 `PC_in_BIOS` 强行置 `bit 0 = '1'` 逻辑 |
| `src/rtl/gba-core/rtl/gba_cpu.vhd` | 次级加固 | `cpu_IRP='0'` 清零过期 `irq_delay`/`irq_triggerhold`；新增 `halt_wake` 规范唤醒逻辑 |
| `src/rtl/gba-core/rtl/gba_top.vhd` | 次级加固 | 生成 `(irp_next and REG_IRP_IE) /= 0` 驱动 `halt_wake`；拓宽 `new_cycles_ahead` 范围至 `0..131071` |
| `src/rtl/gba-core/rtl/gba_gpioRTCSolarGyro.vhd` | 次级加固 | 显式清 `GPIO_Din(3)`；按 `CS(GPIO_Dout(2))` 隔离 Solar 计数、S-3511A RTC 与 Gyro 状态机 |
| `src/rtl/gba-core/rtl/cache.vhd` | 次级加固 | 为 `iRamMem0`/`iRamMem1` 显式配置 `WRITE_MODE => "read_first"` |
| `src/rtl/gba-core/rtl/gba_gpu_timing.vhd` | 次级加固 | 复位进入 `VISIBLE` 时初始化 `drawsoon <= '1'` |
| `src/rtl/gba-core/rtl/gba_gpu_drawer.vhd` | 次级加固 | 将 `linecounter_mosaic_bg`/`obj` 子类型范围统一为 `0 to 159` |
| `tests/rtl/tb_gba_core_irq_bios_gpio.vhd` | 新增回归 | 端到端 + 单核 + GPIO 联合定向回归台（无需外部版权 ROM） |
| `fpga-project.toml` & `tests/flow/test_rtl_manifest.py` | 流程注册 | 将 `tb_gba_core_irq_bios_gpio` 纳入 `rtl-cpu` 回归集合 |

---

## 五、验证与回归结果

### 5.1 新增定向回归台 `tb_gba_core_irq_bios_gpio` 实测结果（Vivado 2025.2.1 XSim）

`tests/rtl/tb_gba_core_irq_bios_gpio.vhd` 通过真实 `gba_top` + 内嵌 `gba_bios.mem`、独立 `gba_cpu` 与独立 `gba_gpioRTCSolarGyro` 三个 DUT，对《我们的太阳》根因及全部 4 项次级隐患进行了确定性断言验证，实测日志如下：

```text
Note: PASS_CPU_UNIT: stale_irq_cleared=1 halt_wake_ok=1
Note: PASS_GPIO_UNIT: solar_rtc_isolated=1 solar_bit3_clean=1
Note: PASS_GBA_TOP: bios_if0=00000000 vc_cnt=1 tm3_cnt=17 vb_cnt=1 ret_vcount=170 halt_if=00000040
Note: PASS_GPU_FRAME1: line0_px=240 total_px=38400
Note: TEST_PASS: tb_gba_core_irq_bios_gpio
```

逐项核对含义：
- **`bios_if0=00000000`**：核心清零后 `0x03007FF8 (BIOS_IF)` 保持为全 0，确认已移除 `IWRAM[0x1FFE]` 强制置 1 黑客；
- **`vc_cnt=1, tm3_cnt=17, vb_cnt=1, ret_vcount=170`**：在 `SWI #0x05 (VBlankIntrWait)` 等待期间，先后经历 1 次 `VCount (LYC=10)` 与 17 次高频 `Timer 3` 中断唤醒 `HALT`，`BIOS` 均正确读取真实 `BIOS_IF` 并继续休眠，直至 `VBlank` 触发后才于 `VCOUNT = 170 (>= 160)` 返回；
- **`halt_if=00000040`**：在 `IME = 0`、`IE = 0x0040` 下调用 `SWI #0x02 (Halt)`，由 `halt_wake` 在 `Timer 3` 置位 `IF.bit6` 后正确唤醒；
- **`line0_px=240, total_px=38400`**：复位后首帧完整绘制第 0 行及全部 38,400 像素；
- **`stale_irq_cleared=1`**：`cpu_IRP='0'` 撤回挂起的 `irq_delay`/`irq_triggerhold`，释放 `settle` 后不产生虚假 `0x00000018` 中断跳转；
- **`solar_rtc_isolated=1, solar_bit3_clean=1`**：`selected=7` 光照读数低于阈值时显式输出 `'0'`（不残留 `retval(3)`），且 60 次 `CS=1` RTC 写不污染 `clockslow`、Solar `CS=0` 轮询不误触发 `RTC_inuse`。

### 5.2 全量必要回归套件结果（零重复执行，无回归）

本次仅修改 `src/rtl/gba-core/rtl/` 下 7 个 VHDL 核文件（未改动任何 `.sv`/`.v` 或 EVIP 文件，因此未重复执行无关的 `rtl-smoke` 与 `rtl-formal`），通过 FPGAFlow 串行完成全部 3 组互不替代的 Vivado 2025.2.1 RTL 回归及清单单测：

| 验证套件 / 阶段 | 覆盖用例 | Run ID | 耗时 | 结果 |
| :--- | :--- | :--- | :--- | :--- |
| `unittest tests/flow/test_rtl_manifest.py` | 清单唯一性、源文件完整性、`rtl_formal` 输入同步（3 tests） | — | 0.36 s | **PASS** |
| `rtl_project` | 重建含 7 处修复的独立 Vivado RTL 仿真工程 | `20261210T023329Z-16bba49048` | 149 s（后续套件均命中缓存 0.0 s） | **PASS** |
| `rtl-cpu` | `tb_cpu_anwj_step`、`tb_memorymux_anwj_fetch`、`tb_gba_core_irq_bios_gpio` | `20261210T032655Z-82b009a254` | 397.8 s | **PASS** |
| `rtl-memory` | `tb_cache_dword_timing`、`tb_comprehensive_ddr`、`tb_sync_ram_dual_collision`（验证 `cache.vhd` `WRITE_MODE="read_first"` 与 XPM BRAM 契约） | `20261210T033346Z-8e39fe4000` | 205.3 s | **PASS** |
| `rtl-system` | `tb_gba_top_full`（真实 `ANWJ` ROM 整机启动、DMA3 与中断端到端无回归） | `20261210T033721Z-1e329065ff` | 900.8 s | **PASS** |

---

## 六、后续说明

- 本次所有修复与回归均停留在 RTL 仿真与静态验证层面，尚未执行上板综合（Vivado bitstream 构建）或烧录；如需在 Zybo Z7-20 实机复测《我们的太阳》，重新构建并下载 bitstream 即可生效。
