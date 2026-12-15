# 手柄输入与 USB Host

[English](../en/input.md) · **简体中文** · [首页](../../README.zh-CN.md)

## 从菜单进入游戏

加载 ROM 时清除游戏按键和短按缓存，LVGL 继续接收原始手柄状态。解除核心复位前，先处理待收报告，逐个屏蔽仍按住的输入源，直到对应按键松开、摇杆回中或扳机回落。此时其他新按键立即可用。切换游戏时重新建立屏蔽状态。板载按键经 PL 独立接入，不经过这条 USB 路径。

用 `python -m unittest discover -s tests/host -p test_input_handoff.py` 回归交接、短按、断开和重新加载。

源码位于 `src/ps/app/src/`。UsbHost 管理设备枚举与传输，Input 负责匹配驱动、解析报告并发布按键状态。支持 Xbox 360 风格的 20 或 32 字节报告和 Switch HID 的 0x30、0x21、0x3F 报告。

## 设备匹配与生命周期

输入服务拥有 `PsAppInputState`。静态表先匹配 Switch 专用配置，再匹配已知 VID/PID，最后匹配通用 XInput 接口。带代次的连接、断开和传输 API 要求非零代次。兼容入口在连接时分配代次，在断开和中断报告入队时记录当前代次。服务消费事件时丢弃已过期的报告，防止旧设备影响新设备。

## 默认映射

- D-Pad -> GBA 方向键
- Left Stick（超过死区）-> GBA 方向键
- Back -> Select
- Start -> Start
- LB 或 LT(>=阈值) -> L
- RB 或 RT(>=阈值) -> R
- 默认 `PS_APP_INPUT_MAP_AB_BY_POSITION=0`：
  - GBA A <= XInput A（下侧按键）
  - GBA B <= XInput B（右侧按键）

可通过 `Common/Inc/ps_project_config.h` 调整：

- `PS_APP_INPUT_MAP_AB_BY_POSITION`
- `PS_APP_INPUT_LSTICK_DEADZONE`
- `PS_APP_INPUT_TRIGGER_THRESHOLD`

## 串口诊断

使用 `usb status` 查看枚举状态，使用 `input status` 查看按键。通过 `input inject <hex>` 注入报告可单独检查解析路径。结束后发送释放报告并执行 `input detach`。注入测试不能验证物理 USB 连接。

## 热插拔与恢复

1. 物理层去抖：对 `PORTSC.CCS` 的连接/断开分别做稳定窗口确认，再触发后续动作。
2. 枚举观察窗口：检测到稳定连接后，先进行 root hub 扫描与观察，不立即做端口复位。
3. 分级恢复 + 退避：超时仍未枚举时才执行 `PortReset`，并采用指数退避冷却，避免抖动期反复 reset。
4. 断开兜底：若物理层已稳定断开但上层事件漏报，超时后主动执行逻辑 detach，防止按键状态“卡住”。

可在 `Common/Inc/ps_project_config.h` 调整阈值：

- `PS_APP_USBHOST_CONNECT_DEBOUNCE_TICKS`
- `PS_APP_USBHOST_DISCONNECT_DEBOUNCE_TICKS`
- `PS_APP_USBHOST_ENUM_OBSERVE_TICKS`
- `PS_APP_USBHOST_SCAN_RETRY_TICKS`
- `PS_APP_USBHOST_STALE_DETACH_TICKS`
- `PS_APP_USBHOST_ENUM_RETRY_COOLDOWN_BASE_TICKS`
- `PS_APP_USBHOST_ENUM_RETRY_COOLDOWN_MAX_TICKS`

## 新增设备

1. 在 `Input/Drivers/ps_app_input_profile.c` 中登记 VID/PID、接口匹配掩码、能力和传输时序。
2. 优先复用解析器。需要新协议时在 ps_app_input_driver.c 注册操作，将解码逻辑留在协议模块。
3. 在 `tests/host/ps/test_input_driver_registry.c` 增加匹配、策略、时序及有效报告样本。运行 Host 回归，再做实际插拔测试。
