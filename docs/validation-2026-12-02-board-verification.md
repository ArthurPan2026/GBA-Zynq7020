# 2026-12-02 板上功能与 Flash 验证

## 构建和实现

FPGAFlow workspace run `20261202T031126Z-0b0a2c4a5d` 完成 canonical IP 发布与导入、硬件产物接入、platform、app 和 `BOOT.BIN` 构建。GBA host 与 RTL 节点按 optional 配置跳过。canonical RTL 阶段命中历史指纹缓存，30 个 bench 没有重跑；package 阶段重新生成并验证了稳定元数据。

EmbeddedVideoIP 为 `0.3.0-dev.18`、core revision `19`。IP ZIP SHA-256 为 `d475999f81665e3438df5466827b83b36ea801a4572980c2cfe1261ef95b263f`，PS ZIP SHA-256 为 `3e3af22cacff910cd5f8f69871c8ec6e9cd51dcc5fd95000623d811b11078d9d`。

GBA hardware run `20261202T031229Z-b74c8b4045` 复用了 route run `20261201T225426Z-93e1bab55e` 的已签核产物。适配器比较了 canonical IP 文件和设计输入，并按当前 QoR 策略重新核验 post-route 报告与 XSA 内 bitstream。

| 项目 | 结果 |
|---|---:|
| Setup WNS | +0.518 ns |
| Hold WHS | +0.213 ns |
| TNS / THS | 0 / 0 ns |
| 实际 DRC Error | 0 |
| LUT | 35,190 / 53,200（66.15%） |
| 寄存器 | 34,013 / 106,400（31.97%） |
| BRAM Tile | 131 / 140（93.57%） |
| DSP | 14 / 220（6.36%） |

1080p60 的 8 个 OSERDESE2 Min Period 报告为 `-0.320 ns`，作为已接受的超频项记录。全局 setup/hold 门禁、bus-skew、CDC、DRC 和四模式静态时序均通过。

硬件产物 SHA-256：

- bitstream：`0a7dbe80e1436f99023c8a12b94bfc9100ffb05973b712f7f1b7f02032bcc883`
- XSA：`30b78098d9956d55b26c4ca36976bffc1e535738ccbc969eff22b4146a28f2d5`

Vitis platform run `20261202T031244Z-7556f02aef`、app run `20261202T031511Z-a7d1714469` 和 boot run `20261202T031700Z-20584a9c14` 均成功。`BOOT.BIN` 为 9,435,000 字节，SHA-256 为 `ae12e5188337e67fecca70ab1174f331a3bf816b2b9c5366b7ffe54a6ccb8357`，已复制到 Windows 桌面。

## 板端模式和采集卡

JTAG run `20261202T033246Z-fee954a837` 和烧写后 JTAG run `20261202T041739Z-7dadb1bbec` 均成功。board-smoke run `20261202T033832Z-5d3ca67f3f` 与烧写后的 `20261202T041918Z-e5cccd3271` 通过。四个模式套件均从串口确认切换成功、活动尺寸正确，`HDMI errors=0`，音频路由为 HDMI，PCM overflow 为 0。

每种模式的游戏帧提交数据来自 10 s UART 测量；采集卡通过 Windows DirectShow 设备 `C1-1 USB3 Video` 采集 2 s。`unique_frames` 是 FFmpeg 解码后不同帧图像的数量。

| 模式 | UART 活动尺寸 | capture seq | PS 提交 | scaler 完成 | FFmpeg 视频尺寸/帧率 | 帧数 / 不同帧 |
|---|---|---:|---:|---:|---|---:|
| 480p60 | 640×480 | 59.3 fps | 59.3 fps | 59.9 fps | 640×480，60 fps | 120 / 20 |
| 720p60 | 1280×720 | 59.4 fps | 59.3 fps | 60.0 fps | 1280×720，60 fps | 121 / 14 |
| 1080p30 | 1920×1080 | 59.4 fps | 59.2 fps | 30.0 fps | 1920×1080，30 fps | 60 / 21 |
| 1080p60 | 1920×1080 | 59.4 fps | 59.2 fps | 60.0 fps | 1920×1080，60 fps | 121 / 21 |

四种模式的 UART 均报告 `cycles_missing=0->0`。1080p30 时，PS 每秒提交约 59.2 帧，scaler 每秒完成 30 帧，采集卡收到 30 fps HDMI 输出。


