# Performance measurement

**English** · [简体中文](../zh-CN/performance.md) · [Home](../../README.md)

## Library and storage in v1.1.13

Zybo Z7-20, 1080p60, 39 games. Instrumented v1.1.12 and v1.1.13 used the same bitstream and SD card. Three measurements from serial X injection to receipt of the scan completion log were 993.5, 992.1, 1086.7 ms and 144.9, 132.0, 115.1 ms respectively. This includes the visible preview and excludes final screen refresh.

Refresh rescans the directory and restores selection by path. Other headers are read on first selection, at most once per entry per scan. Press X after replacement or a failed preview. Previews do not determine launch or save identity.

Both builds presented frames on 18 serial launches with identical CRC32 and cartridge probe results per pair. `[SDMODE]` showed four-bit high-speed mode with a divider corresponding to 50 MHz, 64 sectors of 512 bytes per cluster, and TRIM disabled. Application reads remain at 128 KiB.

Each build had 17 game switches. Combined median RTC time in `[ROMEXIT]` fell from 160 to 140 ms, with maxima of 1230 and 1210 ms. Only the redundant cleanup of three files already confirmed absent by the same storage owner is skipped. Temporary file sync, ready marker, backup, replacement and recovery remain in place.

For successful RTC transactions taking at least 120 ms, `[RTCIO]` logs phase times in microseconds. One global RTC update took about 1150 ms, including 334 ms for marker sync and close, 209 ms for backup, 237 ms for publication and 327 ms for marker removal. These intervals include scheduling. The underlying device cause remains unknown and occasional long waits remain.

## ROM loading in v1.1.12

The board, bitstream, SD card, 1080p60 mode, internal BIOS and five-game sequence match the next section. Compare the archived v1.1.11 serial log with three passes on v1.1.12. Median runtime load times exclude first-frame wait. All 15 launches presented frames and matched baseline CRC32, save signatures and ROM probes.

| MiB | v1.1.11 (ms) | v1.1.12 (ms) | Δ (ms) | v1.1.12 callback (ms) |
|---:|---:|---:|---:|---:|
| 4 | 780 | 730 | −50 | 62 |
| 5 | 880 | 810 | −70 | 81 |
| 8 | 1180 | 1090 | −90 | 106 |
| 16 | 1950 | 1750 | −200 | 235 |
| 32 | 3490 | 3060 | −430 | 460 |

Slicing-by-8 CRC32 uses 8 KiB of read-only tables, up from 1 KiB. A word filter locates possible signature endings before exact matching. For 32 MiB, median SD read time rose from 2198 to 2258 ms while callback time fell from 949 to 460 ms.

A test image rotated through 64, 128, 256 and 512 KiB reads, three loads per size and title. Median file times were 806, 811, 811 and 795 ms for 8 MiB and 2834, 2787, 2788 and 2735 ms for 32 MiB. The 512 KiB gain was under 2% with less frequent progress updates. Keep 128 KiB. FatFs splits reads at cluster boundaries.

One simulated A-button launch per title from an idle library took 620 ms for 5 MiB and 2960 ms for 32 MiB. First-frame logs followed about 220 ms later. Game switches also include prior game cleanup. `[ROMEXIT]` measures save flush, game RTC and global RTC in 10 ms ticks. RTC operations typically took 150–160 ms combined. One 32 MiB game exit took 1160 and 70 ms respectively. The specific filesystem operation is unresolved. Sync and recovery behavior remains unchanged.

## ROM loading in v1.1.11

Both builds ran on a Zybo Z7-20 at 1080p60 with the same bitstream, SD card, internal BIOS and 128 KiB reads. The baseline used an instrumented v1.1.10 development build. Each build ran three passes of fresh launches via serial `rom index` in the order below. The indices are local to this library. Times are medians.

