# Changelog

**English** · [简体中文](CHANGELOG.zh-CN.md)

## v2.0.1 (2026-12-23)

- Edit headphone and HDMI volume and mute independently. Choose the Y + Up/Down target separately.
- See the active library view, SELECT hint and favorite marks. Toggle favorites from launch options and see instructions when the list is empty.
- Reuse the v2.0.0 hardware. Board checks covered menus at 480p, 720p and 1080p and independent output controls.

## v2.0.0 (2026-12-23)

**Back up the entire SD card before upgrading.** v2.0.0 changes the hardware interface, save format and directory layout. Use the complete new image. The firmware does not import v1.x saves, snapshots or settings automatically.

- Browse subfolders, favorites and recent games. Customize titles independently of save identity. The index limit is 10,000 entries.
- Auto-resume defaults to on. Loading a snapshot protects the current cartridge. Storage faults and loss of the last controller request a pause.
- Physical and serial controls coexist. Temporary input and sustained control sessions have separate lifetimes.
- Use FAT32 for SD boot. QSPI supports a card-free menu and FAT32 or exFAT data cards. Prefer 720p60. Pulse-width violations remain at 1080p60.

## v1.1.15 (2026-12-23)

- Play through HDMI and headphones together with independent volume and mute. Choose which output the volume keys control. LD5 flashes amber twice on disconnect and turns green after a fresh output frame on reconnect.
- Integrate EmbeddedVideoIP 3.0.0 and EmbeddedAudioIP 1.2.0. Update firmware and hardware together. Prefer 720p60 because 1080p60 still violates serializer minimum periods.

## v1.1.14 (2026-12-22)

- Fix a black screen when the initial or reconnected display selects the same mode that the disabled transmitter reports, especially 640×480. Check stream enable, configuration readiness and HDMI/DVI framing before reusing a mode.
- Wait for a new input frame before releasing presentation. A stalled counter uses the existing bounded retry and fallback path. The board runtime check now rejects disabled output, missing link commits and zero frames.
- Drain the video route at a complete frame boundary before disconnect. Keep the menu buffers intact and redraw the full LVGL screen once per new connection.
- PS firmware only. Reuses the v1.1.9 bitstream.

## v1.1.13 (2026-12-22)

Includes the menu and loading changes from v1.1.10 through v1.1.12. Median refresh time for 39 games dropped from 993.5 ms to 132 ms. Occasional slow RTC writes can still delay exit.

- Read the selected ROM header on demand. Refresh still scans the directory, clears previews and restores selection by path. Keep exit feedback active during safe unload.
- Avoid redundant cleanup of absent RTC transaction files. Add SD mode and slow write diagnostics. See [storage measurements](docs/en/performance.md).

**v1.1.12 (development build, no separate release)**

- Process eight ROM bytes per CRC32 update and filter candidate save signatures by word. Keep the 128 KiB read size after [board trials](docs/en/performance.md).
- Report cartridge flush and RTC times in `[ROMEXIT]`. The load timer still includes these operations.

**v1.1.11 (development build, no separate release)**

- Scan all four save signatures and update CRC32 in one pass during ROM loading. Game IDs, 128 KiB reads and cache maintenance remain unchanged.
- Add serial `[ROMPERF]` timing and tests for split signatures, duplicate matches and CRC32. See [board measurements](docs/en/performance.md).

**v1.1.10 (menu development build, no separate release)**

- Fit six, seven or eight rows at 480p, 720p and 1080p. Use LB/RB to page and hold Up/Down to browse. Dialogs have their own hints and selection highlight.
- Keep original file paths for launch and saves. Separate recognized filename tags, disambiguate duplicate titles and show the original path under Right → Game details.
- Double the 10 px Fusion Pixel font to 20 px for the 720p menu. Keep line spacing and the 480p and 1080p fonts. Rare characters fall back to the 24 px font.
- Correct the audio and video IP versions in About. Add a host check for font selection and mixed text metrics.

## v1.1.9 (2026-12-22)

- Fixes the long pause and corrupted backgrounds when starting a new game in Yoshi’s Island. The embedded BIOS checks the source address before reading an LZ77 header. No ROM patch is needed.
- Integrates EmbeddedAudioIP v1.1.0 and EmbeddedVideoIP v2.1.1. Adds focused validation and shared budgets for FPGAFlow v2.0.1.
- JTAG testing used the same bitstream and the application before its version bump. The release application and boot image were rebuilt. Flash programming and cold boot of this image remain unverified. At 1080p60 there are nine serializer pulse-width exceptions, worst −0.320 ns.

## v1.1.8 (2026-12-18)

- Start fresh by default with A in the library or `rom load` over UART. This fixes unexpected checkpoint restores in MechPlatoon and preserves cartridge saves and snapshots.
- Press Right for [launch options](docs/en/input.md). Continue tries the exit snapshot and then the latest valid rewind checkpoint. Choose slots 0–3, verify a snapshot before loading it in the manager or confirm deletion separately.
- Global auto-resume is off by default. When enabled, normal exits and game switches attempt to save a separate `exit.ss`. Only this snapshot is eligible for automatic restoration.
- Update the ARM application and reuse the v1.1.7 FPGA image. [Board tests and QSPI record](docs/en/verification.md)

## v1.1.7 (2026-12-18)

