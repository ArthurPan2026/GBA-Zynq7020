# GBA-Zynq7020

**English** · [简体中文](README.zh-CN.md)

An open-source Game Boy Advance implementation for the **Digilent Zybo Z7-20**. The Zynq-7020 programmable logic (PL) runs the game hardware. The ARM processing system (PS) runs FreeRTOS and handles USB controllers, storage and the LVGL menu. The interface defaults to English and offers Simplified Chinese.

**v2.0.1**　Adjust headphone and HDMI volume and mute separately. Choose which output the volume keys control. Press SELECT to mark a favorite and Left twice from All games to see favorites. [Controls](docs/en/input.md) · [Library and save guide](docs/en/v2-preview.md)

> **Back up the entire SD card before upgrading.** v2.0.0 changes the hardware interface, save format and directory layout. Use the complete new image. The firmware does not import v1.x saves, snapshots or settings automatically.

[Download v2.0.1](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v2.0.1) · [First boot](docs/en/getting-started.md) · [Build and test](docs/en/build-and-test.md) · [Test results](docs/en/verification.md) · [Changelog](CHANGELOG.md)

Play through HDMI and headphones together with independent volume and mute. We recommend **720p60**. [Controllers](docs/en/input.md)

## Hardware and features

| Subsystem | Implementation |
|---|---|
| Game hardware | GBA core, embedded Cult-of-GBA BIOS with local fixes, Turbo off |
| Display | 240 × 160 source, nearest-neighbor scaling, HDMI and DVI fallback |
| Modes | 480p60, 720p60, 1080p30 and 1080p60 (preferred in Auto, serializer timing exception) |
| Audio | Stereo PCM at 48 kHz, 24 bits per channel over HDMI and I²S to SSM2603 (J5) |
| Controls | Board buttons, USB HID, XUSB, selected Switch modes and experimental protocol drivers |
| Storage | FAT32 and exFAT data cards, cartridge profiles, snapshots and rewind |
| Development | Vivado/Vitis 2025.2.1, Python 3.15, FPGAFlow 2.0.1 |

## System architecture

![Game pixels pass from capture RAM through the PS to DDR and VDMA. The I²S and HDMI outputs share PCM.](docs/architecture/gba-overview.svg)

*Fig. 1. The PS converts captured frames and writes display buffers. Audio stays in the PL. Arrows show payload flow only.* [Design notes](docs/en/architecture.md)

## Measured performance

The four-mode measurements below are from v1.1.7. See the [v2.0.0 verification scope](docs/en/verification.md).

**Table I. MechPlatoon on the Zybo Z7-20, v1.1.7.** Each 10 s window starts after starting the game with `rom fresh`. Input counts start-of-frame events accepted by EmbeddedVideoIP.

| Mode | Capture (fps) | PS submit (fps) | Input (fps) | Missed / target cycles | Ratio (ppm) |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.30 | 59.90 | 33049 / 166670265 | 198 |
| 720p60 | 59.40 | 59.30 | 60.00 | 33064 / 166670266 | 198 |
| 1080p30 | 59.30 | 59.30 | 30.00 | 32839 / 166670260 | 197 |
| 1080p60 | 59.40 | 59.30 | 60.00 | 33031 / 166670276 | 198 |

All four modes stayed below 600 ppm with zero DMA errors or faults. [Methods](docs/en/performance.md) · [Run IDs and scope](docs/en/verification.md)

## Quick start

**SD boot**　Put [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v2.0.1/BOOT.BIN) at the root of the first FAT32 partition and legally obtained `.gba` files under `games/`. With power off, select SD boot and connect HDMI, then power on.

**QSPI boot**　Program the same image into onboard flash and select QSPI with power off. Start without a card or use FAT32 or exFAT for data. A single exFAT partition cannot boot Zynq-7000 directly.

## Build from source

After [installing the tools](docs/en/getting-started.md), run from the repository root.

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

## Verification and limitations

![Post-route utilization](docs/architecture/resource-use.svg)

The design uses 121.5/140 BRAM tiles, 67.44% of LUTs and 36.66% of registers. Slice occupancy is 96.26%. WNS is +0.503 ns and WHS +0.237 ns. **We recommend 720p60.** Auto prefers 1080p60, whose separate scenario still reports nine pulse-width violations with worst slack −0.320 ns. [Timing, utilization and test scope](docs/en/verification.md)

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