菜单通过串口返回到 `mode=0`、`games=14`、`rom=0`。1080p60 菜单和游戏返回后的菜单采集均为 1920×1080、60 fps；两段各有 120 和 121 帧，不同帧数分别为 114 和 111。BMP、视频及 `capture-summary.json` 保存在 `build/fpga-flow/captures/20261202/`。

FPGAFlow UART run `20261202T042258Z-24f2275f75` 记录了本次 1080p60 游戏音视频采集，时长 4.052 s。音频格式为 48 kHz、双声道 PCM，`mean_volume=-25.6 dB`，`max_volume=-19.2 dB`。FFprobe 记录音频首包时刻为 0 s、视频首包为 0.036 s。采集文件 SHA-256 为 `d0881267a526f8cdf038bb0eb20c9bd4ba8b89343ab4b232576974c460250dcf`。

## QSPI

QSPI run `20261202T041056Z-6e68130948` 成功写入 `w25q128jv-qspi-x4-single`，offset 为 0。目标识别为 `jsn-Zybo Z7-210351BFB011A-4ba00477-0`。写入输入 `BOOT.BIN` 的 SHA-256 与构建产物一致。此次设置为 `blank_check=true`、`verify=false`，Vitis 输出 `Program Operation successful` 与 `Flash Operation Successful`。

烧写后，JTAG 重新部署和 board-smoke 均通过。随后 `gameplay_return_to_menu` run `20261202T042530Z-3bb79b9474` 返回 LVGL 菜单，`runtime_health` run `20261202T042601Z-c7442a9fc2` 再次通过。

## 关键修复

- FPGAFlow 空 `mutable_inputs` 不进入指纹；历史成功记录按输入指纹和产物 SHA-256 复用。
- Vivado run-local Tcl hook 不再作为硬件设计输入。
- EmbeddedVideoIP 包固定 metadata root 和 core creation time，重复打包结果稳定。
- GBA 硬件适配器复核 IP 包、硬件输入、XSA bitstream 和当前 QoR 策略，再复用历史 route artifact。
- `CDC-12` 期望计数设为 0，与组合 CDC 报告一致。
- UART 文本解析移除启动回显中的 NUL 字节，并接受命令回显前的空格。board-smoke 和四模式测试通过。

## 自动检查

FPGAFlow 引擎 29 项、配置 24 项（1 项跳过）、workspace DAG 11 项、项目解析器 12 项、AMD provider 5 项、UART provider 11 项通过。EmbeddedVideoIP 包元数据 3 项、稳定性 1 项、release 1 项通过。GBA QoR 门禁 17 项通过。

## VDMA framebuffer 快照修复

### 根因

修复前，`video ui` 在游戏态和菜单态都返回 `VDMA diagnostic failed=31`。`PsAppVideo_ReadVdmaDiagnostics` 等待 VDMA owner lock，等待上限为 1000 ms。LVGL 渲染任务、视频呈现任务和控制台任务优先级相同。渲染与呈现任务按帧持续使用并重新取得同一把锁，控制台诊断因此无法在等待窗口内取得锁。

诊断函数在返回前释放 owner lock，像素采样随后才开始。原锁没有覆盖像素采样过程。

### 修改

`PsAppVideo_ReadVdmaDiagnostics` 现在直接读取只读 MMIO 寄存器，不申请 owner lock，也不等待 1000 ms。原有的上下文、VDMA ready 和输出指针检查仍保留。接口在头文件中标为非阻塞的实时诊断快照。

### 构建与板端复验

FPGAFlow build run `20261202T044916Z-6622ba2864` 和 platform run `20261202T044921Z-deaea03a63` 命中硬件及 platform 缓存；app run `20261202T044926Z-4d70b91d95`、boot run `20261202T044952Z-6f572185cb` 成功。该修改没有重新运行 Vivado 综合或布线。

新 `BOOT.BIN` 为 9,435,000 字节，SHA-256 为 `3ac18bd61177f768b436ed86cf704ed44920494251f2c63c744413b18b14ad4e`。JTAG run `20261202T045121Z-73487bd67d` 成功。

QSPI 首次尝试 run `20261202T045455Z-94d46fb0ed` 因 `hw_server` 未运行而停止。FPGAFlow doctor run `20261202T045722Z-7ba0360708` 识别到目标后，QSPI run `20261202T045748Z-fc7e10580f` 写入成功，设置为 `blank_check=true`、`verify=false`。随后 JTAG run `20261202T050330Z-5a6005a7da` 成功。

