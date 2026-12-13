# 系统架构

## PS、PL 与存储

![系统总览](architecture/gba-overview.svg)

图 1 Zynq-7000 PS 运行 FreeRTOS 应用，PL 运行 GBA 核心、帧采集、PCM 和显示接口。PS 将 SD ROM 装入 DDR ROM 区，GBA 核心经 SDRAM 通道读取；DDR 还保存 LVGL 菜单画布与 VDMA 帧缓冲。PL Capture BRAM 保存 240×160 RGB565 游戏帧快照。

PS 应用管理 SD ROM、存档、USB 手柄和中文 LVGL 界面；ROM 从 SD 装入 DDR ROM 区，GBA 核心经 SDRAM 读取通道访问。PL 将游戏画面写入 Capture BRAM，PS 通过 AXI 读取完整帧，把 240×160 RGB565 转成 XRGB8888 并提交到安全 VDMA 帧缓冲。LVGL 菜单画布与游戏帧保存在 DDR，VDMA MM2S 将选定帧送入 PL 最近邻画布缩放与模式路由模块（`gba_axis_nn_canvas` / `gba_axis_video_mode_route`），再由 EmbeddedVideoIP 1.1.2 输出 HDMI 视频流。

PL 的 GBA 核心产生游戏像素与 PCM。适配器把每个有符号 16 位声道左对齐到 24 位，低 8 位补零，左声道占 TDATA[23:0]，右声道占 TDATA[47:24]。EmbeddedAudioIP 按 48 kHz 消费样本，经 32 位槽输出 I²S。同时将已消费的原始样本送往 EmbeddedVideoIP。HDMI 端背压只影响监听队列，队列满时记录丢弃。PS 单独控制耳机和 HDMI 静音。

音频 AXI4-Lite 基址为 `0x43020000`。执行 `audio status` 可查看采样率、路由和 PCM 源溢出，以及独立的 `[AUDIO_IP]` 快照。带 `_lo` 后缀的字段显示 64 位累计量的低 32 位。比较相同 epoch 的两次快照时按无符号差值计算。重新配置 Codec 时保持 PCM 发送运行。当前整机仅接受 `audio fmt 48000 16`。

PS/PL 契约由 `config/ps-pl-contract.json` 描述，生成 C 与 RTL 定义。视频模式统一列于 `video_modes.def`，供模式选择和构建配置使用。

## 帧缓冲交接

![菜单到游戏交接](architecture/frame-handoff.svg)

图 2 VDMA 所有权锁串行化菜单与游戏提交。首帧扫描确认按 ROM generation 保存，UI 据此进入 GAME。

菜单从受控入口调用 LVGL 绘制并提交画布。LVGL 刷新定时器保留对象、清除自动回调，使任务调度与手动绘制共用一个提交入口。

ROM 加载成功后，菜单保留最后一张完整加载画面。视频任务把稳定的 240×160 游戏源帧转换并提交到 VDMA 目标帧，持续请求首帧直至 VDMA 当前扫描索引匹配且通道运行。PL 视频路由与 `gba_axis_nn_canvas` 扩展游戏源帧并生成活动窗口外的边框，再送入 EmbeddedVideoIP 输出。确认后记录 generation 并继续游戏换帧，UI 读取确认状态更新模式。

## 模式与恢复

四模式为 480p60、720p60、1080p30 和 1080p60。预览切换保留确认倒计时，失败先恢复上次确认模式，再尝试 480p60。DVI 兼容恢复持续保持，手动选择模式后退出。切换过程按完整恢复组织，显示器可出现短暂黑屏。

EmbeddedVideoIP 使用 MMCM、BUFIO、BUFR 和 OSERDESE2 输出 TMDS。GBA 保留板级 BD、管脚与消费 Tcl，canonical IP 通过 workspace 发布包导入。

## 工程和产物

Vivado 入口为 `vivado/gba-zynq7020.xpr`。FPGAFlow 使用项目清单构建 hardware、platform、app 和 boot，输入未变时按哈希复用。IP 更新使用相邻 canonical 仓库和 `fpga-workspace.toml`。运行档案保存于 `build/fpga-flow/runs/`。

当前 EmbeddedVideoIP 版本为 `1.1.2 / coreRevision 5`（VLNV `panfpga.org:video:embedded_video_ip:2.0`）。内置 Cult-of-GBA Open BIOS，默认关闭 CPU Turbo。核心按目标周期调度，性能测量采用实际目标事件计数。

## 外部工作内存与观测

Zynq 的 EWRAM 写路径在 gba_memorymux 中对齐数据，ddram_mux 将四位字节掩码放到目标 64 位总线的相应半部。直接和排队请求均携带掩码。非原生字节选通实例仍支持读改写。游戏代码、工作内存和存档的访问语义分别处理。

性能快照和视频帧快照各自使用独立邮箱。PS 通过[硬件契约](../config/ps-pl-contract.json)定义的序号与翻转位请求一致数据。参阅[性能测量](performance.md)和[软件架构](software-architecture.md)。
