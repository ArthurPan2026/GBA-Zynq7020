# 2026-12-03 GBA dev28 构建与板级验收

## Canonical EmbeddedVideoIP 包

GBA 导入的唯一硬件 IP 来源为 EmbeddedVideoIP canonical 仓库。

| 项目 | 值 |
|---|---|
| IP 版本 / coreRevision | `0.3.0-dev.28 / 29` |
| VLNV | `panfpga.org:video:embedded_video_ip:1.0` |
| canonical source commit | `12a3e9f257a09e27dff2ede387f886e49d6e69ff` |
| canonical RTL/XDC SHA-256 | `4ebc08c85499e7cb7eb98e143c8d292324a8fca016b09b202f28dc267f674bef` |
| IP ZIP SHA-256 | `d3e49493e4077fc40964fc344856b451b0ec034bfcfa2ccce11bdb5ac18188cf` |
| PS ZIP SHA-256 | `23edf9e93923364624c89be88fa9a92ba9142004041867cb6125669ad5ca185e` |
| `SHA256SUMS` SHA-256 | `14094217a039c1fa8aed3f3b7c6239e3d76d908e84d9ed0f0ce611785a22c519` |

FPGAFlow workspace `20261203T054812Z-d9261a1be3` 通过 `release --stage release` 刷新发布 ZIP，并成功导入 GBA。canonical release stage run 为 `20261203T054813Z-90f184f54b`。该阶段复用了已验证的 XSim run `20261203T012032Z-85d9dcb166` 与 IP package/catalog run `20261203T012035Z-f0314a1023`；30 个 RTL bench 的结果由有效产物哈希确认，package/catalog 产物也通过依赖指纹与哈希校验。

导入后 GBA `ip-repo/embedded-video-ip` 目录树 SHA-256 为 `5feeac43659853f254950a31413d6c2df2d8398cb2198c2ebcacd25b770ee11d`，PS 库树 SHA-256 为 `21bfde9676a7eabf59eee284128511a135a16c676ba6832269756d98318b144d`。依赖锁记录相同 canonical source commit、coreRevision 与 ZIP 哈希。

## route 复用与实现签核

原 post-route hardware run `20261203T001936Z-88a9b44c05` 的硬件验收与 IP 导入记录分属不同 workspace。硬件复用器现按该 hardware run 输入中的 `RELEASE-METADATA.json` 哈希，跨 workspace 定位实际导入包，再比较 canonical 源码 SHA、版本、coreRevision、工具版本与包文件身份。

GBA Flow 集成测试 14 项通过。FPGAFlow hardware stage run `20261203T060205Z-57e01f4a2a` 在 2.33 秒内复用了原 route，backend 记录 `artifact_reused_from_run_id=20261203T001936Z-88a9b44c05`；`build_status=SUCCESS`，当前 QoR 与 XSA 内 bitstream 重新校验通过，没有启动新的 Vivado 综合或实现。

| 指标 | post-route 结果 |
|---|---:|
| 全局 setup WNS | +0.530 ns |
| 全局 hold WHS | +0.213 ns |
| TNS / THS | 0 / 0 ns |
| 实际 DRC Error | 0 |
| bus-skew / CDC gate | 通过 / 通过 |
| LUT | 35,423 / 53,200（66.58%） |
| FF | 34,329 / 106,400（32.26%） |
| BRAM Tile | 131 / 140（93.57%） |
| DSP | 14 / 220（6.36%） |

1080p60 的 8 个 OSERDESE2 `CLK` pulse-width 端点为 `−0.320 ns`，单列于本次 QoR 记录。setup/hold 裕量为正，TNS/THS 为 0，bus-skew 与 CDC gate 通过，实际 DRC Error 为 0。

Bitstream SHA-256 为 `35fa46bcbcc2961fdbffc74eb0f767f752bddb07411b158db7eb91a73dbb4cc1`，XSA SHA-256 为 `7a78db4d892cd8b036d0288a0ab834e19e4554402cfad7449012ed9a27711ba7`。

## 四种模式的板端数据

每个 mode suite 后执行 10 秒 MechPlatoon 动态场景测量。板端数据来自 GBA 捕获序列、PS VDMA 提交、PL scaler 完成计数和完整源帧内容哈希。

