# 开始使用

[English](../en/getting-started.md) · **简体中文** · [首页](../../README.zh-CN.md)

## 从旧版升级

先在旧版游戏内保存，正常退出并等待写入完成。关机后将整张卡复制到电脑，保留旧镜像和全部存档。建议用另一张卡试用新版。

新版不会自动迁移旧存档。要继续旧进度，可用原版镜像和备份卡。请勿直接改名套用旧即时存档。新版默认开启自动续玩，详见[启动选项](input.md)。

[下载 v2.0.0](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v2.0.0) 中的 `BOOT.BIN` 即可从 SD 启动。可在下载目录核对启动镜像，下列命令只读取本地文件。

```sh
echo '7e393d869c733a258df286153929b3a4a5fa173920853fe55d0cae87bb29cb94  BOOT.BIN' | sha256sum -c -
```

如果板卡从 QSPI 启动，仅替换 SD 根目录的镜像不会更新板载程序。请先确认板卡启动选择，再参阅[烧录步骤](build-and-test.md)。遇到黑屏时先记录版本、卡带文件 SHA-256、存档类型和最后一个能响应的画面。反馈问题时无需附带游戏文件。

**升级前请完整备份 SD 卡。** v2.0.0 更改了硬件接口、存档格式和目录结构。请使用整套新版镜像。固件不会自动导入 v1.x 存档、即时存档或设置。

**从 SD 启动**　将 [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v2.0.0/BOOT.BIN) 放在第一个 FAT32 分区的根目录，将自行合法取得的 `.gba` 放在 `games/` 下。断电选择 SD 启动，连接 HDMI 后上电。

**从 QSPI 启动**　先将同一镜像写入板载 Flash，断电选择 QSPI。系统可无卡启动，也能使用 FAT32 或 exFAT 数据卡。单分区 exFAT 卡无法直接引导 Zynq-7000。

## 从 SD 卡启动

1. 备份 SD 卡。按下文构建 v2.0.0 的 `BOOT.BIN`，或使用同一构建提供的镜像和校验文件。不要混用旧版 bitstream 和新版应用。请保留原卡带存档，旧即时存档无法可靠迁移。
2. 将 `BOOT.BIN` 放入 FAT32 卡根目录。将合法取得的 `.gba` 文件放到 `games/`。使用内置 BIOS 时，先将根目录的外部 `boot.rom` 移出。
3. 在 Zybo Z7-20 断电时选择 SD 启动，插入卡，接好 HDMI 和手柄后上电。菜单扫描完成后选择游戏，见[输入说明](input.md)。
4. 串口波特率为 115200，运行 `rom list` 检查扫描结果，`rom status` 检查当前游戏。若出现 `[FATFS] unsafe FAT32`，请停机，先在电脑上恢复数据。参阅[存档保护](architecture.md)。

## v2.0.0 的显示与指示灯

v2.0.0 首次启动默认使用英文。按 Y 或使用 SW2 打开设置，选择 **Language** 后按 A，立即切换至简体中文。切换后请让系统空闲至少两秒，等待设置写入 SD 卡。游戏文件名保留原文。选择 **手柄 → 按键学习** 可配置键位，详见[手柄说明](input.md)。

开机时，亮光从 LD3 扫到 LD0，LD6 和 LD5 交替亮起青蓝与紫色，汇成白光后渐变到正常指示状态。灯效持续三秒，与菜单并行。关灯模式不播放，游戏加载、存储告警和自检优先。在空闲菜单执行 `led intro` 可重播。

以下操作适用于从 v2.0.0 源码构建的配套硬件与应用。自动模式按显示器能力依次选择 1080p60、720p60、1080p30、640×480。1080p60 存在已知串行器最小周期例外。遇到黑屏，启动时同时按住 BTN4 和 BTN5，使用 VGA 分辨率的 DVI 输出。内部帧计数正常仍需核对屏幕实际显示。

在系统设置中选择 LED，用 A 切换模式，上下调节亮度。经典模式下 LD5 显示运行状态，LD3、LD2、LD1、LD0 从左到右显示加载进度和音量。LD6 蓝色表示正在加载，琥珀色表示正在写入，绿色短亮表示存档写入成功。红色提示存储故障，请检查串口日志。关闭灯光会一并关闭灯光警告。设置写入 `0:/GBA/config/system.bin`，更改后请等待写入完成再关机。

