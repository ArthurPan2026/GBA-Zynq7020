# Verification records

**English** · [简体中文](../zh-CN/verification.md) · [Home](../../README.md)

## v1.1.2 delivery, 2026-12-14

| Artifact | Run ID or digest |
|---|---|
| Hardware | `20261214T041717Z-18192d429a` |
| ELF | `20261214T051701Z-e66d28671e` |
| QSPI | `20261214T051928Z-417926fe3d` |
| BOOT.BIN SHA-256 | `592c2ed8da854de7f32bea890385863a23032cbd716b7848cf1301698e5a0e7b` |

The [release](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.2) reports 73 Python tests, 12 host C groups, WNS +0.515 ns and WHS +0.225 ns. Earlier hardware notes report TNS/THS zero, no DRC errors and a 1080p60 pulse-width exception (WPWS −0.320 ns, 9 failing endpoints). Programming completed after packaging. The in-progress value in delivery.json reflects packaging time. No readback or power-cycle confirmation. Save protection and controller handoff still need in-game board checks.

## FAT32 regression

Offline replay rejected a 128 KiB file with only one shared 32 KiB cluster. Its repaired, independent four-cluster chain passed and the emulator resumed play. Host tests covered shared, short and cyclic chains, FAT mirror divergence, read errors, wrong save lengths and failed backups. User media is excluded.

## v1.1.2 BIOS and input

The unmodified 16 KiB rebuild matched upstream byte for byte. Patched Windows and Ubuntu SHA-256 was `9818739dc418f64e0dc4835e56bb59701cf7d768bf182630b6031d0c398254ec`. Unicorn called the service directly for all 256 masks. Checks included five regions, reserved IWRAM, forced blank, affine defaults and registers, plus 15 other service samples. SWI 12h modeled aligned halfword writes. Peripheral effects are incomplete.

mGBA 0.9.3 ran 19 ROMs for 900 frames each with both BIOS versions and no saves. Start was held on frames 280–289 and A on 480–489. Nonuniform frames for V49J increased from 0 to 802 over frames 90–899. The other 18 matched at frame 899. Intermediate changes differed in some cases. This does not establish frame identity or completion.

Host tests covered residual menu input, new controls while holding confirm, taps, sticks, triggers, reloads, disconnects and Switch reports. On hardware check for skipped screens and successful presses after release.

## v1.1.1 audio and boot

Zybo Z7-20, 2026-12-14, Vivado/Vitis 2025.2.1. Hardware `20261213T234228Z-5901661cab`, app `20261214T005235Z-a3274fd311`. Four-mode WNS/WHS +0.515/+0.225 ns, TNS/THS zero, DRC errors zero. The combined 1080p60 exception count of 8 and single-mode count of 9 failing PW endpoints remain unreconciled.

| Test | Result |
|---|---|
| MechPlatoon, J5, 45% | No repeated left-channel pop heard during opening or combat |
| HDMI, stereo, 48 kHz, 16-bit capture scale | Left peak at 3–9 s fell from 3806 to 2. Music mean at 2–20 s changed from +433 to −1 |
| JTAG `20261214T010012Z-ba1ab9d4c8` | Menu, 48 kHz, 24 bits, zero underruns and monitor drops |
| QSPI `20261214T005414Z-42934c8742` | Offset 0 programmed, no readback or power cycle |

BOOT.BIN SHA-256 `b6c7f2c73227d5e95c4d05848587e4fff7ec2fc827a66d935029fb0c1ccd1819`. Listening used the same hardware before the version string update. Audio 0.2.0 RTL, constraints and driver matched the integration byte for byte. Packaging metadata, version and generation time differed. J5 distortion and dynamic range were not measured.

## Audio integration

On 2026-12-13 the same PL and PS pair ran MechPlatoon over JTAG. Board Smoke saw 0 to 0 misses in the first 3 s. Each 10 s window ended with a return to the menu and ROM unload.

