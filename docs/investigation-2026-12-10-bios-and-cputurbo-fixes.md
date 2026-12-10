# GBA 实机三款游戏异常根因调查、修复与构建部署归档（2026-12-10）

> **归档范围**：记录《电梯大战 - 旧&新》（`ANWJ`）、《塞尔达传说 - 缩小帽》（`BZMJ`）、《黄金太阳 - 失落的时代》（`AGFE`）三款游戏在 Zybo Z7-20 GBA FPGA 上的异常调查日志、离线对照实验数据、根因结论、代码修改、定点仿真与 FPGAFlow 构建/部署证据。
> **前序关联文档**：`docs/investigation-2026-12-10-boktai-core-fixes.md`

---

## 1. 问题现象与涉及 ROM 特征

| 编号 | 游戏 ROM | Game Code | 大小 | 存档签名 | 实机故障现象 |
| --- | --- | --- | --- | --- | --- |
| Bug 1 | `电梯大战 - 旧&新[狂细胞](简)(JP)(64Mb).gba` | `ANWJ` | 8.0 MB (`maxpak=0x00200000`) | `EEPROM_V122` | 修复《我们的太阳》移除 `BIOS_IF` hack 后回归无法进入游戏（黑屏卡死） |
| Bug 2 | `赛尔达传说 - 缩小帽[天使汉化组](简)(JP)(128Mb).gba` | `BZMJ` | 16.0 MB (`maxpak=0x00400000`) | `EEPROM_V124` | 进入“选择文件”界面后，左侧 3 个存档槽胶囊向左偏移约 88 px 被左边缘裁切，且手柄按键无响应 |
| Bug 3 | `黄金太阳 - 失落的时代[Mobile&Elffinal](简)(UE)(128Mb).gba` | `AGFE` | 16.0 MB (`maxpak=0x00400000`) | `FLASH_V123` (64 KB, Panasonic `0x32/0x1B`) | 可进入主标题界面，但选择“开始游戏”正式进入游戏后黑屏，并伴随持续滋滋杂音 |

---

## 2. 关键调查日志与证据链

### 2.1 问题 1：《电梯大战 - 旧&新》（`ANWJ`）—— 旧版 Normmatt BIOS `IntrWait` 破坏 `r12`

1. **ROM 反汇编证据**（`anwj.gba` IRQ 处理器 `0x080000FC`）：
   ```arm
   08000120: e2110001  ands   r0, r1, #1
   08000124: 114c00b8  strhne r0, [ip, #-8]   @ 假定 ip (r12) == 0x04000000 -> 写入 0x03FFFFF8 (BIOS_IF)
   ```
   任天堂官方 GBA BIOS 在 `SWI 0x04/0x05`（`IntrWait`/`VBlankIntrWait`）进入 `HALTCNT` 休眠时固定保持 `r12 (ip) = 0x04000000`。

2. **原内置 BIOS 反汇编证据**（`src/rtl/gba-core/rtl/gba_bios.mem`，旧版 devkitARM 编译的 Normmatt 开源 BIOS，`sha256: 661a9afb93624f2c5e77d07dab137bd8d23cff79e8639c62fe621b49bb064749`）：
   - `IntrWait`（`0x484..0x4D0`）由 GCC 分配寄存器为 `r2 = 0x04000000`、`ip = 0x00000208`（`48c: mov ip, #0x208`）。
   - VBlank 中断触发后，`ANWJ` 执行 `strhne r0, [ip, #-8]` 实际写入只读 BIOS 地址 **`0x00000200`**，`BIOS_IF` 永远为 `0`，CPU 死循环卡死在 `0x000004A8`。

3. **历史回归原因**：
   - 旧提交 `a7412e8` 在 `gba_memorymux.vhd` 中强行把 `IWRAM[0x1FFE]`（`BIOS_IF`）bit0 置 `1`，掩盖了该 BIOS bug，但导致《我们的太阳》在非 VBlank 中断下误唤醒 `VBlankIntrWait` 而加速/闪屏。
   - 移除该 RTL hack 修复《我们的太阳》后，旧 `gba_bios.mem` 的 `r12` 缺陷随之暴露。

