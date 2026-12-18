# System architecture

**English** · [简体中文](../zh-CN/architecture.md) · [Home](../../README.md)

## PS, PL and memory

![The PL captures pixels, the PS writes DDR, and VDMA feeds the scaler. PCM flows to both audio outputs.](../architecture/gba-overview.svg)

*Fig. 1. Main payload paths on Zynq-7020. Capture BRAM belongs to the PL. Both DDR regions reside in external memory. Arrows omit control and acknowledgements.* [Draw.io source](../architecture/gba-overview.drawio)

The processing system (PS) runs FreeRTOS, manages SD, saves, USB and the bilingual LVGL interface, and loads games into DDR. The GBA core in programmable logic (PL) reads ROM through the SDRAM channel. The PS reads completed 240 × 160 RGB565 frames from capture BRAM over AXI, converts them to XRGB8888 and submits safe DDR buffers. VDMA MM2S streams the selected menu or game frame to `gba_axis_nn_canvas` and `gba_axis_video_mode_route`. The PL scales by nearest neighbor and fills the border before EmbeddedVideoIP outputs HDMI.

## Audio

The adapter integrates held 16-bit samples at 192 kHz. A 191-tap FIR decimates to 48 kHz. DC blocking precedes 24-bit saturation. Left occupies TDATA[23:0] and right TDATA[47:24]. EmbeddedAudioIP consumes stereo pairs, sends I²S in 32-bit slots and mirrors consumed samples to EmbeddedVideoIP. HDMI backpressure affects the monitor queue only. Full-queue drops are counted. The PS can mute each output independently.

The AXI4-Lite base is `0x43020000`. Run `audio status` for rate, route, source overflow and the independent `[AUDIO_IP]` snapshot. Compare `_lo` fields as unsigned low-word deltas of 64-bit counters within an epoch. Keep PCM running during codec reconfiguration. Only `audio fmt 48000 24` is supported with matching bitstream and ELF.

`gba_pcm_audio_axis.CLEAN=1` enables `ea_held_pcm` with about 2.35 dB of headroom and 128 frames of onset buffering. Isolated sounds shorter than 100 valid samples after silence may be suppressed. Resynthesize with 0 for the original left-aligned pass-through path. The 24-bit format retains filter precision. Source resolution depends on the game and core.

EmbeddedAudioIP 1.0.0 (core revision 2) uses TX, RX and monitor depths of 32, 16 and 32 frames. Playback enables TX only, starts at 24 frames and protects the DAC at 16. J5 gain is capped at −4 dB. Steps of 64/32768 per frame reach this ceiling in 324 frames (6.75 ms). The PS waits for quiet for up to 200 polls spaced 100 µs apart. A timeout inhibits the output and requires reconfiguration. HDMI receives the pre-attenuation monitor. The new `audio status` lines show guard state and, after a complete measurement block, stereo peaks, mean squares and rail count. A digital rail count cannot establish analog clipping.

On core stop, cartridge change, soft reset, state load or rewind the shared path holds the last stereo input and fades to zero in at most 256 frames (5.33 ms). Even a one-clock request completes the fade before the new source rises. Unity gain preserves the 100 MHz held waveform.

Use `audio swap on` to exchange the SSM2603 DAC channels. Use `audio swap off` or reinitialize the codec to restore them. HDMI is unaffected. If a problem moves with the swap, check the source and digital path. Otherwise try another headset and check J5, the analog path and load. HDMI capture cannot establish headphone distortion.

## First-frame handoff

![A pending request is retried until VDMA scans the target. A stale generation cannot enter GAME.](../architecture/frame-handoff.svg)

*Fig. 2. The video task confirms the scanned buffer. The UI accepts that confirmation only for the active ROM generation.* [Draw.io source](../architecture/frame-handoff.drawio)

The VDMA ownership lock serializes menu refresh, game submission and scanout checks. LVGL retains the refresh timer object with its automatic callback disabled. Scheduled and manual drawing share an entry point. Keep the last loading frame while the video task copies a stable game frame. Keep requesting the first frame until the channel runs and its current index matches the target. Record the generation, continue frame updates and let the UI enter GAME.

## Save protection

Before recovery or writes, the storage task walks FAT32 directories and chains read-only. Shared clusters, loops, length mismatches, invalid links or inconsistent copies of accessed FAT sectors block access. On `[FATFS] unsafe FAT32`, stop and recover the card on a computer. The check supports 512-byte sectors, up to 8,388,608 FAT entries and 4096 directories. Other file systems keep their previous mount behavior.

Give ROMs distinct base names even across directories. For a single FLASH1M signature, prefer a 128 KiB `.fla`. If absent, import an equal-sized `.sav`. Only confirmed absence permits a new game. EEPROM starts at offset 0x20000 in the expanded FLASH window. Restore one medium at a time.

Before the first overwrite, reread the loaded file and compare length and checksum. Save the original in `0:/saves/previous/` and retain it during subsequent writes in this session. Protection or write failure keeps the dirty flag set. Keep independent backups against power loss or media failure.

## BIOS and reset

