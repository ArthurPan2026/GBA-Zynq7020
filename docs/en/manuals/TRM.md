# 01　Reading the system

**Part 1　/　Overview**

| Part | Chapters | Focus |
|---|---|---|
| 1 | 01–02 | Overview |
| 2 | 03–05 | Architecture |
| 3 | 06–10 | Game hardware |
| 4 | 11–15 | Video and audio |
| 5 | 16–19 | Storage and state |
| 6 | 20–23 | Firmware |
| 7 | 24–26 | Implementation |
| 8 | 27–30 | Verification and deployment |
| 9 | 31–32 | Case studies |

Reading a ROM, executing instructions, writing a frame and scanning that frame are separate events. Identify the last confirmed event before diagnosing startup. See Chapter 5 for addresses, 11 for scanout and 27 for release evidence.

# 02　Contributions and dependencies

The system reuses GBA RTL and an embedded BIOS based on Cult-of-GBA. Distinguish upstream CPU and graphics logic from Zynq adaptation, targeted compatibility fixes and system peripherals. The BIOS change in Chapter 31 is a guard at two decompression entry points.

Integration covers the PS–PL contract, frame handoff, audio routing and profile recovery. EVIP and EAIP are separate IP projects. FPGAFlow orchestrates builds and records. Check attribution and licenses at the corresponding revisions.

# 03　Zynq architecture

**Part 2　/　Architecture**

::figure architecture/gba-overview.svg | PS, PL and memory

::include en/architecture.md | PS, PL and memory

# 04　Clock and reset boundaries

Separate the control, core and video domains. A completed register write does not establish that a new picture is visible. In zynq_gba_top.v, pause_meta and pause_state synchronize status. Readiness requires valid status and a matching pause bit. Reset clears the acknowledgement payload. Check the request, enable and reset before tracing the response.

# 05　Addressing and transfers

The ABI in config/ps-pl-contract.json is 0x00030000. Convert PS byte addresses to word offsets by subtracting the DDR base and dividing by four. STATE becomes (0x14000000 − 0x10000000) / 4 = 0x01000000. Never use that offset directly as a CPU pointer.

| DDR | PS | PL |
|---|---|---|
| ROM | 0x100C0000 | 0x00030000 |
| STATE | 0x14000000 | 0x01000000 |
| REWIND | 0x15000000 | 0x01400000 |
| VIDEO | 0x18000000 | 0x02000000 |

# 06　Game hardware and reset

**Part 3　/　Game hardware**

::include en/architecture.md | BIOS and reset

# 07　CPU and memory access

::include en/architecture.md | Build and observation

# 08　Layers, objects and composition

::figure architecture/video-en.svg | Isolate the fault by sampling point

Start with gba_gpu_timing.vhd under src/rtl/gba-core/rtl. Follow gba_gpu_drawer into mode0, mode2, mode345 and gba_drawer_obj, then inspect gba_drawer_merge. Compare the native frame with HDMI. If both are corrupt, inspect layer inputs and asset loading. If only HDMI differs, trace Chapter 11. Readable text over corrupt scenery is insufficient to identify a color converter fault.

# 09　APU and sample handling

Follow gba_sound.vhd to the channels and gba_sound_dma. Game sample updates run on a different schedule from the 48 kHz output. Filtering and decimation of held samples precede a shared sample event. Compare both routes at the same position before investigating gain or analog load.

# 10　DMA, timers and peripherals

The guest DMA engine lives in gba_dma and gba_dma_module. Start timer analysis in gba_timer and gba_timer_module. Guest DMA affects game memory traffic. Display VDMA scans buffered frames. Trace the former for audio FIFO refills and the latter for a menu that remains on screen.

# 11　Frame handoff

**Part 4　/　Video and audio**

::figure architecture/frame-handoff.svg | First scanout

The VDMA ownership lock serializes menu refresh, game submission and scanout checks. LVGL retains the refresh timer object with its automatic callback disabled. Scheduled and manual drawing share an entry point. Keep the last loading frame while the video task copies a stable game frame. Keep requesting the first frame until the channel runs and its current index matches the target. Record the generation, continue frame updates and let the UI enter GAME.

# 12　Video modes and hotplug

::include en/architecture.md | Mode recovery

# 13　HDMI audio reference

::figure architecture/audio-en.svg | Audio timebase and routes

100 MHz × 3 / 6250 gives 48 kHz. Sequence numbers track source time. Stalls may leave gaps in accepted samples. Deriving the reference from completed transfers would let backpressure alter the timebase. Inspect reference events, acceptance, audio packets and sink playback separately through a mode change.

# 14　EAIP and analog audio

The headphone path drives the SSM2603. Check routing and mute, then inspect audio status. Use audio swap on to see whether a fault follows the data or stays on the physical side. Restore with audio swap off. Keep gain and load fixed. EAIP v1.2.0 offers optional ASRC. This synchronous design bypasses it. Measuring headphone distortion requires an analog measurement.

# 15　Independent outputs

::include en/architecture.md | Audio

# 16　File systems and protection

**Part 5　/　Storage and state**

::include en/architecture.md | Save protection

# 17　Library and ROM identity

::include en/build-and-test.md | Display names and file identity

# 18　Virtual cartridges

::figure architecture/save-en.svg | Two save mechanisms in a profile

::include en/v2-preview.md | Saves and recovery

# 19　States and safe pause

::include en/architecture.md | Save states and cartridge compatibility

# 20　FreeRTOS ownership

**Part 6　/　Firmware**

::include en/software-architecture.md | Ownership