4. **实机热加载与 `libmgba` 复现日志**：
   - `libmgba` + 旧 `gba_bios.mem`：`GBA Memory: Bad memory Store16: 0x00000200` 连续刷屏 300 帧，`PC=0x000004A4`，`NZ=0/38400`（全黑卡死）。
   - `libmgba` + `Cult-of-GBA/BIOS`：`PC=0x00000C5C`，`DISPCNT=0x1260`，`NZ=38400/38400`（正常启动）。
   - 开发板 BRAM 热加载 `Cult-of-GBA/BIOS` 实测（`task-2827`）：
     ```text
     [CMD] rom path=0:/games/电梯大战 - 旧&新[狂细胞](简)(JP)(64Mb).gba
     [DIAG] dbg pc=0x00000C60 mix=0x000003C7 irq=0x1C010000 dma=0xAA80F003
     [PIXCAP] summary latest_seq=894 raw_hash=0x9D14BBBD hdmi_hash=0x878A7475
     [PIXCAP] rows w0=0x18471847 wmid=0x31460000 wlast=0x89DA89DA
     ```

---

### 2.2 问题 2：《塞尔达传说 - 缩小帽》（`BZMJ`）—— 旧版 Normmatt BIOS SWI 缺陷

1. **开发板选档界面实时采样**（旧 `gba_bios.mem`）：
   ```text
   [HANG] sample i=0 pc=0x000004A8 region=BIOS hint=BIOS_WAIT_IRQ
   [HANG] sample i=0 irq IF=0x0000 IE=0x2005 IME=1 dispstat=0x2A
   [PIXCAP] row samples y=80: x0=0x2E32 (左侧胶囊右边缘) x60=0x2F33 x120=0x1CB1
   ```
   与用户上传截图完全一致：顶部标题栏、绿色水晶背景、右侧预览框均正常，仅左侧 3 个存档槽胶囊偏移约 88 px 且按键卡死。

2. **离线 `libmgba 0.9.3` 三套 BIOS 对照实验**（700 帧，周期注入 `START`/`A`）：
   ```text
   ROM=/tmp/roms/minish.gba BIOS=/tmp/bios.bin            F=700 PC=0x000004A4 DISPCNT=0x1F40 IE=0x2005 NZ=38400/38400
   ROM=/tmp/roms/minish.gba BIOS=/tmp/cult_bios/bios.bin  F=700 PC=0x00000C5C DISPCNT=0x1F40 IE=0x2005 NZ=38389/38400
   ROM=/tmp/roms/minish.gba BIOS=none (mGBA HLE)          F=700 PC=0x000001F8 DISPCNT=0x1F40 IE=0x2005 NZ=38389/38400
   ```
   - 字节级帧缓冲比对结果：
     - `cmp minish_cult.ppm minish_hle.ppm` -> **完全一致（0 字节差异）**，顺利滑入 3 个存档槽并响应 `A` 键进入“输入名称”界面。
     - `cmp minish_norm.ppm minish_hle.ppm` -> **不一致**，生成的 `minish_norm.png` 逐像素复现了用户截图中的选档界面左移卡死现象。
   - **结论**：100% 为旧版 Normmatt `gba_bios.mem` 缺陷，非 GPU/PPU RTL 问题；升级 `Cult-of-GBA/BIOS` 后彻底消除。

---

### 2.3 问题 3：《黄金太阳 - 失落的时代》（`AGFE`）—— PL 寄存器默认开启 `CPU_TURBO`（`0x1616`）引发 CPU-DMA 竞态

1. **开发板崩溃现场抓取**：
   - **现场 A（旧 Normmatt BIOS，`task-2768`）**：
     ```text
     [DIAG] ctrl=0x00001017 maxpak=0x00400000
     [PCTRACE] 0..63: 0x00000070 / 0x00000084 BIOS r0=0x00000000 r2=0x00003001
     [HANG] sample i=0 pc=0x000003FC (SWI 0x03 Stop) irq IF=0x0001 IE=0x2000 IME=1 dispstat=0x0E
     [FBSCAN] black_lines=16 total=16 anomaly=2 (w0=0x00000000)
     ```
   - **现场 B（热加载 `Cult-of-GBA/BIOS` 后，`task-2822`）**：
     ```text
     [DIAG] ctrl=0x00001017 maxpak=0x00400000
     [DIAG] dbg pc=0x0203FDBA mix=0x000003E0 (SYS+Thumb) irq=0x1C010000 dma=0xEE80F005 mem=0xC0A8000C
     [DIAG] gpu vcount=0 disp_lo=0x0E
     [PIXCAP] rows w0=0x00000000 wmid=0x00000000 wlast=0x00000000 (全黑)
     ```

