# Performance measurement

**English** · [简体中文](../zh-CN/performance.md) · [Home](../../README.md)

## Counters

Capture counts published PL frame sequences. Submission counts successful PS submissions. EmbeddedVideoIP FRAME_COUNT measures accepted start-of-frame events. At 1080p30 the first two remain near 59 fps and the third near 30 fps.

Legacy STATUS1 exposed only 14 bits. A real delta of 188411 appeared as 8187. Independent snapshots count actual scheduler target events. Compute unsigned 32-bit modular differences over windows of up to 120 seconds.

```text
ppm = floor(delta_missing * 1000000 / delta_target)
delta_missing * 10000 < delta_target * 6
```

Widen operands to 64 bits first. Require a positive denominator. 599 ppm passes and 600 fails. Cold start requires zero cumulative misses from first valid execution to the end of the check.

## PS–PL contract

ABI 2.1 uses bit 5 for PERF_SNAPSHOT. The application checks build ID and capabilities before using the full 32-bit counters.

| Address | Meaning |
|---|---|
| 0x294, 0x298 | Request sequence and toggle |
| 0x29C, 0x2A0 | Acknowledgement sequence and toggle |
| 0x2A4 | Bits 0–3 indicate enable, reset, speed lock and valid counting |
| 0x2A8 | Number of exits from valid counting |
| 0x2AC, 0x2B0 | Cumulative missed and target cycles |
| 0x2B4 | Longest consecutive miss run in the interval |
| 0x2B8, 0x2BC | Frame sequence and ROM epoch |
| 0x2C0 | Cycle lead at sampling |

PsGbaRegs_Perf owns the mailbox. The high request bit starts a new observation interval, resetting peak and run length after sampling. Cumulative counters continue. Match both acknowledgements before reading. Frame copies use another mailbox. See the [contract](../../config/ps-pl-contract.json).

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
