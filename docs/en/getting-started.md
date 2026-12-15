# Getting started

**English** · [简体中文](../zh-CN/getting-started.md) · [Home](../../README.md)

## Boot from SD

1. Back up your card and saves. Download `BOOT.BIN` and `SHA256SUMS` from [v1.1.2](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.2). Check the image with `sha256sum BOOT.BIN`. The ZIP is for developers who need the bitstream, XSA, FSBL, PS initialization files and ELF.
2. Put `BOOT.BIN` at the root of the FAT32 card. Put legally obtained `.gba` files in `games/` with unique base names. Remove any external `boot.rom` from the card root to use the built-in BIOS.
3. With the Zybo Z7-20 powered off, select SD boot, insert the card, connect HDMI and a controller, then apply power. The menu is in Chinese. Select a title after scanning. See [input](input.md).
4. At 115200 baud, run `rom list` to inspect the scan and `rom status` to check the loaded title. On `[FATFS] unsafe FAT32`, stop and recover the data on a computer before retrying. Read the [save policy](architecture.md).

## Build from source

Install Vivado/Vitis 2025.2.1 with Zynq-7000 support and Zybo Z7-20 board files. Use Python 3.15 in a virtual environment.

```sh
git clone --branch v1.2.0 https://github.com/ArthurPan2026/FPGAFlow.git
python3.15 -m pip install './FPGAFlow[uart]'
git clone https://github.com/ArthurPan2026/GBA-Zynq7020.git
cd GBA-Zynq7020
```

Create an untracked `fpga-flow.local.toml` at the project root. Adapt this Linux example to the installed tools, hardware server and actual UART port.

```toml
[toolchains.vivado]
command = "/tools/AMDDesignTools/2025.2.1/Vivado/bin/vivado"

[toolchains.vitis]
command = "/tools/AMDDesignTools/2025.2.1/Vitis/bin/vitis"

[targets.zybo_z7_20]
hw_server_url = "tcp:127.0.0.1:3121"

[targets.zybo_z7_20.uart]
port = "/dev/ttyUSB1"
```

The project already contains both locked IP snapshots. Check inventory before launching a build.

```sh
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage app --with-deps
```

## Run over JTAG

**This resets the target and interrupts the running application.** Check the selected board and close any program holding the UART. QSPI contents are preserved.

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

Use the bitstream, PS initialization script and ELF from the same dependency chain. Check hashes under `build/fpga-flow/runs/`. The `current` delivery may still refer to an older archive. See [build and test](build-and-test.md).