The PL initializes from [gba_bios.mem](../../src/rtl/gba-core/rtl/gba_bios.mem). [Rebuild](build-and-test.md#embedded-bios) and [test](verification.md) without Vivado. After optional LCD reset, `RegisterRamReset` (SWI 01h) writes `DISPCNT=0x0080` even for a zero mask. Forced blank covers graphics memory clearing until the game enables display. Checking for an empty mask before shifting preserves the last selected region's carry bit. Both `0xFE` and `0xFF` clear OAM and preserve the last 512 bytes of IWRAM.

## Mode recovery

`video_modes.def` lists 480p60, 720p60, 1080p30 and 1080p60. Preview has a confirmation countdown. Failure restores the last confirmed mode, then tries 480p60. DVI recovery persists until manual selection. A brief blackout is possible. EmbeddedVideoIP uses MMCM, BUFIO, BUFR and OSERDESE2 for TMDS. GBA owns board design, pins and integration Tcl.

## Build and observation

Open `vivado/gba-zynq7020.xpr`. FPGAFlow builds hardware, platform, app and boot, reusing hash-matched inputs. Use sibling repositories and `fpga-workspace.toml` for IP updates. Runs live in `build/fpga-flow/runs/`. EmbeddedVideoIP is pinned to 2.1.0, coreRevision 6, `ArthurPanFPGA:video:embedded_video_ip:2.1`. CPU Turbo defaults off.

For EWRAM writes, `gba_memorymux` aligns data and `ddram_mux` places the four byte enables in the appropriate half of the 64-bit bus. Direct and queued requests retain the mask. Other targets retain read-modify-write. ROM, working RAM and saves use distinct access semantics.

The [PS–PL contract](../../config/ps-pl-contract.json) generates C and RTL definitions. Separate mailboxes use sequence numbers and toggles for frame and performance snapshots. See [performance](performance.md) and [software architecture](software-architecture.md).

## LedController 1.0.0

The AXI4-Lite LED controller at `0x43030000` uses 100 MHz FCLK1 and its synchronized reset. A passive PCM tap samples accepted transfers. Every 20 ms the existing request/acknowledge mailbox carries the peak in the upper 16 bits of the audio debug word. A single PS service writes all ten brightness levels. The PS–PL ABI is `0x00020003`.

## Save states and cartridge compatibility

v1.1.5 uses PS–PL ABI `0x00020003` and build ID `0x8776FDAE`. PS addresses are in bytes. PL addresses count 32-bit words from DDR base `0x10000000`. Save states at `0x14000000` and rewind at `0x15000000` therefore use word offsets `0x01000000` and `0x01400000`. The user can select slots 0 through 3, each with a 512 KiB stride.

On save, the PS clears the slot length, flushes the cache and confirms zero in DDR. Hardware writes the length last, after the entire payload. The PS waits for 0x18346 words, checks memory errors, refreshes the payload and appends a GSS1 marker, build ID, original ROM CRC32 and byte length, and record CRC32. A debug sample of bus activity cannot acknowledge a transaction. An ambiguous completion blocks further state operations until restart.

SD writes are transactional. Loading checks all fields, requires exactly 396,588 bytes, clears the old completion flag and waits for a fresh hardware acknowledgement. CRC32 detects accidental corruption. Back up the card and resume from in-game saves. v1.1.3 snapshots may contain unrelated data.

**Rewind and persistent checkpoints**　The core keeps 64 volatile snapshots in DDR. It normally schedules a write during vertical blank and holds its address through completion. A pending manual request survives a simultaneous register write. When display timing stalls, manual recovery can proceed after about 42 ms without vertical blank. See [cycle accounting](performance.md).

While rewind is enabled and idle, the application also saves a checkpoint about every ten seconds through hardware slot 7. The SD card holds up to 120 such records per game. A 32-byte `GCK1` index binds the build, original game CRC32, game size, record size, next position and valid count to a CRC32. The application advances the index after the record and index writes succeed. The next launch checks the index and tries the newest valid record first. Unsupported or mismatched indices are skipped. A storage failure delays the next attempt. A hardware completion timeout requires a restart.

With GPIO reads disabled, cartridge instructions remain visible at the port addresses. With reads enabled, only the corresponding registers are mapped. Wide stores preserve data while media detection waits for a byte store or Flash unlock. A FLASH1M image with an unrecognized code must have the RTC library signature, three aligned port references and a blank port region to trigger RTC fallback.

**Cartridge save files**　SRAM and Flash events share one DDR range. After loading a Flash image or observing a Flash write, the session persists that range to `.fla` and leaves any companion `.sav` in place. The PS checks the destination before its first overwrite and compares generations and busy flags across overlapping windows around the copy. It acknowledges the original source and generation only after a full write. A backup or storage failure leaves the data pending. Background retries back off from about 2 seconds to about 30 seconds. An explicit exit retries immediately and stays in the game if data is still pending.

**Exact-match memory corrections**　One translated A7KJ image leaves an invalid callback on entry. Restoring a single setup instruction skips its translation intro. Two translated U3IJ images place a routine at the GPIO addresses. While the sensor owns the ports, the CPU can fetch sensor data there. The loader relocates the three entry instructions to verified aligned padding and preserves the target and return addresses, leaving the light sensor and RTC enabled.

Both rules check length, game code, entry signature and full SHA-256. They edit only the DDR copy. Save and RTC identities refer to the original bytes. Define `PS_CART_STARTUP_FIXES=0` to disable both. [Replay procedure and model limits](../../tests/compat/README.md)
