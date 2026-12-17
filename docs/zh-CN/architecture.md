# 系统架构

[English](../en/architecture.md) · **简体中文** · [首页](../../README.zh-CN.md)

## SD 存档保护

存储任务在 FAT32 挂载时先只读遍历目录和文件链，再允许事务恢复和写入。共享簇、循环、长度不匹配、无效链接及已访问 FAT 扇区的副本不一致均阻断访问。串口报告 `[FATFS] unsafe FAT32` 时请先停机，在电脑上恢复数据并检查文件系统后再上电。校验适用于 512 字节扇区，最多 8,388,608 个 FAT 表项、4096 个目录。其他文件系统仍使用原有挂载逻辑。

存档路径仍按 ROM 文件名去扩展名后构造，避免不同目录使用相同文件名。FLASH1M 单一签名优先加载 128 KiB 的 `.fla`，文件不存在时可导入等长的 `.sav`。只有确认文件不存在才允许按新游戏处理。EEPROM 从展开 FLASH 窗口内的偏移 0x20000 开始，不能叠加恢复。

首次写回已加载的同一文件前，重读并比对长度与校验值，将原始内容写入 `0:/saves/previous/`。同一次运行后续写入保留这份副本。写入或保护失败时保留脏标志。FAT32 事务仍受断电和介质损坏影响，重要进度请另行离线备份。

## 内置 BIOS 与游戏复位

