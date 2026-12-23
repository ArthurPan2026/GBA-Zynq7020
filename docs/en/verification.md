# Verification records

**English** · [简体中文](../zh-CN/verification.md) · [Home](../../README.md)

## v2.0.1 · Zybo Z7-20

JTAG checks covered the menus at 480p60, 720p60 and 1080p60. Serial telemetry confirmed independent levels, mute flags and shortcut selection. With 19 games, favorites went from zero to one and back to zero via launch options. Returning to All games worked. Analog loudness and favorite persistence across power cycles were not measured.

The v2.0.0 bitstream retains the timing limitations below. Prefer 720p60. The image is 9,269,296 bytes. QSPI programming uses a pre-write blank check without post-write verification. No cold boot was recorded.

| Artifact | Build run | SHA-256 |
|---|---|---|
| bitstream.bit | `20261223T034809Z-2518d299c5` | `dfc45237ccb3b06f3065bc9701f72076fa35b634bbb1d73d5a75744585819b42` |
| app.elf | `20261223T095521Z-47267d092f` | `2089afe461da1da5a9a859b728ea027fda6ee5576d9a754f3a56c5c5b8a8f205` |
| BOOT.BIN | `20261223T100401Z-1c9c76848d` | `8b856e6baa7cec5e5ab26c543983ea034a791b2778247b246bdd4305e3ad62b2` |

## v2.0.0 · Zybo Z7-20

Zybo Z7-20 JTAG checks covered four display modes and pause recovery. Inserting an exFAT card exposed 39 games. Manual slot restore, exit snapshot write and resume succeeded. The same ROM loaded distinct P2 and P1 EEPROM files. A snapshot converted offline restored on hardware. The firmware has no legacy importer.

All 104 host tests passed. The prepared FAT32 card passed file hashes and the firmware filesystem checker. QSPI programming reported success for 9,263,856 bytes without readback. The user confirmed acceptance. Separate SD and QSPI cold boot traces were not captured. The index holds up to 10,000 entries. The physical scan covered 39.

Post-route WNS +0.503 ns and WHS +0.237 ns. The project reported 8 pulse-width violations and the separate 1080p60 scenario reported 9, both with worst slack −0.320 ns. Prefer 720p60.

| Artifact | FPGAFlow | SHA-256 |
|---|---|---|
| bitstream.bit | `20261223T034809Z-2518d299c5` | `dfc45237ccb3b06f3065bc9701f72076fa35b634bbb1d73d5a75744585819b42` |
| app.elf | `20261223T052724Z-d5913b20f8` | `ec33ea02a785512e6aa686672da8f4f82a0cf1a04c59777b399065283a47c538` |
| BOOT.BIN | `20261223T055913Z-1d204648fe` | `7e393d869c733a258df286153929b3a4a5fa173920853fe55d0cae87bb29cb94` |

## v1.1.15 Dual audio and HDMI indicators

The application and bitstream ran over JTAG. QSPI cold boot is unverified. Eight serializer clock endpoints have −0.320 ns minimum period slack at 1080p60. Use 720p60 for timing margin.

| Artifact | FPGAFlow | SHA-256 |
|---|---|---|
| bitstream.bit | `20261223T010238Z-385a98bbb9` | `df220403711e913b1dfe32bb68322a1b2e5d33c02d072ed409ebedd1e07954da` |
| app.elf | `20261223T020607Z-92849f8093` | `ea2d86c05a3d234f54c255cb4c0814737340f1270f3a8eaeafea30b9951c5f78` |
| BOOT.BIN | `20261223T030335Z-d3f7aba649` | `4d39678b9465a9007e412b192c30af80df5acd8ff1dc7b63d48e31f026142d60` |

The Zybo Z7-20 ran a temporary JTAG image with EAIP 1.2.0 and EVIP 3.0.0. No flash write. The original HDMI-only preference and both levels were restored.

