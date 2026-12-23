# V3.0 TX AXI4-Lite registers

**English** · [简体中文](register-map.zh-CN.md)

[v3 audio wiring, clocking and control](audio-v3.md)

Offsets are bytes. Writes use WSTRB on a 32-bit bus. Unsupported modes, mismatched dimensions, illegal links and out-of-range fields return SLVERR.

| Offset | Name | Access | Meaning |
|---|---|---|---|
| 0x00 | CONTROL | R/W | Stream, mode, link, color, audio, commit and clear |
| 0x04 | INPUT_SIZE | R/W | Width [15:0], height [31:16] |
| 0x08 | STATUS | R | Stream, mask, capabilities, clocks and PHY |
| 0x0C | FRAME_COUNT | R | Accepted SOF count |
| 0x10 | FRAME_ERRORS | R | Sticky dimension errors |
| 0x14 | AUDIO_GAIN_Q15 | R/W | Unsigned HDMI gain from 0 to 32768 |
| 0x18 | AUDIO_STATUS | R | Audio enable, FIFO and PHY faults |
| 0x1C | SUPPORTED_VICS | R | [8:0] |
| 0x20 | AUDIO_COMMAND | RW | [16:0] |
| 0x24 | AUDIO_ENGINE_STATUS | R | [16:0] |
| 0x28 | TX_ABI | R | 0x45560300 + MANAGED_AUDIO |

### CONTROL (0x00)

| Bits | Name | Meaning |
|---|---|---|
| 0 | STREAM_ENABLE | Accept AXI video |
| 12:9 | MODE | ID 0–8 → VIC 1, 4, 34, 16, 2, 3, 17, 18, 19 |
| 3 | HDMI_LINK | 0 DVI, 1 HDMI if supported |
| 4 | YCBCR | 0 RGB, 1 YCbCr 4:4:4. Ignored in DVI-safe and DVI-only modes |
| 5 | HDMI_AUDIO_ENABLE | Request audio on a capable HDMI link |
| 6 | AUDIO_MUTE | Request mute |
| 7 | MODE_COMMIT | Write 1 to commit staged dimensions, link, mode and color atomically |
| 8 | CLEAR_ERRORS | Write 1 to clear latched mode, frame and audio errors |

Commit mode, link and color together. A clock profile change or retry restarts clocks.

### STATUS (0x08)

| Bits | Meaning |
|---|---|
| 0 | Input enabled |
| 1 | Transition busy |
| 2 | Transition error |
| 28:25 | Current mode ID |
| 5 | Staged dimensions match a compiled mode |
| 10 | DVI-only build |
| 11 | Requested HDMI link |
| 12 | Latched dimension fault |
| 18:13 | Clock and runtime diagnostics |
| 20:19 | Synchronized PHY errors |
| 21 | HDMI audio compiled in |
| 24:22 | ID 0–6 → 32, 44.1, 48, 96, 192, 88.2, 176.4 kHz |

### FRAME_ERRORS (0x10)

Bit 0 indicates wrong line length. Bit 1 indicates wrong frame height checked at the next SOF. Bit 2 indicates data before the first SOF. Only TVALID and TREADY together count. Diagnostics leave pixels unchanged.

### AUDIO_STATUS (0x18)

Bit 0 enables audio packets. Bits 1 and 2 latch FIFO underflow and overflow. Bits 4:3 report synchronized TMDS PHY errors.

## Commit

Configure the source or VPSS, write matching active dimensions to INPUT_SIZE, then write mode, link, color, audio and MODE_COMMIT together. Wait for STATUS[1] to clear and check errors.

## V3.0 RX

Offsets are in bytes. See video_rx.h for the complete enumeration.

| Offset | Register |
|---|---|
| 0x00 | ID 0x45560300 |
| 0x04 / 08 / 0C / 10 / 14 | CONTROL / LINK / EVENTS / MASK / DDC_READS |
| 0x40 / 44 | CLOCK_KHZ / TAPS |
| 0x48 | REF_VALID [0] |
| 0x80 / 84 / 88 / 8C | SIZE / TOTAL / FRAMES / DROPS |
| 0x90 / 94 / 98 / 9C | AVI / N / CTS / PACKETS |
| 0xA0 / A4 / A8 / AC | ERRORS / CORRECTIONS / BAD_FRAMES / INFO |
| 0x100–0x1FF | EDID active |
| 0x200–0x2FF | EDID shadow |