2. **离线 `libmgba` 三套 BIOS + Flash 初始化对照实验**（2400 帧，进入金星灯塔实机画面）：
   ```text
   ROM=/tmp/roms/gs2.gba BIOS=/tmp/bios.bin            F=2400 PC=0x0801353C DISPCNT=0x1F40 IE=0x3001 NZ=38346/38400
   ROM=/tmp/roms/gs2.gba BIOS=/tmp/cult_bios/bios.bin  F=2400 PC=0x0801353C DISPCNT=0x1F40 IE=0x3001 NZ=38346/38400
   ROM=/tmp/roms/gs2.gba BIOS=none (mGBA HLE)          F=2400 PC=0x0801353C DISPCNT=0x1F40 IE=0x3001 NZ=38346/38400
   [FLASH_0xFF] save_type=2 PC=0x0801353C DISPCNT=0x1F40 IE=0x3001 NZ=38346/38400
   [FLASH_0x00] save_type=2 PC=0x0801353C DISPCNT=0x1F40 IE=0x3001 NZ=38346/38400
   ```
   - 在 mGBA 中无论哪套 BIOS、无论 Flash 初值 `0xFF` 还是 `0x00`，均可正常进入游戏画面（且 `F=1..2400` 期间仅在 `F=470` 调用 `ReadFlashId`，未写 Flash）。
   - 同时确认 `EWRAM[0x0203FD80..0x0203FE00]` 全为 `0x0000`（Thumb NOP 滑梯），说明 FPGA 上 `pc=0x0203FDBA` 是典型的 **PC 跑飞**；而反汇编 `gs2.gba` `0x08000740..0x08000754` 证实其 VBlank IRQ 包装器在调用 C 处理器前会将 `IE` 临时置为 `0x2000`，因此两次崩溃均发生在进入游戏时的 VBlank/DMA 数据搬运临界区。

3. **RTL 根因定位**：
   - 检查 `src/rtl/common/axi_lite_ctrl_regs.sv:472, 491` 发现上电复位默认值为 **`32'h0000_1616`**（`bit 2 = GBA_CTRL_CPU_TURBO = 1`），与 `src/rtl/top/gba_config_mgr.v:142, 189` 的设计默认值 `32'h0000_1612` 不一致。
   - PS 端 `ps_app_runtime_boot.c:595` 启动时回读 `GBA_REG_CTRL`，把 `bit 2 = 1` 永久保留到所有游戏的运行时配置中（实机 `diag` 显示 `ctrl=0x00001017`）。
   - 查 `git log -S 0000_1616` 溯源至历史提交 `b492c53`（为掩盖旧版 Normmatt BIOS `CpuSet` 过慢导致的《白金光》切场景耗时问题而全局打开了 `CPU_TURBO`）。
   - **机理分析**（`gba_top.vhd:1131-1132` 与 `gba_dma_module.vhd:298-315`）：
     - `GBA_cputurbo = '1'` 时，ARM7TDMI CPU 脱离 16.78 MHz 锁步以 100 MHz 自由狂奔，但 `new_cycles_valid` 仍由 16.78 MHz `new_exact_cycle` 驱动（每 6 个 `clk100` 仅 1 拍）。
     - 立即 DMA（`Start_Timing = 0`）的启动延迟 `waitTicks = 3` 被拉长为 **18 个 `clk100` 周期**。在此窗口内，100 MHz CPU 抢跑执行十余条指令，直接在 DMA3 搬运完成前读取未初始化的 EWRAM 指针/代码或覆写连续 DMA3 寄存器，导致 PC 跑飞至全零 EWRAM（`0x0203FDBA`）或触发异常停机，同时 DMA 音频 FIFO 停止刷新产生滋滋杂音。

4. **《精灵宝可梦·白金光》无回归评估**：
   - 反汇编对比 `lightplat.gba`（`0x08056166`）高频调用的 `SWI 0x0B CpuSet`：
     - 旧 Normmatt BIOS（GCC C 编译）：21 条初始化指令 + 每半字 7 条循环指令。
     - 新 `Cult-of-GBA/BIOS`（纯手写 ARM 汇编 `bios_calls/cpu_set.s`）：5 条初始化指令 + 每半字 4 条循环指令，小块 32B 拷贝在周期精确 16.78 MHz 下即可获得数倍提速。

