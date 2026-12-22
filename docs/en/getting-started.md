# Getting started

**English** · [简体中文](../zh-CN/getting-started.md) · [Home](../../README.md)

## Upgrading an existing card

After upgrading from v1.1.7, A starts fresh even if the card contains a rewind checkpoint. To resume that session, press Right and choose **Continue**. For future automatic restores, enable **Auto-resume** and exit the game normally once. See [launch options](input.md).

Save within the game, exit to the library and wait for storage activity to stop before switching off. Back up the entire card. Keep game filenames and save directories intact. Older snapshots may contain invalid data. Resume through the game's own Continue menu and create a fresh snapshot. If both `.sav` and `.fla` exist for the same title, retain both files. Avoid replacing one with the other based on extension alone.

For SD boot, download `BOOT.BIN` from the [v1.1.14 release](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v1.1.14). The full ZIP also includes JTAG artifacts and tools. Run this read-only check in the download directory.

```sh
echo 'e23b1aff912524c8c29bf6aba864367413ac0bbea7b262fa9938c9b2a1589e87  BOOT.BIN' | sha256sum -c -
```

A board configured for QSPI boot will keep running the onboard program when only the SD image changes. Check the boot selection before following the [programming instructions](build-and-test.md). For a blank screen, record the firmware version, cartridge SHA-256, save type and last responsive screen. Omit game files from issue reports.

## Boot from SD

1. Back up your card. Build v1.1.14 `BOOT.BIN` as described below or verify a matching image against its checksum. Keep the bitstream and application together. Preserve in-game saves. Older snapshots cannot be migrated reliably.
2. Put `BOOT.BIN` at the root of the FAT32 card. Put legally obtained `.gba` files in `games/` with unique base names. Remove any external `boot.rom` from the card root to use the built-in BIOS.
3. With the Zybo Z7-20 powered off, select SD boot, insert the card, connect HDMI and a controller, then apply power. The default menu language is English. Select a title after scanning. See [input](input.md).
4. At 115200 baud, run `rom list` to inspect the scan and `rom status` to check the loaded title. On `[FATFS] unsafe FAT32`, stop and recover the data on a computer before retrying. Read the [save policy](architecture.md).

## Display and LEDs in v1.1.14

The v1.1.14 menu starts in English unless a saved preference selects Simplified Chinese. Press Y or use SW2 to open settings. Select **Language** and press A. The interface updates in place. Allow at least two seconds of idle time for the SD write. Game filenames retain their original spelling. Select **Controller → Map buttons** to set up a pad. See the [controller guide](input.md).

At startup LD3 through LD0 light in sequence. LD6 and LD5 exchange cyan and violet, meet in white and fade into the normal indicators. The sequence lasts three seconds and runs alongside the UI. Off suppresses it. Game loading, storage alerts and the self-test take priority. Run `led intro` at the idle menu to replay it.

Use matching hardware and software built from v1.1.14 sources. Auto tries supported modes in this order — 1080p60, 720p60, 1080p30 and 640×480. The serializer has a known minimum-period exception at 1080p60. For a blank screen, hold BTN4 and BTN5 together during startup to request VGA-resolution DVI. Check the actual picture as well as the frame counters.

Select LED in system settings. Press A to cycle modes and Up or Down to adjust brightness. In Classic, LD5 indicates system activity and LD3, LD2, LD1 and LD0 show load progress or volume from left to right. LD6 turns blue during loading, amber during writes and briefly green on successful saves. Red indicates a storage error. Check the serial log. Off disables LED alerts. Wait for changes to reach `0:/gba113.cfg` before switching off.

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

Install Vivado/Vitis 2025.2.1 with Zynq-7000 support and Zybo Z7-20 board files. Use a Python 3.15 virtual environment and the FPGAFlow 2.0.1 project build with transaction-v1 support. Run from the directory containing the wheel and the matching v1.1.14 source tree.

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
