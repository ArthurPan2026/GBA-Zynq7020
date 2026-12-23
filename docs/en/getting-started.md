# Getting started

**English** · [简体中文](../zh-CN/getting-started.md) · [Home](../../README.md)

## Upgrading an existing card

Save in the old game, exit normally and wait for writes to finish. Power down and back up the whole card, including the old image and all saves. Try the new release on a separate card if possible.

The new firmware does not convert old saves. Keep the old image and card together to continue an old session. Renaming a legacy snapshot cannot convert it. Auto-resume is enabled by default in v2. See [launch options](input.md).

For SD boot, download `BOOT.BIN` from the [v2.0.0 release](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v2.0.0). Run this read-only check in the download directory.

```sh
echo '7e393d869c733a258df286153929b3a4a5fa173920853fe55d0cae87bb29cb94  BOOT.BIN' | sha256sum -c -
```

A board configured for QSPI boot will keep running the onboard program when only the SD image changes. Check the boot selection before following the [programming instructions](build-and-test.md). For a blank screen, record the firmware version, cartridge SHA-256, save type and last responsive screen. Omit game files from issue reports.

**Back up the entire SD card before upgrading.** v2.0.0 changes the hardware interface, save format and directory layout. Use the complete new image. The firmware does not import v1.x saves, snapshots or settings automatically.

**SD boot**　Put [BOOT.BIN](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/download/v2.0.0/BOOT.BIN) at the root of the first FAT32 partition and legally obtained `.gba` files under `games/`. With power off, select SD boot and connect HDMI, then power on.

**QSPI boot**　Program the same image into onboard flash and select QSPI with power off. Start without a card or use FAT32 or exFAT for data. A single exFAT partition cannot boot Zynq-7000 directly.

## Boot from SD

1. Back up your card. Build v2.0.0 `BOOT.BIN` as described below or verify a matching image against its checksum. Keep the bitstream and application together. Preserve in-game saves. Older snapshots cannot be migrated reliably.
2. Put `BOOT.BIN` at the root of the FAT32 card. Put legally obtained `.gba` files in `games/`. Remove any external `boot.rom` from the card root to use the built-in BIOS.
3. With the Zybo Z7-20 powered off, select SD boot, insert the card, connect HDMI and a controller, then apply power. The default menu language is English. Select a title after scanning. See [input](input.md).
4. At 115200 baud, run `rom list` to inspect the scan and `rom status` to check the loaded title. On `[FATFS] unsafe FAT32`, stop and recover the data on a computer before retrying. Read the [save policy](architecture.md).

## Display and LEDs in v2.0.0

The v2.0.0 menu starts in English unless a saved preference selects Simplified Chinese. Press Y or use SW2 to open settings. Select **Language** and press A. The interface updates in place. Allow at least two seconds of idle time for the SD write. Game filenames retain their original spelling. Select **Controller → Map buttons** to set up a pad. See the [controller guide](input.md).

At startup LD3 through LD0 light in sequence. LD6 and LD5 exchange cyan and violet, meet in white and fade into the normal indicators. The sequence lasts three seconds and runs alongside the UI. Off suppresses it. Game loading, storage alerts and the self-test take priority. Run `led intro` at the idle menu to replay it.

Use matching hardware and software built from v2.0.0 sources. Auto tries supported modes in this order — 1080p60, 720p60, 1080p30 and 640×480. The serializer has a known minimum-period exception at 1080p60. For a blank screen, hold BTN4 and BTN5 together during startup to request VGA-resolution DVI. Check the actual picture as well as the frame counters.

Select LED in system settings. Press A to cycle modes and Up or Down to adjust brightness. In Classic, LD5 indicates system activity and LD3, LD2, LD1 and LD0 show load progress or volume from left to right. LD6 turns blue during loading, amber during writes and briefly green on successful saves. Red indicates a storage error. Check the serial log. Off disables LED alerts. Wait for changes to reach `0:/GBA/config/system.bin` before switching off.

### HDMI connection feedback

In Classic and Music modes, unplugging HDMI makes LD5 (right RGB) flash amber twice and settle to dim amber. The four LEDs contract from the ends toward the center. On reconnection, LD5 pulses blue during detection, turns cyan while waiting for a frame, then flashes green and returns to normal. The bar opens from the center. Green confirms that a fresh frame left the board, not that the TV displayed it or accepted audio. A repeating red double flash on LD5 indicates video failure. LD6 (left RGB) remains dedicated to loading and storage.

Load and exit progress keep the bar. Minimal skips the sweep and blue/cyan sequence. Diagnostic shows live status without the sweep (LD1 indicates confirmed video). Off suppresses connection feedback. Use `led status` to inspect the display state, sink generation and active event. A resolution change alone does not start the animation.

```text
led status
led intro
led mode classic|music|minimal|diagnostic|off
led brightness 25|50|75|100
led test
led auto
```

Music, load animation and the self-test follow the same direction. After the four single-color LEDs, the test cycles red, green and blue on LD6 (left) and LD5 (right). Diagnostic mode assigns frame activity to LD0, video to LD1, audio to LD2 and save errors to LD3.

## Serial console and time setting

Use 115200 baud, 8N1. Run `log stats` for the transmit queue and receive ring high-water marks and errors. The queue counts messages and the ring counts bytes. Use `log level video warn` to limit video messages and `log level all info` to restore defaults. The `log clear` command resets transmit statistics. Receive errors accumulate from startup. Automation uses `transaction-v1`. After negotiation the host matches BEGIN, DATA and END to the request ID. Background records use !EVENT. Type `protocol exit` on its own to restore interaction after a host disconnect. Input lines include the header and allow up to 191 bytes.

For games that need the current date, check `rtc status`. If the clock is off, verify the host time, close other serial clients and run `python scripts/board/rtc_auto_calibrate.py` to select the board and set the clock. This updates time records. A saved timestamp cannot determine time spent powered off. Most games need no calibration at startup.

## Build from source

Install Vivado/Vitis 2025.2.1 with Zynq-7000 support and Zybo Z7-20 board files. Use a Python 3.15 virtual environment and the FPGAFlow 2.0.1 project build with transaction-v1 support. Run from the directory containing the wheel and the matching v2.0.0 source tree.

```sh
python3.15 -m pip install --force-reinstall ./fpga_flow-2.0.1-py3-none-any.whl pyserial jsonschema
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

The project already contains three locked IP snapshots. Check inventory before launching a build.

```sh
export FPGA_FLOW_LOCAL_CONFIG="$PWD/fpga-flow.local.toml"
fpga-flow --project fpga-project.toml inventory
fpga-flow --project fpga-project.toml plan --target zybo_z7_20
fpga-flow --project fpga-project.toml build --stage boot --with-deps
```

## Run over JTAG

**This resets the target and interrupts the running application.** Check the selected board and close any program holding the UART. QSPI contents are preserved.

```sh
fpga-flow --project fpga-project.toml deploy --target zybo_z7_20 --stage deploy_jtag --allow-destructive
```

Use the bitstream, PS initialization script and ELF from the same dependency chain. Check hashes under `build/fpga-flow/runs/`. The `current` delivery may still refer to an older archive. See [build and test](build-and-test.md).