# 21　USB ownership transition

::include en/input.md | From menu to game

::include en/input.md | Profiles and diagnostics

# 22　LVGL transitions

::include en/software-architecture.md | Runtime

::include en/build-and-test.md | Menu fonts

# 23　System services and LEDs

::include en/architecture.md | LedController 1.0.0

# 24　RTL and implementation scope

**Part 7　/　Implementation**

::include en/build-and-test.md | Controlling synthesis and implementation

# 25　Routed resources

From hold_util_after.rpt in run {{release.hardware_run}}. BRAM leads the four categories in the table. Slice occupancy in the figure exceeds 96%. Check packing and placement as well as word width, depth and ports before adding a frame buffer.

| Resource | Used | Device | % |
|---|---|---|---|
| LUT | {{hold_util_after.lut.used}} | {{hold_util_after.lut.available}} | {{hold_util_after.lut.percent}} |
| FF | {{hold_util_after.ff.used}} | {{hold_util_after.ff.available}} | {{hold_util_after.ff.percent}} |
| BRAM | {{hold_util_after.bram.used}} | {{hold_util_after.bram.available}} | {{hold_util_after.bram.percent}} |
| DSP | {{hold_util_after.dsp.used}} | {{hold_util_after.dsp.available}} | {{hold_util_after.dsp.percent}} |

::figure architecture/resource-use.svg | v1.1.15 → v2.0.0

# 26　Timing by scenario

Margins are in ns. The final column counts failing pulse-width endpoints. Each row comes from a separate timing_summary.rpt. Do not add endpoints across scenarios. Positive setup and hold margins coexist with a serializer minimum-period exception at 1080p60. Prefer 720p60.

| Mode | WNS | WHS | WPWS | Fail |
|---|---|---|---|---|
| 480p60 | {{480p60.wns}} | {{480p60.whs}} | {{480p60.wpws}} | {{480p60.fail}} |
| 720p60 | {{720p60.wns}} | {{720p60.whs}} | {{720p60.wpws}} | {{720p60.fail}} |
| 1080p30 | {{1080p30.wns}} | {{1080p30.whs}} | {{1080p30.wpws}} | {{1080p30.fail}} |
| 1080p60 | {{1080p60.wns}} | {{1080p60.whs}} | {{1080p60.wpws}} | {{1080p60.fail}} |
| Combined | {{timing_summary.wns}} | {{timing_summary.whs}} | {{timing_summary.wpws}} | {{timing_summary.fail}} |

Vivado 2025.2.1  ·  Zybo Z7-20  ·  Physopt postRoute

## Interpreting the two paths

::include en/manuals/paths.md | Object address and serializer period

# 27　Release evidence

**Part 8　/　Verification and deployment**

::include en/verification.md | v2.0.0 · Zybo Z7-20

::include en/v2-preview.md | 2026-12-23 board tests

# 28　FPGAFlow reuse

::include en/build-and-test.md | Select checks by impact

::include en/build-and-test.md | Checkpoint reuse

# 29　Build from source

::include en/getting-started.md | Build from source

::include en/build-and-test.md | FPGAFlow

# 30　Debug, deployment and recovery

> Advanced operations interrupt the running application. Check board identity, target, matching FSBL and boot image. Save user data and prepare a working SD boot card. After a failed write, switch to SD with power off and diagnose the fault before retrying.

## JTAG

::include en/getting-started.md | Run over JTAG

## QSPI

::include en/build-and-test.md | QSPI

# 31　Case studies

**Part 9　/　Case studies**

## 01   Yoshi’s Island

Start NEW in FILE A. The text remains legible over corrupt scenery. Compare native frames at the same dialogue to exclude HDMI scaling. Commit 05970c1 guards both lz77.s entries before decoding the length. A source below 0x02000000 could otherwise interpret reset vectors as compressed data and overwrite work RAM. The result below covers one scene. A paired SWI and EWRAM trace would be needed to show the first incorrect write.

::include en/verification.md | v1.1.9 release verification

## 02   Resource tradeoff

The release adds 143 LUTs and 80 registers over v1.1.15 while using 121.5 BRAM tiles in both. This is a whole-release comparison. Do not attribute the delta to pause logic alone. Separate minimum-period checks from setup checks before changing a datapath.

## 03   HDMI reconnection

The mode number may survive an unplug even while streaming stops. Commit f212925 addresses same-mode startup and drains output at a frame boundary. A green LD5 shows a frame was sent. Check audio reference events and sink playback separately.

::include en/verification.md | v1.1.14 HDMI regression

## 04   Safe pause

PAUSE_REQ, PAUSE_ACK and PAUSE_STATUS use offsets 0x2C4, 0x2C8 and 0x2CC. Match the acknowledgement to the current request. Wait for the complete payload before saving. Check length, profile identity and checksum as in Chapter 19. Never restore P1 into P2.

## 05   Build reuse

Match hardware_run and its bitstream digest, then app_run and boot_run to the ELF and boot image in Chapter 27. Documentation edits require none of those builds. Check the platform contract and caches before reusing hardware for a new application.

# 32　Review index

See Chapter 12 for output changes, 13–15 for audio, 21 for input and the historical ROM results below. Verify hotplug and audio clocks separately. Board photographs, matching bilingual captures and path diagrams remain open. Protocol checks do not establish certification.

## Historical ROM load baseline

::include en/performance.md | ROM loading in v1.1.12

[GBA-Zynq7020 v2.0.0](https://github.com/ArthurPan2026/GBA-Zynq7020/tree/v2.0.0) · [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow)
