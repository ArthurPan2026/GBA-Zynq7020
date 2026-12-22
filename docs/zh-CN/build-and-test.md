# 构建和部署

[English](../en/build-and-test.md) · **简体中文** · [首页](../../README.zh-CN.md)

## 调试时按影响选测

先用同一预算编号预览和执行。示例编号仅供演示，每个新任务分配自己的编号。BIOS 检查需要 ARM GNU 汇编器、objcopy 和 uv 的离线 Unicorn 2.1.4 缓存。

```sh
fpga-flow fast-plan --changed src/rtl/gba-core/rtl/gba_bios.mem --budget-id debug01 --jobs 2 --json
fpga-flow validate --suite focus-bios --budget-id debug01
fpga-flow validate --suite focus-interfaces --budget-id debug01
```

单改内置镜像时检查重汇编结果、SWI 和复位。CPU 用例可单独选取，例如 `focus-cart-probe`。运行器自检 `focus-dispatch` 只检查选择和输出路径。双 IP 改动保留接口和相关配置检查，构建与实板验证单独排期。预算不足时查看延期项，不能据此签核。下文的完整回归命令仅在确有全量需求时运行。

## 重建内置 BIOS

[汇编源](../../firmware/open-bios/upstream/)取自 [Cult-of-GBA/BIOS 61158c3](https://github.com/Cult-of-GBA/BIOS/tree/61158c3ca38e5742425c65ae3d7080c02f59df57)，保留 MIT 许可。本地修改了 `bios_calls/register_ram_reset.s` 和 `bios_calls/decompression/lz77.s`。后者在读取长度前拒绝低地址，测试覆盖两个 LZ77 入口、空指针和 0x02000000 边界。从仓库根目录使用 Python 3、GNU Arm binutils（Ubuntu 包 `binutils-arm-none-eabi`）执行以下命令。重建本身无需联网、商业 ROM 或原机 BIOS。

```sh
python firmware/open-bios/build.py --check --binary bios-test.bin
python -m pip install unicorn==2.1.4
python firmware/open-bios/test_reset.py bios-test.bin --all
python firmware/open-bios/test_services.py bios-test.bin
```

临时文件 `bios-test.bin` 仅供离线测试。可用 `--prefix /path/to/arm-none-eabi-` 指定工具。更新汇编后先执行 `python firmware/open-bios/build.py --write`，再执行上述检查。脚本将 16 KiB 映像按小端转为 4096 行 32 位字，写入 `src/rtl/gba-core/rtl/gba_bios.mem`。同时提交源码与生成文件，重新综合、实现并打包。单独更新 ELF 无法更新 PL 内置 ROM。

升级上游时先验证未修改的二进制，再复核本地修订及测试中固定的 SWI 表偏移 `0x17c`。测试内置版本时，确认 SD 根目录没有可用的 `boot.rom`，已有的外部加载功能仍会优先尝试该文件。

## FPGAFlow 构建

安装 FPGAFlow 2.0.1 和 Vivado/Vitis 2025.2.1，在仓库外的本地配置中设置工具路径、硬件服务器与串口。

```sh
fpga-flow --project fpga-project.toml doctor --stage hardware
fpga-flow --project fpga-project.toml build --stage boot --with-deps
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

hardware 生成 bitstream 与 XSA，platform 生成 FreeRTOS BSP 与 FSBL，app 编译应用，boot 生成启动镜像。每个阶段按实际输入和依赖产物判断缓存。运行目录位于项目内 `build/fpga-flow/runs/<run-id>/`。

## 更新音视频 IP

使用含自定义归档路径支持的 FPGAFlow 源码和两个相邻目录 `../EmbeddedVideoIP`、`../EmbeddedAudioIP`。工作区分别构建两个本地依赖包，校验后装入独立目录。单独构建 GBA 时使用已有依赖和锁。音频硬件与驱动要配套更新。只做 JTAG 验证时，构建到 `app` 并单独选择 `deploy_jtag`，不需要生成启动镜像。

远程调试时，用 `FPGA_FLOW_LOCAL_CONFIG` 指向仅含 `[targets.zybo_z7_20]` 和 `hw_server_url` 的本地 TOML 文件。若串口采用独立采集工具，请将串口设置留在该工具中。部署前比对所选硬件和应用的 SHA-256 与构建记录，确认设备和 JTAG 链正确。

```sh
fpga-flow --workspace fpga-workspace.toml plan --json
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

工作区的 host 和 RTL 节点依赖两组导入结果。四种模式的验证节点在每种模式结束后返回 LVGL 主菜单。导入器保存 ZIP 和目录树哈希。重新导入前核实版本、发布包哈希及本地差异。工作区还包含可选的 QSPI 节点，运行前应检查计划。

### 音频依赖核验

单工程构建可直接使用仓库自带的 IP 与驱动。复查归档时，从 [EmbeddedAudioIP v1.1.0](https://github.com/ArthurPan2026/EmbeddedAudioIP/releases/tag/v1.1.0) 下载两个 ZIP 及 SHA256SUMS，在独立目录运行 `sha256sum -c SHA256SUMS`。再与 `ip-repo/embedded-audio-ip-DEPENDENCY-LOCK.json` 对照。硬件 ZIP 摘要为 `72f8fc62f4269c9f09917d34eb4f666474421cec29393c28d601e86d54e93246`，驱动为 `4e4694874addc0a81b0c0c5140bc6637b7eee0f6904d655ae57f0c2349bc89db`。工作区要求版本 1.1.0、核修订 4。Vivado 重新打包会写入创建时间，复现已发布的压缩包哈希时请直接取用发布附件。

## Vivado/Vitis GUI

在 Vivado 2025.2.1 打开 `vivado/gba-zynq7020.xpr`，生成 BD 输出产品，依次运行综合、实现与 bitstream，并导出包含 bitstream 的 XSA。

在 Vitis 使用该 XSA 建立 `platform`，输出至 `src/ps/platform/`，配置 `ps7_cortexa9_0` FreeRTOS domain、262144 字节 heap 和 `xilffs`。FatFs 使用 `FILE_SYSTEM_USE_LFN=2`、`FF_LFN_UNICODE=2`、`FF_CODE_PAGE=437`、`FF_MAX_LFN=255`、`FF_LFN_BUF=765`、`FF_SFN_BUF=34`。

基于该 domain 导入 `src/ps/app/src/app.yaml` 所在源码目录并构建。Boot Image 按 FSBL、bitstream、应用 ELF 的顺序生成 `BOOT.BIN`。XSA、FSBL 和 ELF 对应同一硬件版本。

## Vivado 续跑判定

`config/hardware_resume.json` 列出 RTL、Block Design、XCI、XDC、IP 源码、器件型号、顶层和配方版本。构建脚本使用这些内容和 Vivado 版本计算硬件设计指纹。`build/fpga-flow/state/hardware_design_resume.json` 记录指纹及综合、route DCP 的 SHA-256。

Vivado 会为 Block Design 升级写回 `.bd`、`.xci` 和 `.xpr`。硬件阶段在 `mutable_inputs` 中声明这些文件。FPGAFlow 比较阶段前后的文件哈希，只对已声明的工程元数据保存阶段结束后的指纹。构建输出目录中的 run-local Tcl hook 从版本控制中的模板生成，不进入设计输入集合。

FPGAFlow 从历史成功记录中寻找指纹和输出哈希都匹配的阶段产物。匹配后，构建阶段直接命中缓存。Vivado 指纹和 DCP 哈希匹配时，构建脚本把对应 run 标为有效并复用该检查点。

硬件阶段未直接命中时，后端先序列化项目清单，核对 PS–PL 契约、已安装 IP 和驱动，在 Linux 上执行 Codec 故障测试。可以在 FPGAFlow 环境中运行 `python3.15 -c "from scripts.flow.fpga_flow_artifacts import hardware_preflight; hardware_preflight()"` 单独检查。

独立检出时，硬件输入、目标、命令、工具版本、验收策略和输出哈希匹配，即可复用验收过的 bitstream、XSA 和报告。Python 重新判读时序、CDC、DRC、总线偏斜与四模式报告，逐字节核对 XSA 中的 bitstream。若后端成功而随后清单归档失败，须能从哈希已验证的日志中核对归档前的产物摘要。运行期间输入发生变化的失败记录不能复用。报告缓存未命中时再检查 DCP，按需恢复或重建。

## 最终实现门禁

Vivado 在放置阶段使用额外的 setup 目标裕量，在布线阶段使用额外的 hold 目标裕量。布线完成后恢复原始约束，执行 post-route 优化和最终门禁。

全局建立裕量 WNS 至少为 +0.500 ns，保持裕量 WHS 至少为 +0.200 ns。TNS 和 THS 为 0，总线偏斜检查通过，DRC 错误为 0。四个 HDMI 时钟模式分别检查时序和 CDC。1080p60 的 OSERDESE2 最小周期违例单列记录。

若全局建立裕量非负且最多有 8 个端点低于目标，脚本会尝试调整 7 系列器件上未锁定的 LUT6 输入，只重布对应的数据分支。检查所有网络是否接通，并复核全局建立与保持裕量。布线不完整、建立裕量仍不足或保持裕量低于允许值时，重新打开原检查点。恢复时序约束时只载入时序命令，已布线的引脚映射由检查点保留。查看 `hold_audit.tsv` 和 `final_route_status.rpt` 可核对变更与连通性。

门禁通过后，Vivado 从同一份 DCP 直接生成 bitstream。FPGAFlow 核对 XSA 内的 bitstream 与单独发布的文件一致。

## 限制综合和实现范围

脚本变更可能让外层硬件阶段缓存失效，同时设计指纹与两个检查点仍然匹配。时序复验前，先按设计清单和恢复记录核对综合与布线后 DCP。仅对当次进程设置 `ZYNQ_GBA_ROUTED_ONLY=1` 可禁止未命中时启动综合或实现。后端仍可能打开 Vivado、局部优化保持裕量、执行签核并重新导出产物。只想读取已有报告时，可使用支持 `timing-review` 的 FPGAFlow 版本查询历史运行。

需要重新实现且显式指定了 `ZYNQ_GBA_INCREMENTAL_DCP` 时，脚本在重置实现前留存参考文件，文件缺失则停止。旧版把报告异常和时序失败也交给同一错误处理分支，可能清空实现并自动重跑。现在候选失败时保留原始错误并输出 `FPGA_FLOW_IMPL_STOP` 和 `retry=none`。应先检查第一次失败的原因，再决定是否单独执行全量实现。`tests/flow/test_impl_scope.py` 通过 Tcl 故障注入检查尝试次数、参考文件留存和检查点保护。

## QSPI

v1.1.8 的 QSPI 写入记录见[验证矩阵](verification.md)。使用 `deploy_qspi` 进行普通写入，需要读回校验时使用 `deploy_qspi_release`。下载后可用 `sha256sum -c SHA256SUMS` 核对全部发布附件。

v1.1.0 的镜像校验值和启动记录见[验证矩阵](verification.md#v110-qspi-烧录记录)。日常验证使用 JTAG。

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_qspi --allow-destructive --allow-side-effects
```

Flash 型号为 `w25q128jv-qspi-x4-single`，容量 16 MiB，offset 为 0，blank-check 开启，读回 Verify 默认关闭，按镜像范围擦除。`deploy_qspi_release` 提供开启读回 Verify 的阶段。

## 验证

调整回溯逻辑时，同时核对 [XSim 调度测试与 DDR 检查](../../tests/compat/README.md)。`tb_snapshot_pacing` 检查环形缓冲区绕回、读档、超时和强制欠拍。`tb_rewind_schedule` 使用应用默认参数，检查采集过程中到达的检查点请求。两者都需配合整机仿真和实板观察。

先运行 `python3.15 -B -m unittest tests.flow.test_rtl_manifest tests.flow.test_qor_gate tests.host.ps.test_ddr_layout tests.host.ps.test_state_commit tests.compat.test_history tests.compat.test_state_probe`。核对软件、测试台和共享地址契约是否进入相应阶段的指纹。修改 CPU 套件时同步更新清单与输入范围。卡带探针覆盖 GPIO 模式切换、Flash 识别和擦除完成顺序。[重放配置及即时存档回读](../../tests/compat/README.md) `tb_state_commit` 在每次传输间插入空闲周期，检查最终长度字的写入顺序。主机用例另测缓存未更新、旧完成位、迟到写入和错误恢复。

```sh
fpga-flow --project fpga-project.toml validate --suite host-regression
fpga-flow --project fpga-project.toml validate --suite rtl-cpu --target zybo_z7_20 --full-reason "CPU regression"
python3 tests/formal/rtl/run_rtl_formal.py
python3 tests/formal/gba_core/run_gba_core_formal.py
fpga-flow --project fpga-project.toml validate --suite board-smoke --target zybo_z7_20 --allow-side-effects
fpga-flow --project fpga-project.toml validate --suite board-runtime --target zybo_z7_20 --allow-side-effects
```

`board-runtime` 检查 UART 返回的时钟、HDMI、VDMA 和音频路由状态。`gameplay-audio-signal` 是独立的 Linux ALSA 采集套件，设置 `FPGA_CAPTURE_FORMAT=alsa` 与 `FPGA_CAPTURE_INPUT` 后运行。Windows DirectShow 采集归档在板级验证记录中。

主机逻辑、RTL、最终时序、板端诊断、图像采集和人工验收的记录方式见[验证矩阵](verification.md)。

## Vitis 增量编译


修改应用源码后运行：

```sh
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

需要更新启动镜像时运行：

```sh
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

`--with-deps` 会核验前置产物。硬件与 platform 输入未变时，Flow 复用已成功且哈希匹配的产物。应用使用固定的 CMake/Ninja 工作区，保留对象文件与依赖记录。普通 C/C++ 源文件变化只重编受影响的编译单元，然后链接 ELF。共享头文件、编译选项或工具链变化可能触发更多文件重编。

可复用工作区位于 `build/fpga-flow/cache/vitis-app/<key>/`，按 platform、工具链路径、应用模板和 domain 隔离。platform 缓存位于 `build/fpga-flow/cache/vitis-platform/<key>/`，按 XSA 内容、Vitis 版本、FatFs 配置脚本和 FreeRTOS heap 配置隔离。复制到新 run 的相同 XSA 不会仅因路径变化而强制新建 platform。

每次应用构建把 ELF、配置日志和编译日志复制到该 run 的 `work/vitis-result/`，再发布到该 run 的 `work/artifacts/`。后续增量构建不会覆盖历史交付副本。`backend/app.json` 记录实际编译单元数量、是否链接、耗时与增量工作区。

首次建立某个缓存需要完整编译。删除 `cache/` 后，下一次会重新建立缓存。日常修改源码时保留缓存，不使用清理命令。

## 状态与证据

```sh
fpga-flow --project fpga-project.toml status --stage app
fpga-flow --project fpga-project.toml history --stage app
fpga-flow --project fpga-project.toml watch --run-id RUN_ID --follow
```

Flow 的输入锁与短索引保存在仓库外。完整命令、输入哈希、输出哈希和执行结果保存在 `build/fpga-flow/runs/<run-id>/run.json`。应用增量缓存用于加速编译，验收与部署仍以对应 run 的产物和哈希为准。

## 中文字体

480p 使用 12 像素 Fusion Pixel，两种 1080p 模式使用 24 像素 Fusion Pixel。源文件与许可证位于 `src/ps/app/src/third-party/fonts/fusion-pixel-font/`。重新生成 Fusion Pixel 需要 `fonttools` 和 `lv_font_conv`。

720p 使用 [Fusion Pixel 10 像素简体中文等宽版](https://github.com/TakWolf/fusion-pixel-font/releases/tag/v2026.11.10)，整数放大两倍到 20 像素。行高保留 34 像素，缺字回退到现有 24 像素 Fusion Pixel。源字体和许可说明保存在同一目录。重新生成请使用 lv_font_conv 1.5.3。常规构建直接使用仓库内的 C 文件，无需联网。

```sh
python scripts/maintenance/fonts/gen_lvgl_fusion_font.py --font src/ps/app/src/third-party/fonts/fusion-pixel-font/fusion-pixel-10px-monospaced-zh_hans.ttf --size 20 --lv-font-name ps_ui_font_fusion_20 --output src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_20.c
python scripts/maintenance/fonts/gen_lvgl_fusion_font.py --size 24 --lv-font-name ps_ui_font_fusion_24 --output src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_24.c
```

切换模式后检查中英文混排、长标题滚动与字库选择。对比画面时请按各模式的原始分辨率采集并关闭预览缩放。

## 游戏显示名与文件身份

在游戏库按右方向键，选择“游戏信息”，按 A 可查看原始路径、卡带编号、容量以及 CRC 和 BIOS 信息。长路径用上下键翻页。CRC 在启动时读取，浏览列表不会触发整份 ROM 校验。按 B 返回。启动选项和存档管理顶部显示当前列表序号及游戏名。槽位数字表示当前配置，不代表已有有效快照。

列表以原始文件名去掉最后的 `.gba` 作为排序键。仅当末尾同时出现已知地区和与文件字节数一致的容量时，才把这些后缀及可选语言标签分开显示。例如 5 MiB 的 `Example v2(简)(US)(40Mb).gba` 显示为 `Example v2`，标签为 `(简)(US)(40Mb)`。Mb 表示兆比特，此处按 1 Mb 等于 131072 字节计算。标签仅来自文件名，不能证明语言、地区或版本。

不熟悉的后缀、汉化组、修订号和标题内的括号照原样保留。缩短后重名的条目恢复完整文件名主体并显示序号。列表中可能被截短的名称也显示序号。序号只在当前列表中有效。刷新后优先按完整路径恢复选择。启动、存档和即时存档操作都不会把显示名或列表序号当作文件路径。
