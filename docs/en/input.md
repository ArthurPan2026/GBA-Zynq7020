# Controllers and USB host

**English** · [简体中文](../zh-CN/input.md) · [Home](../../README.md)

## Favorites

Highlight a game and press **SELECT** to mark it with `*`. Press SELECT again to remove the mark. **Left** cycles through All games, Folders, Favorites and Recent. Press Left twice from All games to see your favorites.

Starting with v2.0.1, you can also press Right to open Launch options and use SELECT there. This returns you to the list. Favorites use file paths, so mark a game again after moving or renaming it. Removing a favorite leaves the game and saves intact.

## Library launch options in v1.1.13

Page with LB/RB or hold Up/Down to scroll. The library can separate trailing region, optional language and matching size tags. Collisions retain the filename stem with a list number. Numbers can change after a refresh. Launch uses the original path. Saves are keyed by content and profile. Press X to rescan and clear previews.

Select a game and **press A to resume the active profile by default**. Without a valid exit snapshot the game starts fresh with its cartridge data. Press **Right** for options. On Continue, use Left/Right to select a profile. Press B to return.

![Snapshot order by launch option](../architecture/launch-options.svg)

| Option | Behavior |
|---|---|
| Start fresh | Skip snapshots once, even with auto-resume on |
| Continue | Try the exit snapshot and then the latest valid rewind checkpoint. Return to the library if neither is available |
| Load slot | Use Left/Right to select 0–3. Press A to load without changing the quick-save cursor |
| Manage snapshots | Select a slot, exit snapshot or newest checkpoint. Press A to verify and A again to load. After verification, X requests deletion. Press A alone to confirm or B to cancel |
| Auto-resume | Global, on by default. When enabled, a normal exit or game switch attempts to save an exit snapshot. A uses that file or starts fresh if none is valid |
| Game details | Inspect the paged original path, cartridge codes, size, CRC32 status and BIOS |

Auto-resume and rewind are independent. Switching off auto-resume preserves existing files. Power loss cannot create an exit snapshot. Exit normally and allow storage writes to finish before switching off. Deleting the latest checkpoint can reveal an older one. Cartridge saves are outside snapshot management.

## From menu to game

ROM loading clears game keys and short-press buffers. LVGL continues receiving raw controller input. Before releasing core reset, drain pending reports and mask each held source until release, stick centering or trigger return. Other new presses work immediately. Reloading resets the mask. Board buttons use an independent PL path.

Run `python -m unittest discover -s tests/host -p test_input_handoff.py` for handoff, taps, disconnect and reload.

## Controller setup in v1.1.13

Connect a USB gamepad or its receiver. Press Y or use SW2 to open settings and choose **Controller**. If no menu button works, use BTN2 and BTN1 to move, SW0 to confirm and SW1 to return. The interface defaults to English. The Language setting and controller profiles are stored separately.

1. **Layout** offers Classic, Letters and Custom. Classic assigns A to the east face button and B to the south button. Xbox-style devices default to Letters. Custom becomes available after mapping.
2. Select **Map buttons**. Center both sticks and release all controls. Press and release Up, Down, Left, Right, A, B, L, R, START and SELECT in order. Use BTN2 to skip any of the last four prompts if needed.
3. Release all controls. Press the newly assigned START or BTN0 to save. SELECT or BTN3 cancels. BTN3 also cancels at any earlier step. Wait for the saved indication before removing power.
4. **Input test** shows decoded physical controls. Press START and SELECT together or use BTN3 to exit. Check the new layout in the menu. The stick dead zone is adjustable from 5% to 50%.
5. In a game, hold Y first, then hold START with it for 1.5 seconds to exit. Without a free Y button, hold START and SELECT for five seconds or BTN4 and BTN5 for two seconds. Disconnect releases all controls. Optional START on loss sends a single press and defaults to off. The game determines whether it pauses.

## Compatibility

| Transport | Scope |
|---|---|
| USB HID | Game Pad and Joystick application collections. Decode buttons, hats and axes from the report descriptor. The menu offers learning for unfamiliar layouts. |
| XUSB and device profiles | FF/5D/01 interfaces, selected 8BitDo and Switch modes. Physical input, manual mapping and restart recovery were tested with 2DC8:310B. |
| Wired Sony | Selected DualShock 4 and DualSense IDs with 64-byte USB reports. Verified by report replay. |
| Xbox GIP | Experimental wired support for vendor 045E, products 02D1, 02DD, 02E3, 02EA, 0B00 and 0B12. Initialization and packet handling were simulated. |

Use one active controller directly on the host port. Wireless receivers must expose a supported interface. Generic Bluetooth adapters, external hubs and simultaneous controllers are outside this build. Rumble requires a supported output driver. A sleeping receiver may expose only its management interface. Wake the pad and check for valid reports.

Generic HID accepts report descriptors up to 2048 bytes and individual input reports up to 64 bytes including the ID. The first matching game application collection per interface can use up to 16 report IDs, 64 buttons, eight axes and one hat. Devices requiring proprietary startup commands may need an additional driver before mapping is possible.

## Profiles and diagnostics

Use 115200 8N1. Run `usb status` for endpoints, queue peak and deferrals, `input status` for valid reports and errors, and `input pad` for the profile key and state. Use `input inject` and `input detach` only when a physical device does not own input.