| MiB | index | CRC32 | v1.1.10 (ms) | v1.1.11 (ms) | × |
|---:|---:|---|---:|---:|---:|
| 4 | 35 | BCDB7875 | 1580 | 780 | 2.03 |
| 5 | 36 | E81C3CE5 | 1850 | 880 | 2.10 |
| 8 | 26 | 22EFD2B9 | 2900 | 1180 | 2.46 |
| 16 | 34 | BA222877 | 5170 | 1950 | 2.65 |
| 32 | 32 | 99538D0F | 8930 | 3490 | 2.56 |

`[ROMPERF]` reports microseconds. The total runs from runtime task entry through post-launch feature setup. The cumulative release time ends at core reset release. Neither includes queueing, first-frame wait or the game's intro. All 30 launches presented a frame. Each pair matched on CRC32, signature offsets and ROM probe output.

The file interval includes read, cache and callback. The new callback scans for four signatures and updates CRC32. The id step binds the result. For the 32 MiB sample, median callback time fell from 4240 to 949 ms and id from 2282 ms to about 5 µs. Read time changed from 2070 to 2198 ms. CPU savings account for the improvement. The prep phase can vary with the previous game, save state and storage speed.

## Four display modes in v1.1.7

In separate 10 s intro windows with MechPlatoon, misses were 197–198 ppm and the longest burst was nine cycles. Maximum capture and submission gaps were both 20 ms. At 1080p30 the core still generated about 59 fps while the video input accepted about 30 fps. See [raw counts and run IDs](verification.md).

Record the scene and initial counters. Menu launches resume a valid checkpoint in v1.1.7 and default to a fresh start in v1.1.8. For a repeatable intro, issue `rom fresh 0:/games/MechPlatoon.gba` on UART and check for `checkpoint_restore=skipped`. This skips restoration once and preserves checkpoints and cartridge saves.

## Four display modes in v1.1.5

Each 10-second window followed a fresh load of MechPlatoon from the menu. Missed cycles accounted for 196–198 ppm, below the 600 ppm limit. The longest burst was eight cycles. Both capture and submission gaps peaked at 20 ms. The previous release used a different game and scene, so these results cannot establish a change in performance between versions. See [counts and run IDs](verification.md).

## Interpreting v1.1.4 measurements

The [four-mode checks](verification.md) used 10-second windows in the same level. With automatic rewind off, short startup windows on 20 images also recorded no new missed cycles. The main sessions logged three skipped frames while a writer was active. Assess frame counters, CPU progress and visible responses separately.

Rewind builds up CPU headroom and schedules snapshots at vertical blank. The maximum submission gaps over three 12-second windows with rewind off, on and off were 20, 80 and 20 ms. A separate 30-second window with rewind on reached 70 ms. None of these windows added missed cycles, although submission intervals varied. Repeated manual saves can pause execution briefly. Record both counter endpoints to exclude earlier load activity.

## Counters

Capture counts published PL frame sequences. Submission counts successful PS submissions. EmbeddedVideoIP FRAME_COUNT measures accepted start-of-frame events. At 1080p30 the first two remain near 59 fps and the third near 30 fps.

Legacy STATUS1 exposed only 14 bits. A real delta of 188411 appeared as 8187. Independent snapshots count actual scheduler target events. Compute unsigned 32-bit modular differences over windows of up to 120 seconds.

```text
ppm = floor(delta_missing * 1000000 / delta_target)
delta_missing * 10000 < delta_target * 6
```

Widen operands to 64 bits first. Require a positive denominator. 599 ppm passes and 600 fails. Cold start requires zero cumulative misses from first valid execution to the end of the check.

## PS–PL contract

ABI `0x00020003` uses capability bit 5 for PERF_SNAPSHOT. The application checks the build ID and capabilities before using the full 32-bit counters.

| Address | Meaning |
|---|---|
| 0x294, 0x298 | Request sequence and toggle |
| 0x29C, 0x2A0 | Acknowledgement sequence and toggle |
| 0x2A4 | Bits 0–3 indicate enable, reset, speed lock and valid counting |
| 0x2A8 | Number of exits from valid counting |
| 0x2AC, 0x2B0 | Cumulative missed and target cycles |
| 0x2B4 | Longest consecutive miss run in the interval |
| 0x2B8, 0x2BC | Frame sequence and ROM epoch |
| 0x2C0 | Actual cycle lead at sampling, bits 18–0 |

