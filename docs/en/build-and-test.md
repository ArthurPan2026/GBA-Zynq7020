# Build and test

**English** · [简体中文](../zh-CN/build-and-test.md) · [Home](../../README.md)

## Select checks by impact

Use one budget ID for the task. Replace the example ID for each new task. BIOS checks require ARM GNU assembler, objcopy and an offline uv cache for Unicorn 2.1.4.

```sh
fpga-flow fast-plan --changed src/rtl/gba-core/rtl/gba_bios.mem --budget-id debug01 --jobs 2 --json
fpga-flow validate --suite focus-bios --budget-id debug01
fpga-flow validate --suite focus-interfaces --budget-id debug01
```

For a BIOS image change, compare the rebuilt image and test SWIs and reset. Select a single CPU case such as `focus-cart-probe`. The `focus-dispatch` check only exercises selection and output paths. For both IPs, check interfaces and relevant configurations, then schedule builds and board tests separately. Deferred work cannot establish signoff. Use the full regression commands below only for an explicit regression.

## Embedded BIOS

The [local assembly](../../firmware/open-bios/upstream/) uses [Cult-of-GBA BIOS 61158c3](https://github.com/Cult-of-GBA/BIOS/tree/61158c3ca38e5742425c65ae3d7080c02f59df57) under MIT. Local changes cover `bios_calls/register_ram_reset.s` and `bios_calls/decompression/lz77.s`. Test both LZ77 entries with null pointers and the 0x02000000 boundary before rebuilding. From the repository root use Python 3 and GNU Arm binutils (Ubuntu package `binutils-arm-none-eabi`). Rebuilding requires no network, proprietary BIOS or game.

```sh
python firmware/open-bios/build.py --check --binary bios-test.bin
python -m pip install unicorn==2.1.4
python firmware/open-bios/test_reset.py bios-test.bin --all
python firmware/open-bios/test_services.py bios-test.bin
```

Use the temporary binary for offline testing. Set `--prefix /path/to/arm-none-eabi-` for another tool location. After assembly changes run `python firmware/open-bios/build.py --write` before the checks. Commit the assembly and `src/rtl/gba-core/rtl/gba_bios.mem` containing 4096 little-endian 32-bit words. Rebuild the PL and package again. An ELF update alone cannot change the ROM. When updating upstream, reproduce its original binary first and review the local fixes and SWI table offset `0x17c`. Remove external `boot.rom` from the SD root during built-in BIOS tests.

## FPGAFlow

Use [FPGAFlow 2.0.1 and Vivado/Vitis 2025.2.1](getting-started.md). Configure paths, hardware server and UART locally. The last command resets the board.

```sh
fpga-flow --project fpga-project.toml doctor --stage hardware
fpga-flow --project fpga-project.toml build --stage boot --with-deps
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

Hardware produces bitstream and XSA, platform generates the FreeRTOS BSP and FSBL, app builds the ELF and boot packages the image. Each stage checks its inputs and dependency outputs. Runs live in `build/fpga-flow/runs/<run-id>/`.

## Updating video and audio IP

Use FPGAFlow with custom archive path support and sibling checkouts `../EmbeddedVideoIP` and `../EmbeddedAudioIP`. The workspace builds and checks both archives before separate imports. Standalone builds use locked snapshots. Update audio hardware and drivers together. For JTAG stop at app and select deploy_jtag separately.

For a remote hardware server, point `FPGA_FLOW_LOCAL_CONFIG` to a local TOML file containing only `[targets.zybo_z7_20]` and `hw_server_url`. Keep independent serial capture settings in the capture tool. Compare the selected bitstream and ELF hashes with their build records and confirm the device and JTAG chain before deployment.

```sh
fpga-flow --workspace fpga-workspace.toml plan --json
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

Host and RTL workspace nodes depend on both imports. Each mode returns to the LVGL menu. Check ZIP and tree hashes, version and local changes before reimporting. Inspect the plan for optional QSPI nodes.

### Check the audio dependency

Standalone builds use the included IP and driver. To check the archives, download both ZIPs and SHA256SUMS from [EmbeddedAudioIP v1.1.0](https://github.com/ArthurPan2026/EmbeddedAudioIP/releases/tag/v1.1.0) and run `sha256sum -c SHA256SUMS` in a separate directory. Compare with `ip-repo/embedded-audio-ip-DEPENDENCY-LOCK.json`. The hardware digest is `72f8fc62f4269c9f09917d34eb4f666474421cec29393c28d601e86d54e93246` and the driver digest is `4e4694874addc0a81b0c0c5140bc6637b7eee0f6904d655ae57f0c2349bc89db`. Workspace imports require version 1.1.0, core revision 4. Vivado repackaging embeds a creation timestamp. Use the released archives for exact ZIP identity.

## Vivado and Vitis GUI

Open `vivado/gba-zynq7020.xpr`, generate BD products, synthesize, implement and generate the bitstream. Include it in the exported XSA. In Vitis create platform under `src/ps/platform/` for ps7_cortexa9_0 with FreeRTOS, a 262144-byte heap and xilffs. Set FILE_SYSTEM_USE_LFN=2, FF_LFN_UNICODE=2, FF_CODE_PAGE=437, FF_MAX_LFN=255, FF_LFN_BUF=765 and FF_SFN_BUF=34. Import the directory containing `src/ps/app/src/app.yaml`. Package FSBL, bitstream and application ELF in that order from matching hardware.

## Checkpoint reuse

`config/hardware_resume.json` covers RTL, BD, XCI, XDC, IP, part, top and recipe. The fingerprint includes Vivado version. `build/fpga-flow/state/hardware_design_resume.json` records it with synthesis and route DCP hashes. Only declared mutable project metadata (.bd, .xci, .xpr) can use post-stage hashes. Run-local Tcl hooks derive from tracked templates.

FPGAFlow first checks for a matching stage and outputs. On a hardware cache miss the backend serializes the project inventory, checks the PS–PL contract, tests installed IP and driver pairs and runs a codec fault test on Linux before invoking Vivado. For a quick independent check in the FPGAFlow environment run `python3.15 -c "from scripts.flow.fpga_flow_artifacts import hardware_preflight; hardware_preflight()"`.

Standalone checkouts can reuse an accepted bitstream and XSA when hardware inputs, target, command, policy, tool versions and output hashes match. The backend rechecks saved timing, CDC, DRC, bus skew and four static profiles in Python and compares the embedded bitstream byte for byte. A later inventory failure can be recovered only with an output digest in the verified backend log and successful execution. An input change during the build invalidates that run. Without matching reports the flow checks DCPs before launching synthesis or implementation.

## Implementation criteria

Placement and routing add setup and hold margins respectively. Restore original constraints for post-route optimization and final checks. Require WNS ≥ +0.500 ns, WHS ≥ +0.200 ns, TNS and THS zero, passing bus skew and zero DRC errors. Check timing and CDC per mode. Track the 1080p60 OSERDESE2 minimum-period violation separately. Generate the bitstream from the accepted DCP and compare it with the XSA copy.

If setup slack is nonnegative and up to eight endpoints fall short of the target, the script may remap unlocked LUT6 inputs on the 7-series device. It reroutes only the affected data branches and checks connectivity and global margins. Incomplete routing, insufficient setup slack or loss of the required hold margin triggers a rollback to the original checkpoint. Only timing commands are reloaded when restoring constraints. The checkpoint retains physical pin assignments. Review `hold_audit.tsv` and `final_route_status.rpt` for changes and connectivity.

## Controlling synthesis and implementation

The hardware stage can miss after a script change even when both design checkpoints match. Before a timing recheck, verify the synthesis and post-route DCPs against the design manifest and saved state. Set `ZYNQ_GBA_ROUTED_ONLY=1` for that process to forbid launching synthesis or implementation on a miss. The backend can still open Vivado, optimize local hold paths, run signoff and export new artifacts. Use the FPGAFlow `timing-review` command on an existing run for read-only analysis when available.

An explicit `ZYNQ_GBA_INCREMENTAL_DCP` is retained before resetting the implementation run when a new implementation is needed. A missing reference stops the request. Previously a single error handler also retried report and timing failures by clearing the implementation run. A failed candidate now returns the original error with `FPGA_FLOW_IMPL_STOP` and `retry=none`. Inspect the first failure before considering a separate clean run. The Tcl tests in `tests/flow/test_impl_scope.py` cover failure injection, reference retention and the checkpoint guard.

## QSPI

**This overwrites flash.** Prefer JTAG for iteration. Use `sha256sum -c SHA256SUMS` with the complete release asset set. See [verification](verification.md) for the v1.1.8 programming record and previous releases.

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_qspi --allow-destructive --allow-side-effects
```

Both stages write matching BOOT.BIN at offset 0 on w25q128jv-qspi-x4-single (16 MiB). Erase the image range and blank-check. Ordinary deploy_qspi omits readback. Select deploy_qspi_release for verification.

## Validation

For rewind changes, include the [XSim schedule tests and DDR checks](../../tests/compat/README.md). `tb_snapshot_pacing` covers ring wrap, restore, timeouts and a forced overrun. `tb_rewind_schedule` tests a checkpoint requested during capture at the application settings. Follow both with system simulation and board observation.

First run `python3.15 -B -m unittest tests.flow.test_rtl_manifest tests.flow.test_qor_gate tests.host.ps.test_ddr_layout tests.host.ps.test_state_commit tests.compat.test_history tests.compat.test_state_probe`. Check that firmware sources, test benches and the shared address contract enter the appropriate stage fingerprints. Update the manifest and stage inputs together when adding CPU benches. The cartridge probe covers GPIO mode switching, Flash detection and erase completion order. See [replay profiles and live snapshot checks](../../tests/compat/README.md). `tb_state_commit` inserts idle cycles between transfers and checks the final length write. Host tests cover stale cache data, previous completion flags, late writes and error handling.

```sh
fpga-flow --project fpga-project.toml validate --suite host-regression
fpga-flow --project fpga-project.toml validate --suite rtl-cpu --target zybo_z7_20 --full-reason "CPU regression"
python3 tests/formal/rtl/run_rtl_formal.py
python3 tests/formal/gba_core/run_gba_core_formal.py
fpga-flow --project fpga-project.toml validate --suite board-smoke --target zybo_z7_20 --allow-side-effects
fpga-flow --project fpga-project.toml validate --suite board-runtime --target zybo_z7_20 --allow-side-effects
```

board-runtime checks clock, HDMI, VDMA and audio over UART. For Linux ALSA use gameplay-audio-signal with FPGA_CAPTURE_FORMAT=alsa and FPGA_CAPTURE_INPUT. Windows DirectShow evidence is separate. See [verification](verification.md).

## Incremental application builds

After application edits run

```sh
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

To update the boot image run

```sh
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

Dependency checks reuse successful hash-matched hardware and platform outputs. CMake/Ninja retains objects and dependencies. Header, option or tool changes can trigger wider rebuilds. The application cache at `build/fpga-flow/cache/vitis-app/<key>/` separates platform, tools, template and domain. Platform keys in `build/fpga-flow/cache/vitis-platform/<key>/` include XSA content, Vitis, FatFs setup and heap. Copying identical XSA files preserves reuse.

Each run copies ELF and logs into work/vitis-result/ and publishes work/artifacts/. Earlier deliveries remain intact. backend/app.json records units, linking, elapsed time and workspace. Keep caches during iteration. A missing cache requires a full initial build.

## Status and evidence

```sh
fpga-flow --project fpga-project.toml status --stage app
fpga-flow --project fpga-project.toml history --stage app
fpga-flow --project fpga-project.toml watch --run-id RUN_ID --follow
```

Locks and short indexes live outside the repository. Use commands, hashes and results from `build/fpga-flow/runs/<run-id>/run.json` for deployment.

## Menu fonts

480p uses Fusion Pixel 12 px and both 1080p modes use Fusion Pixel 24 px. The source and license are under `src/ps/app/src/third-party/fonts/fusion-pixel-font/`. Rebuilding Fusion Pixel requires fonttools and lv_font_conv.

720p doubles the 10 px [Fusion Pixel monospaced Simplified Chinese source](https://github.com/TakWolf/fusion-pixel-font/releases/tag/v2026.11.10) to 20 px. Its 34 px line box keeps the previous spacing. Characters absent from the 10 px set use the existing 24 px Fusion Pixel font. All sources and notices ship in the same directory. Use lv_font_conv 1.5.3 when regenerating. Normal builds use the checked-in C files offline.

```sh
python scripts/maintenance/fonts/gen_lvgl_fusion_font.py --font src/ps/app/src/third-party/fonts/fusion-pixel-font/fusion-pixel-10px-monospaced-zh_hans.ttf --size 20 --lv-font-name ps_ui_font_fusion_20 --output src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_20.c
python scripts/maintenance/fonts/gen_lvgl_fusion_font.py --size 24 --lv-font-name ps_ui_font_fusion_24 --output src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_24.c
```

Check mixed Chinese and Latin text, long titles and font selection after switching modes. Compare native-resolution captures with scaling disabled.

## Display names and file identity

Press Right in the library, select Game details and press A to check the original path, cartridge code, size, CRC and BIOS information. Use Up/Down for long paths and B to return. CRC is read at launch. Browsing does not checksum the ROM. Launch options and snapshot management identify the game by its list position and title. The slot number indicates the configured slot without implying that a valid snapshot exists.

Sorting uses the original filename without the final `.gba`. Only a recognized region followed by a size that matches the file length qualifies for separation, together with an optional language marker. A 5 MiB file named `Example v2(简)(US)(40Mb).gba` displays as `Example v2` with tags `(简)(US)(40Mb)`. Here 1 Mb means 131072 bytes. The tags describe the filename and cannot establish the actual language, region or revision.

Unknown suffixes, translation credits, revisions and parentheses within the title stay intact. Colliding short titles revert to the original stems with a list number. Long rows that may be abbreviated also show a number. Numbers are local to the current list. Refresh restores selection by full path when available. Launch, cartridge saves and snapshots never use a display name or list number as a path.
