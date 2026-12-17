# GBA-Zynq7020

**English** · [简体中文](README.zh-CN.md)

An open-source Game Boy Advance implementation for the **Digilent Zybo Z7-20**. The Zynq-7020 programmable logic (PL) runs the game hardware. The ARM processing system (PS) runs FreeRTOS and handles USB controllers, storage and the LVGL menu. The v1.1.3 interface defaults to English and offers Simplified Chinese.

[Published build v1.1.3](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.3) · [First boot](docs/en/getting-started.md) · [Build and test](docs/en/build-and-test.md) · [Test results](docs/en/verification.md)

**v1.1.3** adds USB HID gamepads, button mapping, stick calibration, an in-game volume meter, bilingual menus, a three-second startup sequence and five LED modes. Auto prefers 1080p60 and supports two-button display recovery. [Getting started](docs/en/getting-started.md) · [Controller support](docs/en/input.md)

## Hardware and features

| Subsystem | Implementation |
|---|---|
| Game hardware | GBA core, embedded Cult-of-GBA BIOS with local fixes, Turbo off |
| Display | 240 × 160 source, nearest-neighbor scaling, HDMI and DVI fallback |
| Modes | 480p60, 720p60, 1080p30 and 1080p60 (preferred in Auto, serializer timing exception) |
| Audio | Stereo PCM at 48 kHz, 24 bits per channel over HDMI and I²S to SSM2603 (J5) |
| Controls | Board buttons, USB HID, XUSB, selected Switch modes and experimental protocol drivers |
| Storage | SD card, FAT32 checks, cartridge saves and backup before first overwrite |
| Development | Vivado/Vitis 2025.2.1, Python 3.15, FPGAFlow 1.5.0 |

## System architecture

![Game pixels pass from capture RAM through the PS to DDR and VDMA. The I²S and HDMI outputs share PCM.](docs/architecture/gba-overview.svg)

*Fig. 1. The PS converts captured frames and writes display buffers. Audio stays in the PL. Arrows show payload flow only.* [Design notes](docs/en/architecture.md)

## Measured performance

**Table I. MechPlatoon opening, Zybo Z7-20, v1.1.0 performance build.** Each row is a separate 10 s window. Input counts start-of-frame events accepted by EmbeddedVideoIP.

| Mode | Capture (fps) | PS submit (fps) | Input (fps) | Missed / target cycles | Ratio (ppm) |
|---|---:|---:|---:|---:|---:|
| 480p60 | 59.30 | 59.20 | 59.80 | 57467 / 166585516 | 344 |
| 720p60 | 59.30 | 59.30 | 59.90 | 57519 / 166585751 | 345 |
| 1080p30 | 59.30 | 59.10 | 30.00 | 57631 / 166670656 | 345 |
| 1080p60 | 59.20 | 59.30 | 59.90 | 57583 / 166582354 | 345 |

In a separate comparison, the missed-cycle ratio dropped from 1130 to 345 ppm. All six games tested had zero missed cycles during the first 3 s. [Methods](docs/en/performance.md) · [Run IDs and scope](docs/en/verification.md)

## Quick start

Back up your saves. Download `BOOT.BIN` and `SHA256SUMS` from the [release](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.3). Put the image at the root of a FAT32 SD card and your legally obtained games in `games/`. With power off, select SD boot. Connect HDMI and power on. [Setup and troubleshooting](docs/en/getting-started.md)

## Build from source

After [installing the tools](docs/en/getting-started.md), run from the repository root.

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

## Verification and limitations

Post-route WNS is +0.524 ns and WHS is +0.240 ns for v1.1.3. **The 1080p60 serializer minimum-period violation remains at −0.320 ns.** JTAG execution and QSPI programming succeeded. Flash readback and power-cycle boot remain untested. The table above contains earlier measurements.

## Repository and guides

| Area | Entry point |
|---|---|
| Hardware | `vivado/gba-zynq7020.xpr`, `src/rtl/` · [Architecture](docs/en/architecture.md) |
| FreeRTOS application | `src/ps/app/src/` · [Software](docs/en/software-architecture.md) · [USB input](docs/en/input.md) |
| Integration | `ip-repo/`, `fpga-project.toml`, `fpga-workspace.toml` · [Build and test](docs/en/build-and-test.md) |
| Regression | `tests/` · [Performance](docs/en/performance.md) · [Verification](docs/en/verification.md) |
| Releases | [Changelog](CHANGELOG.md) |

## Credits and licensing

The project uses the [Cult-of-GBA BIOS](https://github.com/Cult-of-GBA/BIOS), [EmbeddedVideoIP](https://github.com/ArthurPan2026/EmbeddedVideoIP) 2.1.0, [EmbeddedAudioIP](https://github.com/ArthurPan2026/EmbeddedAudioIP) 0.3.0 and [FPGAFlow](https://github.com/ArthurPan2026/FPGAFlow). See [license coverage](LICENSES/README.md) for the GBA core, project RTL, PS code, documentation and third-party components.

This independent educational project is unaffiliated with Nintendo. Game Boy Advance and GBA are Nintendo trademarks. No commercial game ROM or proprietary Nintendo BIOS is included. Use only lawful copies. Hardware and software are provided as is, without warranty.
