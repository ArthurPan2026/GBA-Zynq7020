# 开始开发

## 准备环境

安装 Vivado/Vitis 2025.2.1、Zynq-7000 支持和 Zybo Z7-20 板卡文件。安装 Python 3.15 与 FPGAFlow 1.2.0。

```sh
git clone --branch v1.2.0 https://github.com/ArthurPan2026/FPGAFlow.git
python3.15 -m pip install './FPGAFlow[uart]'
git clone https://github.com/ArthurPan2026/GBA-Zynq7020.git
cd GBA-Zynq7020
```

本地主机配置保存 Vivado/Vitis 路径、hw_server 地址和 UART 设备。具体格式见 FPGAFlow README。项目清单保存工具版本和目标板身份。仓库内已有锁定的 EmbeddedVideoIP 快照。

## 首次构建

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

确认板卡选择正确后再执行下一条命令。它会复位系统并通过 JTAG 下载 PL 和 PS 程序，运行中的应用将中断。此步骤不写入 QSPI。

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

运行结果位于 `build/fpga-flow/runs/`。JTAG 使用同一次依赖链中的 bitstream、PS 初始化脚本和 ELF。交付目录 `current` 可能仍指向上一次归档的构建，请核对产物哈希。

## 首次运行

将自行合法取得的游戏放入 SD 卡的 games 目录，插入开发板。菜单完成扫描后选择游戏。串口使用 115200 波特率，运行 `rom list` 检查扫描结果，`rom status` 检查当前游戏。首次构建无需重新导入 IP。

更多步骤见[构建与测试](build-and-test.md)。