### HDMI 插拔提示

在经典和音乐模式下，拔线后右侧彩灯 LD5 琥珀色双闪，随后保持低亮，四颗单色灯从两端向中间收拢。重新插线后，LD5 以蓝光提示检测，转为青色等待出帧，确认新帧后短亮绿色，再恢复平时的灯效。单色灯从中间向两侧展开。绿灯表示板端已送出新帧，电视实际显示和音频播放需另行确认。LD5 持续红色双闪表示视频输出失败。左侧 LD6 仍负责加载和存储提示。

加载和退出进度优先占用单色灯。极简模式省略扫灯和蓝青过渡，诊断模式直接显示状态，LD1 亮表示已确认视频输出。关闭灯光后不提示插拔。串口命令 `led status` 可查看显示状态、连接代次和插拔提示是否在进行。单独切换分辨率不会触发插拔动画。

```text
led status
led intro
led mode classic|music|minimal|diagnostic|off
led brightness 25|50|75|100
led test
led auto
```

音乐电平、加载动画和自检沿同一方向展开。单色灯之后是左侧 LD6 和右侧 LD5，各按红、绿、蓝顺序测试。诊断模式下 LD0 指示帧活动，LD1 指示视频，LD2 指示音频，LD3 指示存档错误。

## 串口与校时

串口参数为 115200、8N1。通过 `log stats` 查看发送队列、接收环高水位和错误。队列占用按消息计，接收占用按字节计。使用 `log level video warn` 暂时限制视频日志，`log level all info` 恢复默认值。`log clear` 清除发送统计，接收错误自启动累计。自动化使用 `transaction-v1`，每次握手后按请求号匹配 BEGIN、DATA 和 END，后台消息使用 !EVENT。遇到主机异常断开，可在控制台单独输入 `protocol exit` 恢复交互。输入行连同协议头最长 191 字节。

游戏需要真实日期时先查看 `rtc status`。如时间明显偏离，确认电脑时间正确并退出其他串口程序，然后用 `python scripts/board/rtc_auto_calibrate.py` 选择开发板串口进行校时。该操作会更新计时数据。存储的时间戳无法反推出断电时长。一般游戏无需每次启动都校准。

## 从源码构建

安装 Vivado/Vitis 2025.2.1、Zynq-7000 支持和 Zybo Z7-20 板卡文件。使用 Python 3.15 虚拟环境和支持 transaction-v1 的 FPGAFlow 2.0.1 项目配套构建。以下示例假设 wheel 与 `GBA-Zynq7020` 源码目录位于同一个父目录。

```sh
python3.15 -m pip install --force-reinstall ./fpga_flow-2.0.1-py3-none-any.whl pyserial jsonschema
cd GBA-Zynq7020
```

在项目根目录创建本机配置 `fpga-flow.local.toml`，不纳入版本控制。按实际安装路径、硬件服务器和串口调整这份 Linux 示例。

```toml
[toolchains.vivado]
command = "/tools/AMDDesignTools/2025.2.1/Vivado/bin/vivado"

[toolchains.vitis]
command = "/tools/AMDDesignTools/2025.2.1/Vitis/bin/vitis"

[targets.zybo_z7_20]
hw_server_url = "tcp:127.0.0.1:3121"

[targets.zybo_z7_20.uart]
port = "/dev/ttyUSB1"
```

仓库已包含三套锁定的 IP 快照。构建前先检查设备清单。

```sh
export FPGA_FLOW_LOCAL_CONFIG="$PWD/fpga-flow.local.toml"
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

## 通过 JTAG 运行

**这一步会复位目标板，中断当前应用。** 确认目标板并关闭占用串口的程序。操作保留 QSPI 内容。

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

使用同一次依赖链的 bitstream、PS 初始化脚本和 ELF。核对 `build/fpga-flow/runs/` 中的哈希，交付目录 `current` 可能指向旧归档。参阅[构建与测试](build-and-test.md)。
