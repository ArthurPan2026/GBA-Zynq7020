# VPSS Scaler Only

**English** · [简体中文](vpss-integration.zh-CN.md)

Place AMD Video Processing Subsystem upstream of S_AXIS_VIDEO. Scaler Only needs no external frame store. Supply VPSS in the consumer. Use one 24-bit pixel per beat and preserve [AXI markers and backpressure](composite-ip-api.md).

1. Choose a VIC and pause the source to exclude old frames.
2. Manage external and internal GPIO resets per PG231. Set dimensions, formats and pixels per clock, release reset in driver order and check readiness.
3. Resume at a complete frame boundary. Match VPSS output to the active VIC dimensions and commit them via VideoOut_ConfigureMode.
4. Wait for completion and check frame errors. Supply 8-bit RGB in R, B, G order even for YCbCr 4:4:4 output. EVIP performs conversion.

Budget at least 10% above the larger input or output pixel rate. Check device, timing and resources separately. EVIP synthesis excludes VPSS.

[PG231 Scaling](https://docs.amd.com/r/en-US/pg231-v-proc-ss/Scaling), [PG231 GPIO](https://docs.amd.com/r/en-US/pg231-v-proc-ss/GPIO), [PG231 AXI4-Stream Video](https://docs.amd.com/r/en-US/pg231-v-proc-ss/AXI4-Stream-Video) and [PG231 Performance](https://docs.amd.com/r/en-US/pg231-v-proc-ss/Performance).
