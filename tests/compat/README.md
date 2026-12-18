# Cartridge replay and evidence history

Use a Linux host with matching libmgba 0.9.3 headers and library. The probe uses internal structures. Revalidate the hooks when upgrading libmgba. Build from the repository root. All media are local test inputs. The probe reads the project fallback BIOS and never writes ROM or cartridge save files.

```sh
mkdir -p build
cc -std=gnu11 -O2 -Wall -Wextra -Isrc/ps/app/src/Rom/Inc tests/compat/cart_replay.c -lmgba -o build/cart-replay
python3 -m unittest tests.compat.test_history
python3 tests/compat/replay.py "$ROM" --profile generic > build/generic.json
python3 tests/compat/replay.py "$ROM" --profile board > build/board-model.json
# For a Flash512 game that initializes an empty save
python3 tests/compat/replay.py "$ROM" --profile stress --busy 17000 --restart > build/fast.json
python3 tests/compat/replay.py "$ROM" --profile stress --busy 18000 > build/slow.json
python3 tests/compat/history.py build/history.sqlite add v1.1.4 build/generic.json build/board-model.json build/fast.json build/slow.json
python3 tests/compat/history.py build/history.sqlite find "$(sha256sum "$ROM" | cut -d' ' -f1)"
```

| Profile | Configuration | Evidence |
| --- | --- | --- |
| generic | Emulator HLE BIOS and default detection | Broad screen with repeated START, A and direction input |
| board | Project BIOS, PS entry and RTC rules, GPIO read gating, save signatures, short busy window | Approximation of the CPU-visible cartridge transactions |
| stress | Board settings with native busy time except the first 30,000-cycle erase | Compare the first erase with different delays and an optional reset retaining programmed Flash512 |

The board profile uses the library's 1B32 and 1362 Flash IDs. It shortens work to one emulator cycle to model the first poll after a blocking transaction. Stress uses `--busy 1` for native timing. Inspect the override and erase counters before attributing any outcome to latency. A retained reset requires nonblank Flash and verifies all 65,536 bytes before replaying with native timing. Use `--media` to compare ambiguous detections. EEPROM address sizing remains automatic. A detected signature is a hint. Only the RTL probe and hardware exercise the actual width-based detection logic.

The data-read hook approximates the address pattern past ROM end in regions 08–0C. Instruction prefetch, DMA, EEPROM aperture 0D, physical sensors, clock drift and DDR stalls are outside that hook. GPIO rules select emulated devices. They cannot reproduce real light or elapsed battery time. The runtime traces include PC, IRQ vector, interrupt masks, display control and frame hashes. A changing hash alone cannot establish playability.

## Rewind timing

Run these commands from the project root in a Vivado shell. The short CPU
suite accelerates the ramp interval. The first standalone test below uses
the full interval and a 4,096-cycle baseline for comparison. The second
couples the scheduler and pacer at the application setting of 16,384 cycles.
Both model retired work and stalls. Neither runs a full game.

```sh
root=$PWD
mkdir -p build/rewind-sim
cd build/rewind-sim
export TMPDIR=$PWD
xvhdl --2008 --work xil_defaultlib "$root/src/rtl/gba-core/rtl/gba_statemanager.vhd" "$root/tests/rtl/tb_snapshot_pacing.vhd" "$root/tests/compat/tb_rewind_schedule.vhd"
xelab xil_defaultlib.tb_snapshot_pacing -generic_top FULL_RATE=true -s pace -a -R
xelab xil_defaultlib.tb_rewind_schedule -s schedule -a -R
cd "$root"
```

Check for both `TEST_PASS` lines. The overrun case must report 257 misses.
The coupled test must complete two ring writes and one queued checkpoint
without misses. Inspect memory contents and frame progress on the board.

## Evidence contract

The default input repeats START, A, down and up. Use `--input select` to add a SELECT press at frame 162 or `--input reader` for a page-turning sequence. Compare the same schedule across profiles. A SHA-256 match identifies the content. For a physical run, confirm the loaded image separately with the pre-copy digest and runtime identity.

Reuse the original SHA-256 across renames. A translation or byte change receives its own key. The SQLite history keeps revisions separate and ignores identical reimports. A simulation with profile `board` is stored as `simulation/board`. Physical observations require schema 1, profile `board-observation`, `rom_sha256`, `board`, `observation`, `bitstream_sha256`, `elf_sha256` and `evidence_sha256`. Record the input schedule, save condition, UART, HDMI and audio evidence before entering a verdict. Keep records and game assets outside version control.

## Independent live-memory check

Using an authorized JTAG connection, wait for a save or load to complete and keep the
slot idle. Run `xsdb tests/compat/verify_state.tcl SLOT ROM_CRC32_HEX ROM_BYTES`
with the eight hexadecimal digits and decimal size from the original image.
Use `0` through `3` for a user slot. For an automatic SD checkpoint, first turn
rewind off and use `checkpoint` to inspect its dedicated staging slot. This
does not validate the separate circular rewind buffer.
This reads the ABI, slot header, GSS1 identity and complete snapshot CRC from DDR.
Append `rom` to compare an unmodified, word-aligned live ROM with the original.
Omit it when the application has applied an in-memory compatibility adjustment.
The check does not prove SD persistence on its own. Repeat after restarting and
loading the same slot. It prints checksums only, without dumping any payload.

To check ring freshness, stop rewind, wait for idle and run
`xsdb tests/compat/verify_state.tcl ring before`. Fill and wrap the ring,
stop rewind again and run the same probe with `ring after`. Compare the
64 payload checksums by index. The probe reads a fixed 99,140 words per slot
and checks each final length. A changed checksum demonstrates changed contents.
The ring has no stored CRC. Exercise the rewind control and observe restored
frames to check playback separately.

## 中文说明

上面的 XSim 命令先用 4,096 周期的起始设置检查实际调度间隔和耗尽余量的负例，再用应用默认的 16,384 周期联合验证调度器与周期计数器。第一项强制产生 257 次欠拍，第二项在两次回溯写入之间插入一个排队的检查点请求，要求欠拍为零。两项均使用合成的处理器与内存负载。完整快照和画面推进由实板另行核对。

关闭回溯并等到写入停止，运行 `xsdb tests/compat/verify_state.tcl ring before`。
开启回溯，等 64 个位置全部写满并绕回，再次关闭，运行同一命令并将末尾改为 `after`。
按位置比较两次读取的载荷 CRC32。每个位置固定读取 99,140 个字，最后核对长度。
环形缓冲区没有随附的 CRC。校验值变化可证明内容更新，恢复效果需另行观察。

三种配置依次用于通用筛查、板端行为近似和首次擦除时序压力测试。示例中的重启对照适用于会初始化空白 Flash512 的游戏。应核对实际擦除次数、等待时间覆盖次数和重启前后的存档保留结果。按键时序、画面、CPU、中断和音频需要联合判断。软件模型未覆盖指令预取、DMA、真实传感器和全部总线时序，不能代替实板结论。

数据库以原始 ROM 的 SHA-256 为键，区分历史筛查、模拟结果与实板观察，重复导入相同记录不会覆盖历史。数据文件保留在本地，项目仅收录工具与方法。

获得 JTAG 授权后，在即时存档保存或载入完成、槽位保持空闲时，可使用上述命令只读复核整个有效区的 CRC。用户槽使用 `0` 至 `3`，自动检查点需先关闭回溯，再使用 `checkpoint` 检查专用暂存槽。回溯环形缓冲区需单独检查。仅当 ROM 长度为整数字且未做内存修正时，才附加 `rom` 检查。验证 SD 持久性还需重启、读档并重复核对。