| HDMI | Capture (fps) | Submit (fps) | Input (fps) | Missed / target | Floor (ppm) |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.20 | 59.80 | 57636 / 166585467 | 345 |
| 720p60 | 59.30 | 59.20 | 59.90 | 57583 / 166585825 | 345 |
| 1080p30 | 59.30 | 59.10 | 29.90 | 57623 / 166582313 | 345 |
| 1080p60 | 59.30 | 59.20 | 59.80 | 57540 / 166582365 | 345 |

Pass Board Smoke, four video_mode and runtime_health stdout.log files in order to the [audio checker](../../tests/board/check_audio_bridge.py). Eight epoch-2 snapshots showed frame and playback increments of 14492965 each. TX underruns, monitor drops, longest underrun and fault flags were zero. HDMI to I²S and back matched mute pins. UART cannot measure analog voltage, distortion or HDMI audio quality.

Post-route WNS/WHS +0.504/+0.243 ns, TNS/THS and DRC errors zero. Audio mailbox skew margins +3.760, +3.764 and +3.973 ns. HDMI FIFO Gray pointers produced two CDC-4 findings per mode, eight total. 1080p60 retained eight OSERDESE2 pulse-width violations.

| Artifact | SHA-256 |
|---|---|
| bitstream.bit | `a790219f96506794bece8e5e5312eacec2de63199dc0bc80c3b5d461fb939174` |
| hardware.xsa | `9dffc02b85192f9c06ba90956239d86b213fd113520b10f7cedfae361ff1eeea` |
| app.elf | `c9d6ef4ace290fe08d1b08d820ba4d64728cdabb9e61c48d4ad262f86b12373b` |

The corresponding FSBL, bitstream and ELF produced 9,511,344 bytes of BOOT.BIN, SHA-256 `b297ee3cfdd5086bdc32103baf13569015d6530f7d6b3a96fd4c670924a44131`. W25Q128JV offset 0 passed blank check and all 291 readback segments on 2026-12-13. JTAG boot was selected.

## Evidence by layer

Host logs cover EDID, mode selection, ROM progress, CMake and flow/QoR parsing. SymbiYosys and GHDL logs cover properties under tests/formal/rtl and tests/formal/gba_core. RTL benches cover core reference scenes, interfaces, scaling, routing and PCM timing. Implementation reports cover timing, skew, DRC and clocks. Bundles identify platform, FSBL, ELF and boot. Board-runtime logs cover UART, counters, HDMI, VDMA and audio. DirectShow or ALSA capture and operator observations cover dimensions, scan rate, pixels, sound, menu transitions and scrolling. For flash, distinguish programming, verification and power cycling.

