# 十通道 AXI4-Lite LED 控制器

四颗单色灯和两颗 RGB 灯共享一个 32 位控制字。每路可独立设置八档亮度。全局模式支持常亮、闪烁、流水和呼吸。复位后全部熄灭。

## 灯光控制

通道 i 的亮度位于 CONTROL 的 [3i+2:3i]。按通道 0 至 9 排列为 LD0 至 LD3、LD5 红绿蓝、LD6 红绿蓝。输出高有效。100 MHz 下 PWM 频率约 1526 Hz。单色灯亮度 0 至 6 对应占空比 0/8 至 6/8，7 为常亮。RGB 各路占空比为亮度值除以 16，最高 43.75%。

**模式位与完整写入示例**

| 位 31 至 30 | 示例值 | 效果 |
|---|---|---|
| 00 | 0x00000007 | 仅 LD0 常亮 |
| 01 | 0x40000FFF | 四颗单色灯同步闪烁，周期约 0.671 秒 |
| 10 | 0xBFFFFFFF | 每 0.168 秒切换一路，十路依次点亮 |
| 11 | 0xFFFFFFFF | 全部通道呼吸，周期约 2.684 秒 |

写入零关闭所有输出。写入不会重启计数器。STATUS 位 9 至 0 为 LED 输出，位 13 至 10 为流水位置，位 31 至 14 为计数器位 27 至 10。输出寄存器比计数器晚一拍。状态反映数字电平，不能测量实际光强。写入 STATUS 或访问其他未定义地址返回 SLVERR。

## 接入 Vivado

解压 `LedController-1.0.0-vivado.zip`，在 Vivado 的 IP 仓库设置中添加 `ip_repo` 目录，更新目录后选择 `local.control:peripheral:LedController:1.0`。压缩包中的 `docs/product-guide.zh-CN.md` 提供连接方法与验证步骤。

## 从源码构建

在安装了 FPGAFlow 文档扩展、Python 3.15 和 Vivado 2025.2.1 的环境中，从源码仓库根目录执行以下命令。

```sh
fpga-flow validate --suite host
fpga-flow ip docs review
fpga-flow build --stage package --with-deps
```

主机检查核对源码和契约。构建依次执行仿真、独立实现、封装及独立工程导入。`CLEAN_CONSUMER_PASS` 表示新工程已生成 IP 目标文件。整机时序和板级行为须在目标系统中另行验证。

本工程基于 FPGAFlow 示例模板。随包提供[模板许可](FPGAFlow-LICENSE.txt)及[第三方说明](FPGAFlow-NOTICES.txt)。