- HDMI indicators, application run `20261223T020607Z-92849f8093`. With the same bitstream, one physical unplug/replug at 1080p60 in the menu (Classic, 25%, HDMI only) was confirmed visually and through UART. Sink generations advanced from 1 to 2 to 3. The bar contracted, expanded and returned to idle. After recovery, frame errors, HDMI audio underflow, overflow and PHY errors were zero. Host tests covered delayed frames, rapid reconnection, timer wrap, failure and progress priorities. No physical fault injection or acoustic measurement.
- FPGAFlow hardware run `20261223T010238Z-385a98bbb9` reused synthesis after correcting timing constraints and replicating the save-state reset driver. Final setup and hold slack were +0.504 ns and +0.246 ns. TNS and THS were zero. The additional Tcl check covered 32 payload bits and three event inputs. The packaged XDC still reports unsupported control statements.
- XSim covered isolated sink stalls and reset. Induction proved output stability and independence. Host tests covered all nine route combinations and legacy settings.
- The receiver reported two-channel 48 kHz, 24-bit LPCM. The external reference stayed selected across 480p60, 720p60, 1080p30 and 1080p60. With game audio at 480p60, Y + Down changed J5 from 60% to 55%. HDMI stayed at Q15 8192. The menu tests exercised 480p, 720p and 1080p.
- During a physical disconnect and reconnect at 1080p60, HDMI audio went active → inactive → active. Headphone playback advanced without an underrun. A second JTAG boot restored the dual-mode key preference.

These are transmitter and codec counters. HDMI sample-by-sample capture, analog fidelity, absolute synchronization and TV listening remain separate. The splitter has no independent hardware loss counters.

## v1.1.14 HDMI regression

Same Zybo Z7-20, C1-1 capture device, SD settings and v1.1.9 PL bitstream. Use a saved 640×480 preference. After JTAG startup, inspect `hdmi diag` twice and capture the menu **before** any mode command. A mode switch can hide the original fault.

| JTAG application | Observation |
|---|---|
| v1.1.13 | HPD and EDID valid, TX disabled, no link commit, frame count 0 → 0, black capture |
| First fix | Startup worked. After unplug and reconnect, only changed widgets appeared. Frame errors 0x3 indicated wrong line length and frame height. |
| v1.1.14 | Startup 376 → 472 frames. Physical unplug and reconnect 1 → 0 → 1 on HPD. After reconnect 2372 → 2468 frames with a complete menu, zero frame errors. |

Repeat 480p60, switch to 720p60 and back. All three checks reported enabled TX and zero frame errors. In the following 3 s menu window EVIP received 59.67 frames/s with no DMA errors. The UI deadline counter rose from 0 to 3 across hotplug and to 7 across mode changes, then stayed at 7. Check the captured image as well as counters. No error flags were cleared to pass the test.

The host regression includes disabled VGA and mismatched protocol cases. The board runtime check rejects zero frames, disabled TX and missing commits. The frame boundary test covered 150,003 phases. The application was tested over JTAG. The same BOOT.BIN was programmed at offset 0 on a W25Q128JV. Erase, blank check and programming succeeded. No post-write verification or cold boot was performed.

- PL `20261222T002945Z-0ae95598af` · SHA-256 `e062631fa7ee7671b73a3d9168245d9fbbc34e513ce31ffd96415cee46a408f8`
- PS `build/v1114/rc2/backend/app.json` · `build/v1114/rc2/backend/boot.json`
- QSPI `build/v1114/rc2/qspi-20261222-184711.log`
- app.elf SHA-256 `cfafd0dee506a9310cf7afd777e0ae8baf18d8476685604e3114d69cabd46393`
- BOOT.BIN (9,184,944 bytes) SHA-256 `e23b1aff912524c8c29bf6aba864367413ac0bbea7b262fa9938c9b2a1589e87`

## v1.1.13 release verification

JTAG used the application and bitstream below on a Zybo Z7-20. At 1080p60 all 18 serial launches presented frames and matched the instrumented v1.1.12 baseline on CRC32 and cartridge probes. Yoshi’s Island also launched and exited via the library. The 16 host checks and 10 targeted tests passed. See [library, ROM and RTC measurements](performance.md).

The same 9,184,368-byte BOOT.BIN was programmed to W25Q128JV at offset 0. Erase, blank check and programming succeeded. No post-write readback or power-cycle test was performed. The v1.1.9 bitstream and routed results carry forward, including nine serializer pulse-width exceptions at 1080p60, worst −0.320 ns. Application and boot records use local build paths.

