# GBA-Zynq7020

**English** · [简体中文](README.zh-CN.md)

An open-source Game Boy Advance implementation for the **Digilent Zybo Z7-20**. The Zynq-7020 programmable logic (PL) runs the game hardware. The ARM processing system (PS) runs FreeRTOS and handles USB controllers, storage and the LVGL menu. The interface defaults to English and offers Simplified Chinese.

> **v2.0.0 development branch**　Read the [menu and data safety notes](docs/en/v2-preview.md) before testing. The hardware interface and save format have changed. Downloads below refer to the stable release.

**v1.1.15** Play through HDMI and headphones together with independent volume and mute. Choose which output the volume keys control. LD5 flashes amber twice on disconnect and turns green after a fresh output frame on reconnect. [Changelog](CHANGELOG.md)

**v1.1.13** loads cartridge previews on demand. Median refresh time for 39 games fell from 993.5 ms to 132 ms. Page with LB/RB and press Right for launch options and full filenames. The 720p menu uses integer-scaled Fusion Pixel text. ROM loading computes CRC32 as it reads, preserving save identities. [Measurements and limitations](docs/en/performance.md)

[Download v1.1.15](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.15) · [First boot](docs/en/getting-started.md) · [Build and test](docs/en/build-and-test.md) · [Test results](docs/en/verification.md)

**v1.1.4** isolates save states from game memory and improves cartridge GPIO, Flash and RTC detection. Auto still prefers 1080p60. All 20 targeted images advanced beyond the title on hardware after button input, including four that stalled on v1.1.3. [Save migration and compatibility](docs/en/architecture.md#save-states-and-cartridge-compatibility) · [Gamepad setup](docs/en/input.md)

## Hardware and features

| Subsystem | Implementation |
|---|---|
| Game hardware | GBA core, embedded Cult-of-GBA BIOS with local fixes, Turbo off |
| Display | 240 × 160 source, nearest-neighbor scaling, HDMI and DVI fallback |
| Modes | 480p60, 720p60, 1080p30 and 1080p60 (preferred in Auto, serializer timing exception) |
| Audio | Stereo PCM at 48 kHz, 24 bits per channel over HDMI and I²S to SSM2603 (J5) |
| Controls | Board buttons, USB HID, XUSB, selected Switch modes and experimental protocol drivers |
| Storage | SD card, FAT32 checks, cartridge saves and backup before first overwrite |
| Development | Vivado/Vitis 2025.2.1, Python 3.15, FPGAFlow 2.0.1 |

## System architecture

![Game pixels pass from capture RAM through the PS to DDR and VDMA. The I²S and HDMI outputs share PCM.](docs/architecture/gba-overview.svg)

*Fig. 1. The PS converts captured frames and writes display buffers. Audio stays in the PL. Arrows show payload flow only.* [Design notes](docs/en/architecture.md)

## Measured performance

The four-mode measurements below are from v1.1.7. See the [v1.1.15 verification scope](docs/en/verification.md).

**Table I. MechPlatoon on the Zybo Z7-20, v1.1.7.** Each 10 s window starts after starting the game with `rom fresh`. Input counts start-of-frame events accepted by EmbeddedVideoIP.

| Mode | Capture (fps) | PS submit (fps) | Input (fps) | Missed / target cycles | Ratio (ppm) |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.30 | 59.90 | 33049 / 166670265 | 198 |
| 720p60 | 59.40 | 59.30 | 60.00 | 33064 / 166670266 | 198 |
| 1080p30 | 59.30 | 59.30 | 30.00 | 32839 / 166670260 | 197 |
| 1080p60 | 59.40 | 59.30 | 60.00 | 33031 / 166670276 | 198 |

All four modes stayed below 600 ppm with zero DMA errors or faults. [Methods](docs/en/performance.md) · [Run IDs and scope](docs/en/verification.md)

## Quick start

Back up your card. Download [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v1.1.15/BOOT.BIN) or build it from v1.1.15 sources. Put it at the root of a FAT32 card and your legally obtained games in `games/`. Select SD boot with power off, connect HDMI and power on. **Avoid saving or loading snapshots on v1.1.3.** The loader rejects incompatible snapshots. In-game cartridge saves remain separate. [First boot](docs/en/getting-started.md)

## Build from source

After [installing the tools](docs/en/getting-started.md), run from the repository root.

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

## Verification and limitations

![Post-route utilization](docs/architecture/resource-use.svg)

The design uses 121.5/140 BRAM tiles, 67.17% of LUTs and 36.58% of registers. Slice occupancy is 96.90%. WNS is +0.504 ns and WHS +0.246 ns. **We recommend 720p60.** Auto prefers 1080p60, whose static check still reports eight minimum-period violations with worst slack −0.320 ns. [Timing, utilization and test scope](docs/en/verification.md)

## Repository and guides

| Area | Entry point |
|---|---|
| Hardware | `vivado/gba-zynq7020.xpr`, `src/rtl/` · [Architecture](docs/en/architecture.md) |
| FreeRTOS application | `src/ps/app/src/` · [Software](docs/en/software-architecture.md) · [USB input](docs/en/input.md) |
| Integration | `ip-repo/`, `fpga-project.toml`, `fpga-workspace.toml` · [Build and test](docs/en/build-and-test.md) |
| Regression | `tests/` · [Performance](docs/en/performance.md) · [Verification](docs/en/verification.md) |
| Releases | [Changelog](CHANGELOG.md) |

## Credits and licensing

The project uses the [Cult-of-GBA BIOS](https://github.com/Cult-of-GBA/BIOS), [EmbeddedVideoIP](https://github.com/ArthurPan2026/EmbeddedVideoIP) 3.0.0, [EmbeddedAudioIP](https://github.com/ArthurPan2026/EmbeddedAudioIP) 1.2.0 and [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow). See [license coverage](LICENSES/README.md) for the GBA core, project RTL, PS code, documentation and third-party components.

This independent educational project is unaffiliated with Nintendo. Game Boy Advance and GBA are Nintendo trademarks. No commercial game ROM or proprietary Nintendo BIOS is included. Use only lawful copies. Hardware and software are provided as is, without warranty.