PL 从 [gba_bios.mem](../../src/rtl/gba-core/rtl/gba_bios.mem) 初始化 BIOS 存储器。[重建方法](build-and-test.md#重建内置-bios)和[离线验证](verification.md)可独立于整个 Vivado 工程执行。

`RegisterRamReset`（SWI 01h）在可选的 LCD 寄存器清零后写入 `DISPCNT=0x0080`，包括参数为零的调用。这样在清理图形存储区时保持强制空白，游戏完成初始化后再自行开启显示。原循环先右移再判断结果是否为零，导致最高选中位对应的内存区未清理。修订后先判空，再按移出的进位处理当前区。参数 `0xFE` 和 `0xFF` 均清除 OAM，IWRAM 最后 512 字节保留。

## PS、PL 与存储

![系统总览](../architecture/gba-overview.zh-CN.svg)

[图源](../architecture/gba-overview.zh-CN.drawio)

图 1　箭头仅表示数据流向。Zynq-7000 PS 运行 FreeRTOS 应用，PL 运行 GBA 核心、帧采集、PCM 和显示接口。PS 将 SD ROM 装入 DDR ROM 区，GBA 核心经 SDRAM 通道读取；DDR 还保存 LVGL 菜单画布与 VDMA 帧缓冲。PL Capture BRAM 保存 240×160 RGB565 游戏帧快照。

PS 应用管理 SD ROM、存档、USB 手柄和中英文 LVGL 界面；ROM 从 SD 装入 DDR ROM 区，GBA 核心经 SDRAM 读取通道访问。PL 将游戏画面写入 Capture BRAM，PS 通过 AXI 读取完整帧，把 240×160 RGB565 转成 XRGB8888 并提交到安全 VDMA 帧缓冲。LVGL 菜单画布与游戏帧保存在 DDR，VDMA MM2S 将选定帧送入 PL 最近邻画布缩放与模式路由模块（`gba_axis_nn_canvas` / `gba_axis_video_mode_route`），再由 EmbeddedVideoIP 2.1.0 输出 HDMI 视频流。

## 音频路径

PL 的 GBA 核心产生游戏像素与 PCM。适配器将左右两个 16 位保持型信号按时间积分到 192 kHz，通过 191 抽头 FIR 降采样到 48 kHz，去除直流后饱和到 24 位，左声道占 TDATA[23:0]，右声道占 TDATA[47:24]。EmbeddedAudioIP 按 48 kHz 消费样本，经 32 位槽输出 I²S。同时将已消费的原始样本送往 EmbeddedVideoIP。HDMI 端背压只影响监听队列，队列满时记录丢弃。PS 单独控制耳机和 HDMI 静音。

音频 AXI4-Lite 基址为 `0x43020000`。执行 `audio status` 可查看采样率、路由和 PCM 源溢出，以及独立的 `[AUDIO_IP]` 快照。带 `_lo` 后缀的字段显示 64 位累计量的低 32 位。比较相同 epoch 的两次快照时按无符号差值计算。重新配置 Codec 时保持 PCM 发送运行。当前整机仅接受 `audio fmt 48000 24`，请使用配套的 bitstream 和 ELF。

`gba_pcm_audio_axis.CLEAN=1` 启用 EmbeddedAudioIP 的 `ea_held_pcm`。预留约 2.35 dB 峰值余量，启用 128 帧起音缓冲，静音后不足 100 个有效采样的孤立短音可能被抑制。改为 0 并重新综合即可对照原先的左对齐直通路径。24 位承载滤波小数精度，原始游戏音源的有效位数仍由游戏和核心决定。

J5 静音及恢复使用 512 帧的增益渐变。执行 `audio swap on` 交换 SSM2603 DAC 左右数据，`audio swap off` 复原，重新初始化 Codec 也会复原。该诊断不更改 HDMI。若异常跟随交换移动，优先检查源数据和 I²S 数字链路。若仍固定在同一实体耳机单元，换耳机检查 J5、模拟通道和负载。HDMI 采集无法验证耳机输出失真。

PS/PL 契约由 `config/ps-pl-contract.json` 描述，生成 C 与 RTL 定义。视频模式统一列于 `video_modes.def`，供模式选择和构建配置使用。

## 帧缓冲交接

![菜单到游戏交接](../architecture/frame-handoff.zh-CN.svg)

[图源](../architecture/frame-handoff.zh-CN.drawio)

图 2　VDMA 所有权锁串行化菜单与游戏提交。首帧扫描确认按 ROM generation 保存，UI 据此进入 GAME。

菜单从受控入口调用 LVGL 绘制并提交画布。LVGL 刷新定时器保留对象、清除自动回调，使任务调度与手动绘制共用一个提交入口。

ROM 加载成功后，菜单保留最后一张完整加载画面。视频任务把稳定的 240×160 游戏源帧转换并提交到 VDMA 目标帧，持续请求首帧直至 VDMA 当前扫描索引匹配且通道运行。PL 视频路由与 `gba_axis_nn_canvas` 扩展游戏源帧并生成活动窗口外的边框，再送入 EmbeddedVideoIP 输出。确认后记录 generation 并继续游戏换帧，UI 读取确认状态更新模式。

## 模式与恢复

四模式为 480p60、720p60、1080p30 和 1080p60。预览切换保留确认倒计时，失败先恢复上次确认模式，再尝试 480p60。DVI 兼容恢复持续保持，手动选择模式后退出。切换过程按完整恢复组织，显示器可出现短暂黑屏。

EmbeddedVideoIP 使用 MMCM、BUFIO、BUFR 和 OSERDESE2 输出 TMDS。GBA 保留板级 BD、管脚与消费 Tcl，canonical IP 通过 workspace 发布包导入。

## 工程和产物

Vivado 入口为 `vivado/gba-zynq7020.xpr`。FPGAFlow 使用项目清单构建 hardware、platform、app 和 boot，输入未变时按哈希复用。IP 更新使用相邻 canonical 仓库和 `fpga-workspace.toml`。运行档案保存于 `build/fpga-flow/runs/`。

当前 EmbeddedVideoIP 版本为 `2.1.0 / coreRevision 6`（VLNV `ArthurPanFPGA:video:embedded_video_ip:2.1`）。内置 Cult-of-GBA Open BIOS，默认关闭 CPU Turbo。核心按目标周期调度，性能测量采用实际目标事件计数。

## 外部工作内存与观测

Zynq 的 EWRAM 写路径在 gba_memorymux 中对齐数据，ddram_mux 将四位字节掩码放到目标 64 位总线的相应半部。直接和排队请求均携带掩码。非原生字节选通实例仍支持读改写。游戏代码、工作内存和存档的访问语义分别处理。

性能快照和视频帧快照各自使用独立邮箱。PS 通过[硬件契约](../../config/ps-pl-contract.json)定义的序号与翻转位请求一致数据。参阅[性能测量](performance.md)和[软件架构](software-architecture.md)。

## LedController 1.0.0

LED 控制器的 AXI4-Lite 基地址为 `0x43030000`，使用 100 MHz FCLK1 与该域的同步复位。音频旁路在 PCM 握手时取样，每 20 ms 发布峰值，通过现有请求与应答邮箱送入 PS 调试快照的高 16 位。PS 统一生成十通道亮度字。PS–PL ABI 为 `0x00020002`。