Each profile under `0:/GBA/controllers/user/` alternates between two TOML records with a sequence number and CRC. The latest valid record takes priority. If neither is valid, an optional `0:/GBA/controllers/mappings.toml` file of up to 16 KiB supplies device defaults. Use one entry per line. Copy the key from `input pad`. This example uses a fictitious device.

```toml
p1234_5678_0100_00_01_abcd1234 = [2,25,0,0,1,65,66,67,68,3,2,5,6,10,9]
```

The first five integers specify layout (0 Classic, 1 Letters, 2 Custom), dead zone percentage, START on loss, rumble and custom binding availability. The ten remaining integers follow the learning order. Generic HID uses 1–64 for button usages, 65–68 for hat Up, Down, Left and Right, then 69–84 for negative and positive directions on X, Y, Z, Rx, Ry, Rz, slider and dial. Zero skips an optional control. Use the wizard for proprietary protocols whose source bits refer to decoded controls.

## Engineering checks

Run `python3 -m unittest discover -s tests/host -p 'test_pad*.py'` and `python3 -m unittest discover -s tests/host -p test_input_handoff.py`. Collect descriptors and sample reports before adding a device. Prefer a layout entry where possible. Add a driver for exceptional startup or wire formats. Record simulated and physical reconnects separately.

Physical testing exposed stale attach events after synthetic sessions. The transport now tracks physical generations independently and disallows injection over a live device. The original 16-entry queue overflowed 21 times during menu activity. The new 128-entry queue pauses polling at 120 entries and resumes at 32 or fewer. During a language change and mapping session, occupancy peaked at 65. The 5,910 reports produced zero parse errors, stale events or overflows.

## In-game shortcuts

Y is the key used to open Settings. Hold Y first and use D-pad Up/Down or the left stick to adjust volume. Hold to repeat. The top-center bar stays for about 840 ms and fades over 160 ms. The library header shows the same meter continuously.

Hold Y, then START. An amber return arrow and four LEDs indicate progress. Release either key early to cancel. Completion uses the usual unload and save path. Holding LT alone no longer exits. A learned binding takes priority over the Y shortcut. Use the board controls if that key is occupied. The fallback START and SELECT combination remains visible to the game.

## Audio settings (v2.0.0)

In the library, press Y to open Settings, select the audio entry and press A. Volume is selected by default. Use Up/Down to select a row and B to go back.

| Row | Controls |
| --- | --- |
| Output | Use A or Left/Right in the library to select J5, HDMI or both. |
| Volume | Tap Left/Right for 1% or hold for 5% per repeat. In v2.0.1 dual mode, select Jack volume or HDMI volume. In single mode, A also toggles mute. |
| Mute | Select the output's mute row. Press A or Left/Right to toggle mute without changing the level. |
| Y + Up/Down | In v2.0.1 dual mode, use Left/Right or A to choose the shortcut target. Editing either volume leaves this choice unchanged. In v2.0.0, press A on the volume row to switch outputs. |

Each output remembers its level and mute. Volume keys follow a single active output. Dual mode defaults to headphones and remembers its target across mode changes and restarts. HDMI disconnects do not redirect volume commands. A zero level is silent.

## Board volume controls

BTN4 raises volume and BTN5 lowers it in five percentage point steps. Hold either for about 400 ms to repeat. Repeat speeds up after about 1.2 seconds. Press both together for two seconds in a game to return to the menu. A single key held for at least 80 ms before the second key can already have changed volume.

Each accepted operation refreshes the indicator for about 1.5 seconds. At 100% all four segments light and LD5 turns cyan. At zero the bar is empty and LD5 turns blue. Repeating a limit request refreshes feedback without rewriting the same volume. LED Off, loading, lamp tests and warnings retain their display priorities.

## Calibration and diagnostics

Open Settings → Controller and scroll down, or press Up from the first item to wrap to the end.

- **Device details** shows the USB identity, descriptor CRC, report counters, center and profile origin. Lookup order is user slots, SD table, exact built-in profile, then protocol defaults. Identical devices may share settings.
- **Calibrate stick** operates on the left stick. Release it and press A. Roll around the rim until all four directions have stars. Release and press A or BTN0 to save. Excessive center offset, incomplete range and a failed return to center prevent saving. B or BTN3 cancels. X on the initial screen clears calibration only. Per-unit corrections stay in the local slots.
- **Export profile** writes a single TOML mapping. Back up controllers/mappings.toml before merging and keep only one row per device key.
- **Export diagnostics** includes interface details, settings and counters. Generic HID can include the descriptor and up to eight recent distinct valid samples. XUSB retains only the 14-byte control prefix. Other protocols omit raw reports. A device must bind successfully before export. Review data privately before sharing.

Confirm to write to `0:/GBA/controllers/export/`. Another export of the same type for this identity replaces the previous file. Wait for “Saved and verified” before removing the card. UART commands are `input export-profile` and `input export-diag`. Check `input pad` for state 1 (writing), 2 (verified) or 3 (failed). Source 0 means protocol default, 1 user, 2 SD and 3 built-in. Run inspect_pad.py from EmbeddedGamepad on a computer to check an export offline.