PsGbaRegs_Perf owns the mailbox. The high request bit starts a new observation interval, resetting peak and run length after sampling. Cumulative counters continue. Match both acknowledgements before reading. Frame copies use another mailbox. See the [contract](../../config/ps-pl-contract.json).

## Cycle accounting during rewind

At normal speed the core owes one game cycle every six ticks of the 100 MHz clock. Only completed work adds to the cycle lead. Each target tick consumes one cycle or counts a miss if the balance is empty. Target ticks continue during snapshot writes. The default lead setting is 16,384 cycles, about 0.98 ms. It absorbs brief stalls such as cartridge initialization.

With rewind enabled, the scheduler raises the allowed lead in steps of 32 cycles per 8,192 clocks, up to 327,680 cycles. A periodic save normally waits for at least 311,296 cycles of actual lead and a vertical blank. The balance can run out. A wait limit of about 1.34 seconds permits a save even when the core cannot build enough lead. Disabling rewind gradually returns the limit to the ordinary setting.

Compare equal windows with rewind off, on and off again. Report the starting count, window delta, peak consecutive misses and frame gaps. Keep intentional rewind playback, manual loads and game switches outside steady-state windows. Review those transitions separately with a display capture.

## Window validity and timing

Track ROM generation, hardware epoch, mode requests and hot-plug generation. Exit, restart, reset, mode changes and handshake failures invalidate the sample. An exit should report `valid=0 reason=runtime_changed`. In the menu check only display health and zero misses.

FreeRTOS ticks time the window. Divide by the entire parenthesized COUNTS_PER_SECOND macro for XTime. Host prompt timing includes UART output. The video task accumulates 64-bit copy time and publishes a word-sized average. Windows use separate modular differences.

## Bottlenecks

Verbose automatic UART output caused roughly 150 ms submission gaps. Reducing it cut gaps to roughly 20 ms while misses remained near 1130 ppm. Manual diagnostics remain available.

Zynq uses AXI WSTRB for narrow EWRAM writes. Avoiding word reads and merges reduces DDR transactions for 8- and 16-bit writes. Arbitration, scheduling, frame consistency checks and fallback read-modify-write remain intact.

## Repeat a measurement

Run `rom list` in the menu, then `rom index N` (zero-based). Confirm with `rom status`. Run `fps 3 100` for cold start, then `fps 10 100` without switching modes or leaving the game.

Accept FPS_RESULT only with valid=1. Require capture and submission of 58.00–60.50 fps each, input SOF of 29–31 or 59–61 fps by mode and misses strictly below 600 ppm. Investigate peaks above 16666 consecutive target cycles. RTOS samples capture gaps and the video task timestamps submissions. A gap of 100 ms or longer fails.

BLIT_WINDOW fields unsafe, timeout, bank, rom, writer, descriptor and submit count unavailable safe buffers, snapshot timeouts, bank changes, ROM transitions, write conflicts, invalid descriptors and submission errors respectively. Exclude discarded frames from successful submissions.

## Regression

Run `python3 tests/formal/rtl/check_perf_window.py` in OSS CAD Suite for Icarus simulation and Yosys induction on logic extracted from the top level. Run `python3.15 -m unittest discover -s tests/board` for configuration parity and simulated UART rejection. Host and CBMC checks use tests/host/ps/test_perf_budget.c with tests/host/ps/stubs, src/ps/app/src and src/generated/ps.

## Independent checks

Run `python3 scripts/board/check_perf_evidence.py --count 1 metrics.json` for a 60 Hz window. Add `--hz 30` for 30 Hz and adjust count for multiple windows. Supply raw UART or FPGAFlow metrics. The [summary](../evidence/verification-summary.json) identifies windows by series, game, mode and window. Zero denotes ROM cold start.