| Artifact | Run or build record | SHA-256 |
|---|---|---|
| bitstream.bit | 20261222T002945Z-0ae95598af | `e062631fa7ee7671b73a3d9168245d9fbbc34e513ce31ffd96415cee46a408f8` |
| app.elf | build/v1113/final/backend/app.json | `d2fc16854fdab37c156b67bcf309e6f03cd9a2a41cb91219428f588bd1b188a0` |
| BOOT.BIN | build/v1113/final/backend/boot.json | `ff401a54467cfb0cfa4c455f17b6801d37f8b7107f91667a3c1b40c52ce87114` |

## v1.1.9 release verification

A fresh FILE A reached the first Chinese dialogue. All 38,400 native pixels matched the offline reference at RGB5 precision. HDMI frame errors, DMA errors and audio underruns were zero. The four-mode rates are historical. The resource chart compares v1.1.8 and v1.1.9 after routing.

JTAG testing used the same bitstream and the application before its version bump. The release application and boot image were rebuilt. Flash programming and cold boot of this image remain unverified. At 1080p60 there are nine serializer pulse-width exceptions, worst −0.320 ns.

WNS +0.508 ns · WHS +0.234 ns · TNS/THS 0 · BOOT.BIN 9,610,352 B

| Artifact | Run | SHA-256 |
|---|---|---|
| bitstream.bit | 20261222T002945Z-0ae95598af | `e062631fa7ee7671b73a3d9168245d9fbbc34e513ce31ffd96415cee46a408f8` |
| app.elf | 20261222T025122Z-9dead72971 | `c46fc998e2d83667ac34828765ab38d4f709a526ba6acb582cf145d0475ec0f8` |
| BOOT.BIN | 20261222T025147Z-b32a8d5b86 | `8b0209c3a813d2b93bd75877e889742f1e6b4051ea22c0b6092a70f0037dfd32` |

## v1.1.8 release verification

[BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.8/BOOT.BIN) contains 9,607,664 bytes. SHA-256 is `584d3ad9d2c91b8b0304adbd617c11428d9e61043164a5a7a0af079f6bd42ed0`. Application run `20261218T101304Z-9748d1fc11` and boot run `20261218T101321Z-1d307d03f1` reuse the v1.1.7 bitstream and FSBL.

### Launch and save behavior

JTAG deployment `20261218T101342Z-4fcee92c2d` and runtime check `20261218T101418Z-73df67a71a` passed. Host checks passed 94 Python tests and 14 C regression groups. The board tests used controller reports injected over UART with MechPlatoon.

| Action | Observed result |
|---|---|
| Press A with auto-resume off and both an exit snapshot and a checkpoint present | Fresh start with `checkpoint_restore=skipped` |
| Restore a checkpoint, verify slot 2, cancel deletion and load the slot | Both restores succeeded |
| Confirm no exit snapshot exists, enable auto-resume, exit normally and relaunch | Wrote and restored `exit.ss`. Disabled auto-resume and removed only the test exit snapshot |

To reproduce the library test, disconnect USB controllers, disable auto-resume and rewind, and run `python3.15 -m tests.board.library_launch /dev/ttyUSB1` from the library with a test card containing a checkpoint and slot 2. The auto-resume write test ran separately. Early runs saw two UART timeouts on exit. The suite passed after shortening injected reports and adjusting release timing. The UART driver is unchanged.

### QSPI and display

Run `20261218T102207Z-0a250c1ca3` erased, blank-checked and programmed the W25Q128JV at offset 0. All 293 full 32,768-byte blocks and the final 6,640 bytes matched on readback. Power-cycle boot remains untested.

The following **v1.1.7** display baseline links to measurements in the next section. Frame rates were not retested for v1.1.8. The nine minimum-period violations at 1080p60 remain. Use 720p60 for timing margin.

| Mode | Measured version | Run |
|---|---|---|
| 480p60 | v1.1.7 | 20261218T085744Z-70784ebcd7 |
| 720p60 | v1.1.7 | 20261218T085831Z-d7ce5b83ae |
| 1080p30 | v1.1.7 | 20261218T085919Z-4992238bcf |
| 1080p60 | v1.1.7 | 20261218T090007Z-2d487be265 |

## v1.1.7 release verification

[BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.7/BOOT.BIN) contains 9,597,616 bytes. SHA-256 is `034fe22a39e24f56beb20501edb417850405ed983ab399ae651056e0ac7d3d96`. Hardware run `20261218T073259Z-b2cbb4ef9a` integrates EmbeddedAudioIP 1.0.1 revision 3. Final application and boot runs were `20261218T085521Z-11987d22b0` and `20261218T085538Z-e45ad28893`.

