# 开始使用

[English](../en/getting-started.md) · **简体中文** · [首页](../../README.zh-CN.md)

## 从 SD 卡启动

1. 备份 SD 卡和存档。在 [v1.1.2](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.2) 下载 `BOOT.BIN` 和 `SHA256SUMS`，用 `sha256sum BOOT.BIN` 核对镜像。需要 bitstream、XSA、FSBL、PS 初始化脚本和 ELF 时再下载 ZIP。
2. 将 `BOOT.BIN` 放入 FAT32 卡根目录。将合法取得的 `.gba` 文件放到 `games/`，避免重名。使用内置 BIOS 时，先将根目录的外部 `boot.rom` 移出。
3. 在 Zybo Z7-20 断电时选择 SD 启动，插入卡，接好 HDMI 和手柄后上电。中文菜单扫描完成后选择游戏，见[输入说明](input.md)。
4. 串口波特率为 115200，运行 `rom list` 检查扫描结果，`rom status` 检查当前游戏。若出现 `[FATFS] unsafe FAT32`，请停机，先在电脑上恢复数据。参阅[存档保护](architecture.md)。

## 从源码构建

安装 Vivado/Vitis 2025.2.1、Zynq-7000 支持和 Zybo Z7-20 板卡文件。在 Python 3.15 虚拟环境中安装工具。

```sh
git clone --branch v1.2.0 https://github.com/ArthurPan2026/FPGAFlow.git
python3.15 -m pip install './FPGAFlow[uart]'
git clone https://github.com/ArthurPan2026/GBA-Zynq7020.git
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

仓库已包含两套锁定的 IP 快照。构建前先检查设备清单。

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

## 通过 JTAG 运行

**这一步会复位目标板，中断当前应用。** 确认目标板并关闭占用串口的程序。操作保留 QSPI 内容。

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

使用同一次依赖链的 bitstream、PS 初始化脚本和 ELF。核对 `build/fpga-flow/runs/` 中的哈希，交付目录 `current` 可能指向旧归档。参阅[构建与测试](build-and-test.md)。
