# VPSS Scaler Only 集成

[English](vpss-integration.md) · **简体中文**

需要缩放时，在接入工程中将 AMD Video Processing Subsystem 置于 S_AXIS_VIDEO 上游。Scaler Only 无需外部帧存储。IP 包不包含 VPSS 工程。直连时配置每拍一个 24 位像素，按[组合接口](composite-ip-api.zh-CN.md)传递背压及帧行标记。

## 切换尺寸

1. 确认目标 VIC，暂停视频源，避免旧尺寸数据进入新时序。
2. 按 PG231 同时处理 VPSS 外部复位和内部 GPIO 复位。配置输入输出尺寸、格式和每拍像素数，按驱动要求释放复位并确认就绪。
3. 配置上游并从完整帧边界恢复。VPSS 输出宽高必须等于选定 VIC 的有效区域。使用 VideoOut_ConfigureMode 提交相同尺寸。
4. 轮询状态直至切换结束，检查帧错误。VPSS 输出每分量 8 位的 RGB，按 R、B、G 排列。即使 HDMI 选择 YCbCr 4:4:4，VPSS 仍输出 RGB，由 EVIP 转换。

## 吞吐量

按输入与输出中较大的像素吞吐量选择时钟，预留至少 10% 余量。核对目标器件、资源与时序。IP 自身综合报告不包含上游 VPSS。

[PG231 Scaling](https://docs.amd.com/r/en-US/pg231-v-proc-ss/Scaling), [PG231 GPIO](https://docs.amd.com/r/en-US/pg231-v-proc-ss/GPIO), [PG231 AXI4-Stream Video](https://docs.amd.com/r/en-US/pg231-v-proc-ss/AXI4-Stream-Video) 及 [PG231 Performance](https://docs.amd.com/r/en-US/pg231-v-proc-ss/Performance).