写入后的游戏态复验 run `20261202T050507Z-a86bc3ae5c` 中，`video ui` 返回 `mode=2`、`rom=1`，并输出 `[UI-FB] ... err=0x000 rgb_peak=255 bright=27/150`。菜单态复验 run `20261202T050547Z-4cee7b56fd` 返回 `mode=0`、`games=14`、`rom=0`，并输出 `[UI-FB] ... err=0x000 rgb_peak=247 bright=5096/8160`。两次日志都没有 `VDMA diagnostic failed=31`。

runtime-health run `20261202T050618Z-28fd5c2a37` 通过：HDMI errors 为 0，`miss=0`、`vdma_err=0`、`dma_err=0`，音频路由为 HDMI，PCM overflow 为 0。未执行断电冷启动。

## 最新 BOOT.BIN 与同步游戏内容测量

FPGAFlow boot run `20261202T062400Z-8b5d0948a0` 生成最新 BOOT.BIN，SHA-256 为 `c6fd1855c9f782b1296433ac6a45473cf63fd181344f367c2d3f43907a7fba91`。QSPI run `20261202T070440Z-daf51537f6` 将该镜像写入 `w25q128jv-qspi-x4-single`，offset 为 0，`blank_check=true`、`verify=false`，Vitis 报告编程成功。源帧统计与四模式验证顺序对应 GBA 提交 `a4bd25cca764a57f635fbf2f672c6c3a7ed46f71`。

应用现在在现有帧拷贝循环内对完整 240×160 RGB565 源帧计算 FNV-1a。此前的 64 点采样步长为 600，宽度为 240，600 % 240 = 0，因此样本重复落在同一列；指标 `source_frame_content_changes` 覆盖整帧内容。

10 秒 UART 运行 `20261202T064208Z-a3f59b6f25` 与 FFmpeg 采集同步进行：

| 指标 | 结果 |
|---|---:|
| GBA 捕获序列 | 59.30 fps |
| PS VDMA 帧提交 | 59.20 fps |
| PL scaler 完成 | 60.00 fps |
| 完整源帧内容变化 | 99 次 / 10 s，9.90 Hz |
| HDMI 采集 | 1920×1080，60 fps，601 帧 / 10.017 s |
| 采集图像内容变化 | 107 次 / 10.017 s，10.68 Hz |
| `cycles_missing` | 0 |

板端提交速率表示源帧写入频率；完整帧哈希变化率表示游戏图像内容变化频率；scaler 和 FFmpeg 帧率表示输出扫描频率。本次同步采集窗口内，游戏画面内容变化约为 10 Hz，HDMI 按 60 Hz 输出。板端与采集卡内容变化计数接近（99 与 107）。

采集文件 `build/fpga-flow/captures/20261202/1080p60-game-recheck-sync.mkv` 大小为 112,467,376 字节，SHA-256 为 `8cdf9f62594d2e75238816a2e5d702eee4ca6b51e7bab16648dc559f300bc11f`。完整数据保存在同目录的 `capture-summary.json`。

## Git 提交与源码身份

EmbeddedVideoIP dev.18 的 canonical 源码 SHA-256 为 `5e3e4478468bd08d10808939965d2da4dbc91e31a314e126433fc307ae8b9232`，对应源码与 package 快照提交 `436334067304ca5ea85f68406ff5d6678821a171`。`RELEASE-METADATA.json` 中的 `source_commit=bd3477b2894094f9e86a8acca9761fcb6d11a000` 记录打包时仓库 HEAD。

EmbeddedVideoIP canonical `ip_repo` 快照树哈希为 `c296bbfa5a4b22e9d3ca2da42ba21d80c860dc3ce832ea7fdef7135e7a16a6fe`。GBA 依赖锁记录的 EmbeddedVideoIP 导入树哈希为 `badd9e7f77a76efa61eb667f20718399589b0d9d017179f78b26e2e9a0a02d8c`，PS 库树哈希为 `21bfde9676a7eabf59eee284128511a135a16c676ba6832269756d98318b144d`。硬件流程与 QoR 改动提交为 `ed0eab00ede5090937b21e8c153c67adcf2a44f4`，VDMA 诊断读取修复提交为 `7a45b4b84b876b86659f05bf12926dda9e542297`。FPGAFlow 0.3.0 本轮代码提交为 `5533da8bc5ed74f5d6d7b4736c05783603c620a7`。GBA CI run `46819857658` 的 3 项测试因 `ModuleNotFoundError: fpga_flow` 失败。缓存复用器加入 API 缺失回退后，提交 `79cfb081304d42793d52e11c2126b68539c310bc` 的 GitHub portable regression run `46820658037` 通过，61 项测试全绿。
