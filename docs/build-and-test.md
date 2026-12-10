# 构建和部署

## FPGAFlow 构建

安装 FPGAFlow 1.1.0 和 Vivado/Vitis 2025.2.1，在仓库外的本地配置中设置工具路径、硬件服务器与串口。

```sh
fpga-flow --project fpga-project.toml doctor --stage hardware
fpga-flow --project fpga-project.toml build --stage boot --with-deps
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

hardware 生成 bitstream 与 XSA，platform 生成 FreeRTOS BSP 与 FSBL，app 编译应用，boot 生成启动镜像。每个阶段按实际输入和依赖产物判断缓存。运行目录位于项目内 `build/fpga-flow/runs/<run-id>/`。

## 更新 EmbeddedVideoIP

将 canonical `EmbeddedVideoIP` 克隆到 GBA 的相邻目录。workspace 依次完成 canonical 验证与发布、校验导入、GBA 构建、JTAG 和板级验证。

```sh
fpga-flow --workspace fpga-workspace.toml plan --json
fpga-flow --workspace fpga-workspace.toml run --allow-side-effects --allow-destructive
```

GBA host/RTL 节点设为可选，`--include-optional` 将其加入运行。四种模式的 workspace 验证节点在每种模式结束后返回 LVGL 主菜单，再开始下一次模式切换。导入器同步硬件 IP、PS 库及依赖锁，保存 ZIP 和目录树哈希。完成四种模式的采集卡与串口核对后，执行 [QSPI 写入](#qspi)。具体阶段见[维护说明](fpga-flow-maintainer.md)。

## Vivado/Vitis GUI

在 Vivado 2025.2.1 打开 `vivado/gba-zynq7020.xpr`，生成 BD 输出产品，依次运行综合、实现与 bitstream，并导出包含 bitstream 的 XSA。

在 Vitis 使用该 XSA 建立 `platform`，输出至 `src/ps/platform/`，配置 `ps7_cortexa9_0` FreeRTOS domain、262144 字节 heap 和 `xilffs`。FatFs 使用 `FILE_SYSTEM_USE_LFN=2`、`FF_LFN_UNICODE=2`、`FF_CODE_PAGE=437`、`FF_MAX_LFN=255`、`FF_LFN_BUF=765`、`FF_SFN_BUF=34`。

基于该 domain 导入 `src/ps/app/src/app.yaml` 所在源码目录并构建。Boot Image 按 FSBL、bitstream、应用 ELF 的顺序生成 `BOOT.BIN`。XSA、FSBL 和 ELF 对应同一硬件版本。

## Vivado 续跑判定

`config/hardware_resume.json` 列出 RTL、Block Design、XCI、XDC、IP 源码、器件型号、顶层和配方版本。构建脚本使用这些内容和 Vivado 版本计算硬件设计指纹。`build/fpga-flow/state/hardware_design_resume.json` 记录指纹及综合、route DCP 的 SHA-256。

Vivado 会为 Block Design 升级写回 `.bd`、`.xci` 和 `.xpr`。硬件阶段在 `mutable_inputs` 中声明这些文件。FPGAFlow 比较阶段前后的文件哈希，只对已声明的工程元数据保存阶段结束后的指纹。构建输出目录中的 run-local Tcl hook 从版本控制中的模板生成，不进入设计输入集合。

FPGAFlow 从历史成功记录中寻找指纹和输出哈希都匹配的阶段产物。匹配后，构建阶段直接命中缓存。Vivado 指纹和 DCP 哈希匹配时，构建脚本把对应 run 标为有效并复用该检查点。

DCP 已清理但签核 bitstream 与 XSA 仍在历史 run 中时，GBA adapter 会比较当前与历史设计输入。它核对 canonical IP 版本、core revision、RTL/XDC 哈希、包元数据、设计契约和 Vivado 版本。包的 `coreCreationDateTime` 与构建目录只影响包元数据哈希，不影响 RTL 输入身份。复用前，adapter 按当前 QoR 策略重新执行 post-route timing、CDC、DRC、bus-skew、四模式静态时序和 XSA bitstream 一致性检查。

设计源、约束、接口参数或配方变化时，指纹不匹配，Vivado 重新生成 Block Design 并运行受影响阶段。仅 QoR 策略变化时，流程重新检查已有报告；当前门禁全部通过后，可复用已签核 bitstream 与 XSA。

## 最终实现门禁

Vivado 在放置阶段使用额外的 setup 目标裕量，在布线阶段使用额外的 hold 目标裕量。布线完成后恢复原始约束，执行 post-route 优化和最终门禁。

全局 setup WNS 至少为 +0.500 ns，hold WHS 至少为 +0.200 ns。TNS 和 THS 为 0，bus skew 检查通过，DRC Error 为 0。四个 HDMI 时钟模式分别检查时序和 CDC。1080p60 的 OSERDESE2 脉宽超频项单列记录。

门禁通过后，Vivado 从同一份 DCP 直接生成 bitstream。FPGAFlow 核对 XSA 内的 bitstream 与单独发布的文件一致。

## QSPI

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_qspi --allow-destructive --allow-side-effects
```

Flash 型号为 `w25q128jv-qspi-x4-single`，容量 16 MiB，offset 为 0，blank-check 开启，读回 Verify 默认关闭，按镜像范围擦除。`deploy_qspi_release` 提供开启读回 Verify 的阶段。

## 验证

```sh
fpga-flow --project fpga-project.toml validate --suite host-regression
fpga-flow --project fpga-project.toml validate --suite rtl-project --target zybo_z7_20
fpga-flow --project fpga-project.toml validate --suite rtl-cpu --target zybo_z7_20
python3 tests/formal/rtl/run_rtl_formal.py
python3 tests/formal/gba_core/run_gba_core_formal.py
fpga-flow --project fpga-project.toml validate --suite board-smoke --target zybo_z7_20 --allow-side-effects
fpga-flow --project fpga-project.toml validate --suite board-runtime --target zybo_z7_20 --allow-side-effects
```

`board-runtime` 检查 UART 返回的时钟、HDMI、VDMA 和音频路由状态。`gameplay-audio-signal` 是独立的 Linux ALSA 采集套件，设置 `FPGA_CAPTURE_FORMAT=alsa` 与 `FPGA_CAPTURE_INPUT` 后运行。Windows DirectShow 采集归档在板级验证记录中。

主机逻辑、RTL、最终时序、板端诊断、图像采集和人工验收的记录方式见[验证矩阵](verification.md)。
