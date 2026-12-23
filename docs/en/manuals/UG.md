# 01　Choose a starting point

Check the boot selector first. Replacing BOOT.BIN on the card changes SD boot only. For QSPI this guide assumes v2.0.0 is already installed. See the technical manual for programming and recovery.

| Task | Chapters |
|---|---|
| First game | 02–03 |
| Resume or protect a save | 04–05 |
| Configure a controller | 06–08 |
| Adjust audio | 09–10 |
| Diagnose display problems | 11 and 14 |
| Use serial controls | 12–13 |

> Save inside the game, exit normally and let storage finish before powering down. Existing preferences may change the language, video mode and resume behavior.

# 02　Boot and updates

With power off, connect HDMI TX and the USB Host controller. Verify Zybo Z7-20 and select SD boot. Back up and remove an external boot.rom from the card root to use the built-in BIOS.

::include en/getting-started.md | Upgrading an existing card

# 03　Browse and rename games

::figure captures/en-library.png | Library at 720p60 on PIXEL GBA v2.0.0

The green bar marks the selected item. The panel on the right identifies the ROM. This card contains 19 games and has auto-resume turned off. Fresh settings enable it.

::include en/v2-preview.md | Getting started

## Distinguish similar titles

Two directories may each contain Demo.gba. Give each full path its own title. Check the original path in Game information and update the title list after a move. Renaming alone does not split saves. Verify the selected profile after applying a patch.

# 04　Launch options

::figure captures/en-options.png | Right opens launch options. Auto-resume is off in this example

::include en/input.md | Library launch options in v1.1.13

::figure architecture/launch-options.svg | Startup order within a profile

# 05　Save and recover progress

::figure architecture/profiles-en.svg | Two independent profiles for identical content

::include en/v2-preview.md | Saves and recovery

## Give a second player independent progress

Save and exit normally. Press Right in the library, move to Continue and select P2. Start fresh. Switch back to P1 before resuming the first player’s game. A duplicate of the same content remembers the last selected profile too.

# 06　Set up a controller

::figure captures/en-controller.png | Controller page in System settings

The example shows 8BitDo XInput while menu controls were injected over serial. Test the directional controls and confirm button before remapping your own device.

::include en/input.md | Controller setup in v1.1.13

# 07　Controller support

::include en/input.md | Compatibility

# 08　Calibration and export

::include en/input.md | Calibration and diagnostics

# 09　Volume and exit shortcuts

::include en/input.md | In-game shortcuts

## Board controls

::include en/input.md | Board volume controls

# 10　Independent audio outputs

::figure captures/en-audio.png | HDMI is the selected output at 77%

::include en/input.md | Audio settings (v2.0.0)

## Adjust headphones only

With both outputs enabled, select headphones before reducing the volume. Check mute separately. Return to the game, hold Y and press Up or Down. Check the volume overlay.

# 11　Language, display and LEDs

::figure captures/en-display.png | Compare the selected mode with the current output and saved preference

The active signal is 720p60 while the confirmed preference remains Auto. Confirm a new mode only after checking that the whole screen is visible. If the display loses sync, wait for the preview to expire.

::include en/getting-started.md | Display and LEDs in v2.0.0

# 12　Physical and serial input

::include en/v2-preview.md | Serial control and verification scope

# 13　Diagnostics and time

::include en/getting-started.md | Serial console and time setting

# 14　Troubleshooting

| Symptom | First action | Next check |
|---|---|---|
| Black screen | Check HDMI TX and input selection | Hold BTN4 and BTN5 during boot, then try 720p60 |
| Missing game | Check file type and path in All | Clear filters and press X |
| No input | Center controls | Use SW2 and learn the buttons |
| Unexpected progress | Check the content and P1–P4 | Back up before writing |
| Card removed | Keep power on and reinsert the original card | Preserve write protection if verification fails |
| No sound | Check output, mute and level | Try each route and check sink audio support |

> Report firmware version, boot source, last successful action and errors. Keep game files, saves and disk images private.

[GitHub Issues](https://github.com/ArthurPan2026/GBA-Zynq7020/issues)

# Appendix A   Check the game and the save

Press Right in the library and open Game details. Compare the full path and size before loading a state. This example shows that CRC32 becomes available at launch.

::figure captures/en-info.png | Check the file and cartridge code

Press B to return, then select Manage snapshots. Press A once to verify a file. Press A again only when ready to restore it. Use B to leave without loading.

::figure captures/en-manage.png | Manual slots, exit snapshot and latest checkpoint

# Appendix B   Version and indicators

Press Y in the library and open About. Include the board, software version and boot source in a report. This screen identifies the running software but cannot verify the boot image contents.

::figure captures/en-about.png | About shows video 3.0.0 and audio 1.2.0

Return to settings and choose LEDs. The example uses Classic at 25% brightness. Turning off the lights suppresses LED warnings too. Watch on-screen storage messages.

::figure captures/en-led.png | LD5 indicates system activity and LD6 indicates storage

# Appendix C   Compare display sizes

The same item is selected on the same card. Fewer titles fit at 640 × 480. Use LB and RB to change pages. See Chapter 3 for the 1280 × 720 view.

::figure captures/en-480.png | 480p60 library at 4∶3

# Appendix D   High-resolution library

::figure captures/en-1080.png | 1080p60 library at 16∶9

Each capture uses the corresponding source dimensions. The PDF scales the images to fit the page. Inspect the PNG at native size with overscan disabled to judge sharpness. Prefer 720p60 given the known 1080p60 serializer period exception.