- Integrate EmbeddedAudioIP 1.0.1 and the matching driver. Ramp gain by frame and confirm two serialized zero-gain frames before closing. Keep pre-gain HDMI monitoring.
- Include muted codec warm-up, fixed analog gain and controller volume from the local v1.1.6 build. Store HDMI and headphone levels separately. Update hardware and application together.
- Add one-shot `rom fresh` for separate intro and checkpoint testing. Menu launches still resume by default.
- Refresh [four-mode results and QSPI verification](docs/en/verification.md). Minimum-period violations remain at 1080p60.

## v1.1.5 (2026-12-18)

- Check inventory, interfaces and host tests before invoking Vivado. Reuse 64 hardware outputs after validating matching inputs, reports, artifact hashes and the bitstream inside the XSA.

- Pair EmbeddedAudioIP 1.0.0 with the Zynq driver. Protect source changes on both outputs and wait for DAC quiet before codec mute.
- Bank the 240 × 160 history and move two shallow cheat memories to LUTRAM. Keep the video line buffers and the original frame precision.

## v1.1.4 (2026-12-18)

- Correct the DDR address units for snapshots and rewind. Check length, hardware identity, game identity and CRC32 before loading. Keep in-game saves and retire old snapshots.
- Schedule snapshots at vertical blank, retain simultaneous save requests and keep measuring missed cycles during writes. Validate the SD checkpoint index before resuming.
- Expose ROM instructions when GPIO reads are disabled, defer SRAM detection on wide writes and detect RTC hardware when game codes are missing.
- Fix blocked exits when `.sav` and `.fla` coexist and an early store arrives on the SRAM channel. Keep the first-write protection and back off on storage failures.
- Offer switchable in-memory corrections for one A7KJ and two U3IJ translations, gated by the original SHA-256.
- Add a cartridge bus regression, three software replay profiles and SHA-256 indexed test records.
- Exercise 20 images and four display modes on hardware and verify nine full snapshot checksums. QSPI programming succeeded without readback or a power cycle.

## v1.1.3 (2026-12-17)

- Integrate EmbeddedVideoIP 2.1.0, EmbeddedAudioIP 0.3.0 and LedController 1.0.0. Auto prefers 1080p60 with a known serializer minimum-period exception.
- Add five LED modes, volume and save indicators, saved preferences and startup recovery with BTN4 and BTN5.
- Add bilingual menus with English as the default, USB HID parsing, button learning, stick calibration and profile and diagnostic exports. User mappings take priority over the catalog.
- In game, hold Y and use Up/Down for volume. Hold Y and START for 1.5 seconds to exit. Board volume keys repeat and refresh feedback at both limits.
- Improve video frame shutdown and UART transaction matching. QSPI programming completed without readback or power-cycle testing.

## v1.1.2 (2026-12-14)

- Check FAT32 chain lengths, shared clusters, cycles and accessed FAT copies. Block launch on read errors. Restore one medium and back up existing data in `0:/saves/previous/` before first write.
- Fix forced blank and last-region clearing in RegisterRamReset. See [rebuild](docs/en/build-and-test.md) and [verification](docs/en/verification.md).
- Mask held USB controls on leaving LVGL until each is released.

## v1.1.1 (2026-12-14)

- EmbeddedAudioIP 0.2.0 provides 48 kHz, 24-bit I²S in 32-bit slots. HDMI and headphones share anti-aliased, DC-blocked samples. Added onset buffering, saturation and mute ramps. Repeated left pops were no longer heard during MechPlatoon.
- Added `audio swap on|off` for SSM2603 DAC diagnosis. Settings show v1.1.1. Published image, complete bundle, manifest and checksums. QSPI programmed without readback or power-cycle verification.

## v1.1.0+audio.1 (2026-12-13)

EmbeddedAudioIP 0.1.0 introduced shared HDMI and I²S sampling, playback underrun and monitor-drop diagnostics.

## v1.1.0 (2026-12-12)

Introduced full performance snapshots, structured UART metrics, classified video failures, ROM listing and indexed loading. Added the About version. AXI byte enables reduce narrow EWRAM transactions. Reduced automatic logging and fixed truncated counts, invalid windows, timer scaling and cumulative copy time. All modes check rates and stalls.

ABI 0x00020001 requires matching hardware and software. Validation requires FPGAFlow v1.5.0. EmbeddedVideoIP stayed at v1.1.2. The performance build passed four modes over JTAG. The later About ELF received page checks only. Release QSPI programming, readback and power-cycle boot passed. See [records](docs/en/verification.md).

## v1.0.1

Integrated EmbeddedVideoIP 2.1.0 and corrected frame-size changes and tests. Programmed and read back the release image.

## v1.0.0

EmbeddedVideoIP 2.0 interface, Chinese menu, controllers, saves and four modes. Fixed working RAM initialization, HALT, cache collisions and GPU reset. Enabled the open BIOS and disabled Turbo.

## Earlier work

November 2026 checks covered HDMI audio, EDID, QSPI readback and 720p60/1080p30 switching with roughly 1.1–1.27 s of blank frames. Cross-project IP imports and four-mode captures followed. Historical utilization and timing apply to those builds only. On December 10, the Boktai investigation removed game-specific memory handling and corrected timing and BIOS configuration. See docs at commit 53a637e.