QSPI run `20261218T091556Z-8418e29619` detected a 16 MiB W25Q128JV. Erase, blank check and programming at offset 0 passed. All 292 full 32,768-byte blocks and the final 29,360 bytes matched on readback. Runtime check `20261218T092450Z-4d42d7c312` passed after reloading via JTAG. QSPI boot after power loss remains untested.

| Mode | Capture fps | Submit fps | Input fps | Missed / target cycles | ppm | Run |
|---|---:|---:|---:|---:|---:|---|
| 480p60 | 59.30 | 59.30 | 59.90 | 33049 / 166670265 | 198 | 20261218T085744Z-70784ebcd7 |
| 720p60 | 59.40 | 59.30 | 60.00 | 33064 / 166670266 | 198 | 20261218T085831Z-d7ce5b83ae |
| 1080p30 | 59.30 | 59.30 | 30.00 | 32839 / 166670260 | 197 | 20261218T085919Z-4992238bcf |
| 1080p60 | 59.40 | 59.30 | 60.00 | 33031 / 166670276 | 198 | 20261218T090007Z-2d487be265 |

Each 10 s window followed a separate MechPlatoon launch with `rom fresh`. See [raw counters](../evidence/verification-summary.json).

![Routed resource comparison](../architecture/resource-v117.svg)

With Vivado 2025.2.1, the final implementation used 35,330 LUTs (+426), 38,394 registers (+99) and 12,812 occupied slices (−66). BRAM, DSP, PLL and MMCM counts stayed at 121.5, 31, 3 and 1. The LUT increase exceeds the initial estimate of 250. Slice occupancy remains high at 96.33%.

All four static display scenarios used the same routed checkpoint. Each reported +0.500 ns WNS, +0.227 ns WHS and zero TNS and THS. The combined report had zero DRC errors. Setup slack reached the project threshold exactly. The 480p60, 720p60 and 1080p30 scenarios had no pulse-width violations. At 1080p60, the combined report lists eight OSERDESE2 minimum period violations (−0.320 ns). The static scenario also includes the TMDS BUFIO input (−0.319 ns). The v1.1.5 static report also counts nine failing endpoints. Select 720p60 or 1080p30 to avoid this limitation.

94 Python tests, 14 host checks and six targeted XSim tests passed. The managed CLEAN=1 test compared 1,568 consumed monitor frames with the original stereo stream. In a separate diagnostic design, three power cycles with J5 connected to J7 showed a maximum silent step of 0.0341% FS over 3,180 writes. At 250 Hz, toggling between 95% and 100% produced median 3 kHz high-pass peaks at or below −73.83 dBFS. Withholding input for 23 frames could already cause a fast fade before an underrun flag. These measurements exclude power-switch transients and real headphone loads.

### Headphones, menu and gameplay