Keep source or input hashes, tools, board, run ID and artifact digests under build/fpga-flow/. Historical sign-off required positive setup and hold margins, zero total negative slack, passing bus skew and zero DRC errors. See [current gates](build-and-test.md#implementation-criteria).

## Performance build, 2026-12-12

Zybo Z7-20, Vivado/Vitis 2025.2.1, 53a637e with local performance changes, FPGAFlow 6ad16e5 with UART extensions and EmbeddedVideoIP 1.1.2. See [machine-readable evidence](../evidence/verification-summary.json).

| Comparison | Before | After |
|---|---:|---:|
| MechPlatoon first heavy window, missed cycles | 188417 | 57516 |
| Ratio (ppm) | 1130 | 345 |
| Boktai cold start, missed cycles | 3928 | 0 |
| CPU Turbo | Off | Off |
| cycle_precalc | 4096 | 4096 |

Misses fell by about 69.5% in this 10 s diagnostic comparison. See [method](performance.md).

### Four modes

Each row is a separate 10 s measurement. Capture gaps use 10 ms sampling, submissions use task timestamps. Ratios use raw counts.

| Mode | Capture (fps) | Submit (fps) | Input (fps) | Missed / target | ppm | Peak run | Gaps (ms) | Run ID |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| 480p60 | 59.30 | 59.20 | 59.80 | 57467 / 166585516 | 344 | 9 | 20 / 30 | 20261212T100201Z-b7bb4d6b33 |
| 720p60 | 59.30 | 59.30 | 59.90 | 57519 / 166585751 | 345 | 9 | 20 / 30 | 20261212T100303Z-765bf5aa24 |
| 1080p30 | 59.30 | 59.10 | 30.00 | 57631 / 166670656 | 345 | 8 | 20 / 40 | 20261212T100409Z-f26107513d |
| 1080p60 | 59.20 | 59.30 | 59.90 | 57583 / 166582354 | 345 | 9 | 30 / 20 | 20261212T100520Z-5ba1f4a89e |

Board Smoke and Board Runtime passed. Additional per-mode checks returned to menu and tested one cold start plus three 10 s windows. Cold starts had zero misses. First windows recorded 345 ppm and subsequent windows zero. One auxiliary query timed out and was excluded before reload. A measurement spanning exit was invalidated.

### Games and input

MechPlatoon, Boktai, Elevator Action, Light Platinum, The Minish Cap and Golden Sun each ran a 3 s cold start and three 10 s windows. All cold starts had zero misses. Only the first MechPlatoon window had misses (57392 / 166670256, 344 ppm). Capture and submission ranged from 59.30 to 59.40 fps with maximum gaps of 20 and 30 ms. HDMI, VDMA, DMA and PCM showed no errors or overflow before exit. Slot selection, loading, directional controls and scene transitions used an earlier diagnostic ELF (691ce811) on the same hardware.

### Implementation

| Metric | Previous 20261211T103712Z-c88b3faaff | v1.1.0 20261212T065936Z-c4653a6a64 |
|---|---:|---:|
| LUT | 33682 | 33885 |
| FF | 33003 | 33712 |
| BRAM | 132 / 140 | 132 / 140 |
| WNS / WHS (ns) | 0.589 / 0.233 | 0.522 / 0.204 |
| TNS / THS (ns) | 0 / 0 | 0 / 0 |
| DRC errors | 0 | 0 |
| CDC-4 / CDC-6 | 8 / 8 | 8 / 8 |
| CDC-15 | 2456 | 2668 |

Bus skew passed. CDC-15 increased by 212. Eight experimental 1080p60 OSERDESE2 exceptions remain. Host 12, PS CBMC 22, performance assertions 9 and board scripts 8 passed. Project, smoke, top, memory, CPU and system RTL passed with some cache reuse. AXI-Lite and DDR arbitration had local safety and cover checks. Directed simulation and induction covered the performance window. No whole-SoC equivalence claim.

Hardware `20261212T065936Z-c4653a6a64` and application `20261212T095944Z-fffb5792d5` produced these measurements. The later About-page ELF `20261212T103702Z-671abd5908` passed JTAG page entry and return only. ROM cold start means loading from the menu.

## v1.1.0 QSPI

On 2026-12-12 the hardware above, platform `20261212T074917Z-91560e7bf8` and About application produced [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.0/BOOT.BIN), 9,496,752 bytes, SHA-256 `ad636b09ffaa3025bef8e218f1b585ab6334b0a5452fa4529aced9ee36c8ac6e`. Offset 0 with `-blank_check -verify` passed. The operator confirmed QSPI boot after power cycling.

## v1.0.1 QSPI

On 2026-12-11 Vitis 2025.2.1 program_flash ran deploy_qspi_release `20261211T131542Z-e288a8d99b` for [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.0.1/BOOT.BIN) at commit `31c379e062f813d57aa2c7dfce758a9cde3e121f`, SHA-256 `90fd329bf15bf068f513f903048525b96d23db848a856f02ae08f606d009c747`. Device w25q128jv-qspi-x4-single offset 0 passed blank check and full readback. Power-cycle boot remained unverified.