---

## 3. 代码与资产变更清单

| 文件路径 | 变更内容 |
| --- | --- |
| `src/rtl/gba-core/rtl/gba_bios.mem` | 替换为 MIT 协议开源 `Cult-of-GBA/BIOS`（4096 × 32-bit hex words），彻底修复 `IntrWait` `r12` 约定、SWI 精度与 `CpuSet` 性能 |
| `src/rtl/common/axi_lite_ctrl_regs.sv` | 将 `shadow_ctrl` 与 `cfg_ctrl` 复位默认值由 `32'h0000_1616` 恢复为 `32'h0000_1612`（默认 `GBA_CTRL_CPU_TURBO = 0`，周期精确 16.78 MHz，与 `gba_config_mgr.v` 保持一致） |

---

## 4. 离线兼容对照与定点 RTL 仿真结果

### 4.1 离线 `libmgba` 四款游戏回归矩阵（使用新 `Cult-of-GBA/BIOS`）
- **《我们的太阳》（`boktsolr.gba`）**：`BOKTAI CULT == HLE EXACTLY!`（`F=300`, `NZ=38400/38400`，逐像素一致）
- **《电梯大战》（`anwj.gba`）**：`F=300`, `DISPCNT=0x1260`, `NZ=38400/38400`（修复卡死）
- **《缩小帽》（`minish.gba`）**：`MINISH CULT == HLE EXACTLY!`（`F=700`, `NZ=38389/38400`，选档界面与输入名称逐像素一致）
- **《黄金太阳：失落的时代》（`gs2.gba`）**：`F=2400`, `DISPCNT=0x1F40`, `IE=0x3001`, `NZ=38346/38400`（正常进入金星灯塔游戏画面）

### 4.2 FPGAFlow 定点 RTL 仿真（仅跑受影响套件）
| 阶段 | 状态 | Run ID | 说明 |
| --- | --- | --- | --- |
| `rtl_project` | **PASS** | `20261210T114536Z-5ed772a0ee` | 刷新仿真工程（纳入新 `gba_bios.mem` 与 `axi_lite_ctrl_regs.sv`） |
| `rtl_cpu` | **PASS** | `20261210T114802Z-4a02f39cda` | `tb_gba_core_irq_bios_gpio`、`tb_gba_core_thumb_dma_timer_sound`、`tb_gba_core_save_gpu_golden` 全通过 |
| `rtl_top_smoke` | **PASS** | `20261210T115604Z-2795bddd20` | `tb_zynq_gba_top_smoke`（含 `axi_lite_ctrl_regs` `0x1612` 与 `gba_bios.mem`）通过 |

---

## 5. FPGAFlow 构建、时序 QoR 与板级部署记录

| 阶段 | 状态 | Run ID | 关键指标 / 产物 |
| --- | --- | --- | --- |
| `hardware` | **PASS** | `20261210T120554Z-34d7153b95` | Post-route **WNS = `+0.559 ns`**（0 failing）、**WHS = `+0.228 ns`**（0 failing）、**DRC = 0 Errors**，QoR gate 通过，`write_bitstream` 成功 |
| `platform` | **PASS** | `20261210T125015Z-ba83b970e2` | Vitis 平台构建通过 |
| `app` | **PASS** | `20261210T125230Z-4de410d047` | PS 固件编译通过 |
| `boot` | **PASS** | `20261210T125412Z-090127b3e7` | `BOOT.bin` 生成成功 |
| `deploy_jtag` | **PASS** | `20261210T125528Z-fd7a540f75` | JTAG 加载成功 |
| `runtime_health` | **PASS** | `20261210T125611Z-00f239e63f` | 板级运行时健康检查通过 |
| `deploy_qspi_release` | **PASS** | `20261210T125703Z-0e0f8ea446` | QSPI Flash 擦写 + `-blank_check -verify` 校验通过 |
| `deploy_jtag`（恢复运行） | **PASS** | `20261210T130440Z-b66402b0d8` | 串口 `diag` 回读 `[DIAG] ctrl=0x00001612`（`CPU_TURBO = 0`），`hdmi wh=1920x1080`，`vdma err=0x000` |