- XInput injection exercised LVGL taps, holds, mute and both volume limits. The two outputs retained 48% and 60% after reload. This input test used no physical controller.
- 16 menu and 24 game rounds covered 180 snapshots. A separate sweep checked gain and faults after 206 writes. Recovery checks followed three save/load cycles and three rewind trials.
- Over about 300 s, total and played counters both advanced by 14,398,883 with no underruns, monitor drops, PCM overflows or rail counts. The separate [IP waveforms and comparisons](https://github.com/ArthurPan2026/EmbeddedAudioIP/blob/v1.0.1/docs/validation.md) used dedicated loopback firmware.

### Fresh start and checkpoint resume

The first two smoke runs loaded an automatic checkpoint and reported three missed emulated cycles at entry. Three controlled trials of a core restart followed by a slot load gave 0 then 3 each time. The counter measures the GBA CPU schedule. Audio has its own counters. A normal launch may resume a scene that differs from the game intro.

The board smoke, gameplay start and display mode suites now request `rom fresh` and check the explicit skip acknowledgement. The original start criteria remain unchanged. The final smoke run `20261218T085658Z-d5f5bb3eb4` passed with zero cumulative missed cycles through the first three seconds and 198 ppm in the next ten seconds. In four separate fresh 10 s display trials, misses were 198, 198, 197 and 198 ppm at 480p60, 720p60, 1080p30 and 1080p60 respectively. The acceptance limit is strictly below 600 ppm. External USB capture detected stereo HDMI audio in every mode. The capture driver supplied 44.1 kHz 16-bit PCM, so this check establishes signal presence only.

On a card with a valid MechPlatoon checkpoint, run `python3.15 -m tests.board.audio_resume /dev/ttyUSB1` from the library with I²S enabled. It checks invalid arguments and confirms actual auto-restore, continuous audio frame counts and no additional missed cycles over ten seconds. The measured counter remained at 3. The three initial cycles remain visible. No checkpoint was deleted or performance counter cleared by the test.

## v1.1.5 audio and storage

[BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.5/BOOT.BIN) is 9,620,336 bytes with SHA-256 `d96ed2c18012799a136efb42c242ddb3cf7220b22b6bbe890caeaa6dcdf9a455`. QSPI release run `20261218T053916Z-d5eb87d9dc` used the image from boot run `20261218T050726Z-66a9ad828e`. Vitis 2025.2.1 reported successful erase, blank check, programming and readback verification at offset 0 on the W25Q128JV. Runtime tests used JTAG.

Both columns use the post-route `hold_util_after.rpt` for Zybo Z7-20 in Vivado 2025.2.1. Run IDs are `20261217T194531Z-cb71986ed6` and `20261218T045106Z-c88c375723` respectively. The two LUT subcategories sum to the total. The memory percentage uses the 17,400 memory-capable LUTs as denominator.

![Post-route utilization and counts. BRAM falls from 132 to 121.5 tiles while slice occupancy rises to 96.83%.](../architecture/resource-v115.svg)

| | v1.1.4 | v1.1.5 | Δ | v1.1.5 % |
|---|---:|---:|---:|---:|
| BRAM (36 Kb) | 132 | 121.5 | −10.5 | 86.79 |
| LUT | 36,803 | 34,904 | −1,899 | 65.61 |
| LUT as Logic | 33,811 | 33,953 | +142 | 63.82 |
| LUT as Memory | 2,992 | 951 | −2,041 | 5.47 |
| FF | 37,621 | 38,295 | +674 | 35.99 |
| DSP | 27 | 31 | +4 | 14.09 |
| Slice | 12,810 | 12,878 | +68 | 96.83 |

Frame history retains 38,400 × 15 useful bits in a 32,768-word bank plus three 2,048-word banks, leaving 512 words unused. This reduces the history from 30 to 18 BRAM tiles. The cheat table and FIFO free four more. Netlist comparison shows 2, 2 and 1.5 additional tiles for cartridge cache, save registers and video FIFOs respectively. The final design uses 111 RAMB36 and 21 RAMB18 primitives. With 96.83% of slices occupied, the design retains block RAM for video line buffers. Spare LUTs and registers can be distributed across occupied slices.

All four static clock scenarios have WNS +0.519 ns and WHS +0.206 ns, with zero TNS, THS and DRC errors. Eight OSERDESE2 minimum-period violations remain at 1080p60, with worst slack −0.320 ns. Select 720p60 or 1080p30 to avoid this exception.

### Board and iteration checks

- Temporary Zybo Z7-20 JTAG run `20261218T050750Z-4bf03f4718` passed MechPlatoon launch, input, return to menu, four display modes and runtime checks. The table uses separate ten-second windows after loading.
- Across eight snapshots from smoke, four modes and final runtime checks, frame and playback counters each advanced by 24,000,057 in epoch 2. Underruns, maximum gap, monitor drops and PCM overflow stayed at zero.
- `tests/board/audio_guard_stress.py` checked 82 snapshots in 16 menu cycles. With I²S selected before gameplay, `--game` checked 98 snapshots in 24 cycles, including 93 with nonzero data in both channels. Tests covered mute, DAC swap, rejection of 44.1 kHz, restoring 48 kHz, menu routing and rejecting route changes during play. Digital rail count stayed at zero. The launch suite requires HDMI audio. It initially failed with I²S muted and passed after restoring HDMI in the menu.
- No J7 analog capture or power-cycle test was performed. Digital counters cannot rule out analog transients.
- 94 Python tests, 14 host C groups and 14 regular XSim benches passed in addition to the five targeted tests below. Run `20261218T050708Z-58ea4e6e38` reused 64 verified hardware outputs. The backend took 4.35 seconds including preflight, without Vivado implementation. BOOT.BIN, bitstream and ELF hashes matched the first successful build.

| Mode | Capture fps | PS submit fps | Video input fps | Missed / target cycles | Ratio ppm | Run ID |
|---|---:|---:|---:|---:|---:|---|
| 480p60 | 59.40 | 59.30 | 59.90 | 32828 / 166670239 | 196 | 20261218T051401Z-fc15e082bf |
| 720p60 | 59.30 | 59.30 | 60.00 | 32919 / 166670295 | 197 | 20261218T051438Z-e529ab00d3 |
| 1080p30 | 59.30 | 59.40 | 30.00 | 33040 / 166670295 | 198 | 20261218T051516Z-5c31e18b3e |
| 1080p60 | 59.30 | 59.30 | 60.00 | 32889 / 166670272 | 197 | 20261218T051553Z-97d04f3666 |

With Vivado 2025.2.1 on PATH, run `python3 tests/rtl/run_gba_balance.py`. Five XSim tests passed, covering one million history and FIFO cycles, single-clock transitions, opposite full-scale inputs, backpressure and overflow, 15 forced monitor drops and 1,700 frames with reconstruction and TX protection active. The external reference clock model does not verify the board PLL or analog distortion.

## v1.1.4 compatibility and save checks, 2026-12-18

Two temporary JTAG configurations used the Zybo Z7-20 and the built-in BIOS. Hardware run `20261217T194531Z-cb71986ed6` and application run `20261217T214904Z-df93bfc2b0` produced the tested pair. Post-route WNS was +0.507 ns and WHS was +0.205 ns with zero TNS and THS. Eight OSERDESE2 minimum-period violations remain at 1080p60, with worst slack of −0.320 ns. Power-cycle boot was outside this test.

- All 20 targeted images advanced beyond the title after input. Four additional runs exercised alternate input, saving and continuing on one Flash cartridge. The 24 ten-second runtime windows and 20 three-second startup windows recorded no additional missed cycles, DMA errors or faults. All four video modes ran the same level. Full playthroughs and physical sensors remain untested.
- Nine full-record CRC32 checks covered mixed-order access to four slots and a reload after restart. All 64 rewind payloads changed and 74 boundary words stayed intact. With automatic rewind enabled, 12 s and 30 s windows added no missed cycles. Maximum submission gaps were 80 ms and 70 ms respectively. Repeated manual saves still pause execution briefly.
- Of 505 distinct images, one was truncated and 504 ran in the board approximation. Four special cartridges showed different out-of-range reads and await hardware testing. See the [replay tools](../../tests/compat/README.md).

### Release image and four-mode checks

[BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.4/BOOT.BIN) is 9,554,352 bytes with SHA-256 `905573a6e3df2c80a7ccd6f6ccd10f097c382c526d80e6415282d0cb34b6de7d`. Boot run `20261217T215100Z-c0dfbc2852` supplied QSPI job `20261218T000619Z-4f73a08ec8`. Programming at offset zero succeeded without readback or a power cycle. Each row covers 10 seconds of the first level in Q420 within one JTAG session. The capture card confirmed visible progress. Rates come from board counters.

| Mode | Capture fps | PS submit fps | Input Hz | Missed / target cycles | ppm | JTAG session |
|---|---:|---:|---:|---:|---:|---|
| 480p60 | 59.30 | 59.30 | 59.90 | 0 / 166533605 | 0 | 20261217T215617Z-fcfaefd6ca |
| 720p60 | 59.30 | 59.30 | 59.90 | 0 / 166532906 | 0 | 20261217T215617Z-fcfaefd6ca |
| 1080p30 | 59.30 | 59.30 | 30.00 | 0 / 166533345 | 0 | 20261217T215617Z-fcfaefd6ca |
| 1080p60 | 59.40 | 59.40 | 60.00 | 0 / 166807031 | 0 | 20261217T215617Z-fcfaefd6ca |

## v1.1.3 release image, 2026-12-17

This build uses the hardware and platform identified below. The final application ran over JTAG. Menu and runtime checks completed 12 UART transactions with zero device errors. Physical controller testing used an 8BitDo 2DC8:310B. See [controller coverage](input.md) for the scope of other protocols.

Two volume indications each covered 59 frames. A three-second window overlapping the meter recorded 59.33 PS submissions and 60.00 video input frames per second. A separate ten-second window measured 59.30 and 59.90 respectively. Neither window added missing cycles or DMA errors. Regression passed 81 Python tests, 13 host C groups and two Icarus Verilog benches.

The image was programmed to QSPI at offset zero without readback or a power-cycle test. The integration records below refer to earlier application and boot image hashes.

```text
7edaaa91960afd0fb93b9139c91ed9285f6977d15271058250728829def827b8  app.elf
3fa3554393f0d5e1e790fb3d7b7c1e45ae7cb2cae6e3bfba4db04e8e856c5a66  BOOT.BIN
```
## v1.1.3 integration, 2026-12-17

### Returning to the menu

On an earlier build, successful UART commands concealed one output frame timeout and one UI restoration error. A retry recovered the menu. The earlier log lacked a pre-stop snapshot, so the exact trigger remains uncertain.

The scaler may still be transmitting the bottom border after the source frame ends. Arming a one-frame stop during this interval can allow two output completions before the next read, leaving the toggle unchanged. The scaled path now waits for a new output boundary, then samples the baseline and arms the stop in one critical section. Alignment and halt share the original 100 ms deadline. The sink must finish the final frame and the path must read empty twice. Revalidate this timing assumption if the scheduler, output clocks or scaling change.

The host test `tests/host/test_frame_close.py` compiles the production stop functions. Of 150,003 phase and tail combinations, 10,200 timed out with alignment bypassed. With alignment enabled, both normal and delayed wakeups passed. Missing boundaries, lost interrupts, missing final lines, blocked drain and failure to halt each produced the expected timeout. These counts do not estimate field failure rates.

### Board results

The Zybo Z7-20 ran over JTAG with a C1-1 USB3 capture device. Automatic mode selected VIC 16. The 38 UART sessions included a 33-step smoke test and 14 dedicated returns to the menu. All 631 transactions completed. None of the 1,591 asynchronous events reported ERROR or FATAL. All 34 stops showed one interrupt increment, a halted channel, a changed completion bit and an empty path. Of these, 15 used scaling. Run this check from the project root.

```sh
python3 tests/board/check_uart_evidence.py --check-frames build/v113/frame-close/live-*
```

Each mode was measured for ten seconds. All 51 copy-window records showed zero exceptions. Outside those windows, buffer guards skipped three copies during game changes and two while the producer was writing.

| Output | Capture fps | PS submit fps | Video input fps | Missed cycles ppm |
|---|---:|---:|---:|---:|
| 480p60 | 59.40 | 59.30 | 60.00 | 345 |
| 720p60 | 59.30 | 59.30 | 60.00 | 344 |
| 1080p30 | 59.30 | 59.30 | 30.00 | 344 |
| 1080p60 | 59.30 | 59.30 | 60.00 | 344 |

Windows 11 recorded 725 frames over approximately 12 seconds of gameplay at 1920×1080, 60 fps, YUY2. Stereo 48 kHz, 16-bit capture peaked at −14.28 dBFS. Neither the 0.4 s black interval detector nor the 1 s freeze detector triggered in this window. A separate startup sample included black and still intervals. Capture format does not establish HDMI link bit depth.

Transaction IDs separate replies from asynchronous events. All 64 length probes and four invalid-input checks passed. LED readback accumulated 0x3FF over three sweeps in the order LD3 through LD0, LD6 and LD5. Brightness returned to 25%. Readback alone cannot verify visual appearance.

### Build scope

The application and boot image were rebuilt against hash-verified hardware `20261217T075207Z-da83d36553` and platform `20261217T080547Z-9840cd8c33`. Routed WNS was +0.524 ns and WHS +0.240 ns, with zero TNS and THS. All four clock scenarios, CDC and bus skew checks passed. Eight OSERDESE2 endpoints retain a minimum-period exception at 1080p60 with worst slack −0.320 ns. CLKINSEL inversion changed from 0 after synthesis to 1 after routing. Resolve the actual master clock at each stage.

```text
46a2226f95d2f18bae15bc084b545497c0230b59701470620e095a855401e6b0  app.elf
ed06bc227d6c2c7a2fdb73f45fa3642356edfa20c4dc16d37e9b54f5d4172d80  BOOT.BIN
```

These independent FPGAFlow provider runs did not refresh the full hardware build or release gates. Cold boot, save readback, endurance and subjective viewing and listening remain open.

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