| 模式 | mode suite run | 10 秒测量 run | 捕获序列 | PS 提交 | scaler 输出 | 源帧内容变化 |
|---|---|---|---:|---:|---:|---:|
| 480p60 | `20261203T015112Z-79070d5874` | `20261203T015233Z-aa238a9004` | 59.30 fps | 59.20 fps | 59.90 fps | 97 次 / 9.70 Hz |
| 720p60 | `20261203T015432Z-554aebd5c6` | `20261203T015554Z-10262fd689` | 59.30 fps | 59.30 fps | 60.00 fps | 98 次 / 9.80 Hz |
| 1080p30 | `20261203T015756Z-a3454ff0e4` | `20261203T015918Z-c8e4aa3c28` | 59.30 fps | 59.30 fps | 30.00 fps | 98 次 / 9.80 Hz |
| 1080p60 | `20261203T014036Z-34c39d5f5d` | `20261203T014845Z-3e6929e7c9` | 59.30 fps | 59.20 fps | 60.00 fps | 97 次 / 9.70 Hz |

四模式运行均有 `cycles_missing=0`、HDMI errors `0`、`pixel_reset_released=1`、`serial_seen=1`、`vsync_seen=1`、`mmcm_locked=1`。音频状态为 `audio_ctrl=1`、`audio_status=1`，HPD/EDID 有效，sink 为 HDMI。

## C1-1 采集卡记录

采集设备为 Windows DirectShow `C1-1 USB3 Video`，FFmpeg 读取 AVI 并生成逐帧 MD5。表中帧数与时长来自 AVI 的 `framemd5` 时间戳，像素 MD5 数表示逐帧字节完全一致的帧内容数量。

| 模式 | AVI 图像尺寸 | 采集帧 / 时长（约） | 不同像素 MD5 数 |
|---|---|---:|---:|
| 480p60 | 640×480 | 600 / 10.002 s（59.99 样本帧/s） | 312 |
| 720p60 | 1280×720 | 601 / 10.013 s（60.02 样本帧/s） | 308 |
| 1080p30 | 1920×1080 | 601 / 10.017 s（60.00 样本帧/s） | 217 |
| 1080p60 | 1920×1080 | 601 / 10.017 s（60.00 样本帧/s） | 148 |

AVI 时间基为 `1/60 s`。1080p30 板端 scaler 计数为 30.00 fps，C1-1 DirectShow AVI 记录约 60.00 个样本帧/s；板端输出扫描与采集卡样本节奏分别列出。游戏内容变化率以板端完整 RGB565 源帧哈希计数为准。

采集 AVI 保存在 `E:\\Ubuntu-FPGA\\build\\dev28-board-acceptance\\`：

| 文件 | 字节数 | SHA-256 |
|---|---:|---|
| `dev28-480p60.avi` | 39,464,782 | `6740248ee07b6579dfde5416d669d33cabe25ef4d7e05bc2b230459d994e62f4` |
| `dev28-720p60.avi` | 91,379,078 | `07619c41c5f6732a959cdec26bfbc0c0585827ed02a852d8fcad3f1a2357bea4` |
| `dev28-1080p30.avi` | 168,992,898 | `0eed7197bfb2abae4b18772f45157425d7f20d15d25a2c7a4e4d265c07408bc7` |
| `dev28-1080p60.avi` | 135,414,728 | `0c9a39cbb8558d73f1234a1a7fdfbac2edf02a93fdc901a31a3eb6948d09221b` |

## QSPI 与默认菜单

`BOOT.BIN` build run `20261203T012450Z-f72b90c89a` 生成的文件为 9,452,216 字节，SHA-256 为 `0392cc6b69408aaa53f021e7355c791366b6f6e8ac88442506e0331e2a9e464a`。该镜像内 bitstream 与复用 route 的 bitstream SHA-256 相同；本次 canonical package 更新后的源码树 SHA 和 RTL 文件哈希保持一致，更新项是 release source commit 与 ZIP 来源记录。

QSPI run `20261203T020755Z-efd69ed1ff` 将此文件写入 `w25q128jv-qspi-x4-single`，offset `0`，blank-check 开启、Verify 关闭；Vitis 报告 `Program Operation successful` 与 `Flash Operation Successful`。其后 JTAG run `20261203T021809Z-7baf24e57f` 成功，菜单健康检查 `20261203T022154Z-09c3e29c8e` 通过，显示器活动尺寸为 1920×1080，菜单包含 14 个游戏，HDMI errors 为 0，scaler 为 60 fps。默认输出模式为 1080p60。

用户于 2026-11-24 目视确认菜单残影、首帧等待、游戏列表滚动和游戏路径滚动四项修复。2026-12-02 的游戏态与菜单态 framebuffer 快照诊断分别见 `20261202T050507Z-a86bc3ae5c` 与 `20261202T050547Z-4cee7b56fd`。

## 架构图校对

GBA 总览图与菜单到游戏交接图均维护 `.drawio` 源码和白底 SVG；ROM/DDR 读取、Capture BRAM 快照、RGB565 转换、VDMA 缓冲所有权与首帧扫描确认均按当前 RTL/PS 实现核对。
