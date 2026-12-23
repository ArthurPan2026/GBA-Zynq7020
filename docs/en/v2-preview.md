# v2.0.0 library and save guide

**English** · [简体中文](../zh-CN/v2-preview.md) · [Home](../../README.md)

**Back up the entire SD card before upgrading.** v2.0.0 changes the hardware interface, save format and directory layout. Use the complete new image. The firmware does not import v1.x saves, snapshots or settings automatically.

## Getting started

- With no card, use the menu, controller and system settings. Insertion starts validation and scanning. If temporary settings differ from those on the card, release all buttons. A loads the card settings and B saves current settings to the card.
- Place plain `.gba` files under `0:/games`. Scanning skips ZIP files, empty files and files larger than 32 MiB. Use FAT32 or single-FAT exFAT with 512-byte sectors. Back up and examine a rejected card on a computer.
- Left cycles all games, folder groups, favorites and recent games. START jumps to the next folder in folder view. SELECT toggles a favorite. L/R page through the list and Right opens launch options. Limits are 10,000 entries, 16 nested levels, 896 UTF-8 bytes per path including the terminator, 128 favorites and 32 recent games.
- Each UTF-8 line in `0:/GBA/library/titles.tsv` contains an exact full path, one tab and a display name. Update the mapping when renaming a file. Display names have no effect on save identity.

```text
0:/games/example.gba	My game
```

## Saves and recovery

Original content is identified by SHA-256 and length. Select P1 through P4 under launch options. Identical files remember the same selection. Each profile has separate cartridge data, clock, manual states and exit state. Auto-resume defaults to on. If the exit state is invalid, automatic launch starts fresh and skips historical checkpoints.

`GBA/cartridges/` holds in-game progress. Before the first overwrite of an existing save after loading, the system copies the original into `previous/`. Later writes in that session leave the copy intact. `protected/` holds extra copies made before restoration. `GBA/states/` stores slots, rewind records and exit snapshots. Back up both `GBA/` and `rtc/`.

Before loading a state the system saves and checks the current cartridge. Only a failure creating the additional backup allows a one-time override. B cancels and A accepts the risk. A profile mismatch, invalid checksum or failed cartridge save blocks loading.

Losing the final control source requests a pause. Reconnect and release the buttons. Press and release A when prompted. Losing storage and losing input are independent. Reinsert the original card for identity, game and recorded data checks. A mismatch keeps writes blocked. To play temporarily, release all buttons then hold B for 1.2 seconds. Unsaved progress may be lost.

## Serial control and verification scope

Use `video ui` for the library, media epoch, pause reasons and acknowledgement. Use `find text` to search paths and aliases and `find` alone to return to all games. Use `keymask 0x1` for A and `keymask 0` to release. Temporary input expires after 250 ms. Start sustained control with `vpad open`, send `vpad ping` every 100 ms and end with `vpad close`. The lease expires after 500 ms. Physical and serial controls can coexist.

RAM disk tests use synthetic entries to check directory traversal, titles, favorites, media changes and selected corruption cases. Real card throughput, power loss, physical controllers and QSPI cold boot need separate tests. Short JTAG tests do not establish cold boot behavior.

## 2026-12-23 board tests

Temporary JTAG test on Zybo Z7-20. See [verification](verification.md) for subsequent QSPI programming. All four modes submitted frames and produced nonblack framebuffer samples with a zero display controller error mask. UART and framebuffer observations do not measure TV audio or external receiver compatibility. Prefer 720p60. Project WNS was +0.503 ns and WHS +0.237 ns. The separate 1080p60 scenario still had 9 pulse-width violations with a worst slack of −0.320 ns. Full closure at that mode is unverified.

The 39 paths matched the earlier set, with two adjacent files reordered. A Chinese search selected a 5 MiB game. Session timeout paused the core with acknowledgement 3 and takeover returned acknowledgement 4 with game scanout active again. Hold START and SELECT together for five seconds in a sustained session to exit. During exit writes two test heartbeat intervals exceeded 500 ms. The firmware rejected late renewals. Reopen the session after expiry. P2 started fresh and switching back to P1 restored its exit state. Physical controller hot-plug, all cartridge types, long-term drift and interrupted power remain unverified.

| FPGAFlow | Run |
| --- | --- |
| PL | `20261223T034809Z-2518d299c5` |
| BSP | `20261223T051959Z-061bb0390d` |
| PS | `20261223T052724Z-d5913b20f8` |

```text
dfc45237ccb3b06f3065bc9701f72076fa35b634bbb1d73d5a75744585819b42  bitstream.bit
ec33ea02a785512e6aa686672da8f4f82a0cf1a04c59777b399065283a47c538  app.elf
```
