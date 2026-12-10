# EmbeddedVideoIP 1.1.0 AXI-Lite Register Map

All addresses are byte offsets. Registers are 32 bits wide. Writes honor WSTRB; the AXI-Lite write response is SLVERR when a mode commit requests an unsupported mode, mismatched dimensions, an invalid DVI/HDMI combination, or a value outside a register's legal range.

## Registers

| Offset | Name | Access | Meaning |
|---:|---|---|---|
| 0x00 | CONTROL | R/W | Stream enable, output VIC, link/color/audio policy, commit pulse and sticky-error clear |
| 0x04 | INPUT_SIZE | R/W | [15:0] input width, [31:16] input height |
| 0x08 | STATUS | R | Stream/mode state, compiled-mode mask, DVI-only capability, HDMI diagnostics and PHY error bits |
| 0x0C | FRAME_COUNT | R | Number of accepted SOF markers |
| 0x10 | FRAME_ERRORS | R | Sticky AXI Video SOF/EOL size-monitor flags |
| 0x14 | AUDIO_GAIN_Q15 | R/W | HDMI PCM gain, unsigned Q1.15, 0..32768 |
| 0x18 | AUDIO_STATUS | R | HDMI audio active, FIFO underflow/overflow sticky bits and PHY error bits |

### CONTROL (0x00)

| Bits | Name | Meaning |
|---:|---|---|
| 0 | STREAM_ENABLE | Gates AXI Video input acceptance |
| 2:1 | MODE | 0: VIC 1 640×480p60; 1: VIC 4 1280×720p60; 2: VIC 34 1920×1080p30; 3: VIC 16 1920×1080p60 |
| 3 | HDMI_LINK | 0: DVI-compatible framing; 1: HDMI packet framing, unavailable in DVI-only builds |
| 4 | YCBCR | Runtime color selection: 0 RGB, 1 YCbCr 4:4:4. Ignored in DVI-safe framing and DVI-only builds |
| 5 | HDMI_AUDIO_ENABLE | Runtime audio request, available only when compiled and using HDMI |
| 6 | AUDIO_MUTE | Mute request |
| 7 | MODE_COMMIT | Write-one pulse. Atomically commits mode, link and color settings after input dimensions were staged |
| 8 | CLEAR_ERRORS | Write-one pulse clearing the mode, frame and audio sticky error flags |

Changing bits 4:1 requires setting MODE_COMMIT in the same write. A rejected write leaves the current configuration unchanged. The clock/mode transition controller is pulsed when the selected VIC changes or when a failed mode must be retried; link/color/audio changes for the same VIC still commit atomically without restarting the output clock. Bits 7:8 are pulses and read back as zero.

### STATUS (0x08)

| Bits | Meaning |
|---:|---|
| 0 | Stream enabled |
| 1 | Output mode transition busy |
| 2 | Output mode transition error |
| 4:3 | Active mode ID |
| 5 | Staged dimensions and selected mode are valid and compiled |
| 9:6 | Compile-time mode mask: bit 0 VIC 1 is always one; bits 1–3 are VIC 4, 34 and 16 |
| 10 | DVI-only build |
| 11 | Current software-requested HDMI link bit |
| 12 | One or more frame-size errors are sticky |
| 18:13 | HDMI clock/runtime diagnostic status, passed through from the transmitter monitor |
| 20:19 | Synchronized TMDS PHY error bits |
| 21 | HDMI audio capability was compiled into this build |
| 24:22 | Compiled audio rate ID: 0=32 kHz, 1=44.1 kHz, 2=48 kHz, 3=96 kHz, 4=192 kHz |

### FRAME_ERRORS (0x10)

| Bit | Meaning |
|---:|---|
| 0 | Accepted line length differs from the configured input width |
| 1 | Frame line count differs from the configured input height; checked at the next SOF |
| 2 | A video beat arrived before the first SOF |

The core forwards valid AXI Video beats without scaling. It checks accepted beats only (TVALID and TREADY); a frame-size error is diagnostic and does not rewrite or crop the stream.

### AUDIO_STATUS (0x18)

| Bit | Meaning |
|---:|---|
| 0 | HDMI audio packets currently enabled |
| 1 | Audio FIFO underflow sticky flag |
| 2 | Audio FIFO overflow sticky flag |
| 4:3 | Synchronized TMDS PHY error bits |

## Commit order

The consumer configures its source or VPSS scaler first. It then writes the expected input dimensions to INPUT_SIZE, writes the selected VIC/link/color/audio settings and MODE_COMMIT to CONTROL, and waits for STATUS[1] to clear. Input width and height must exactly equal the selected output mode; no EVIP scaler geometry or source registers exist.
