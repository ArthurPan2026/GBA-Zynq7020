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

::include en/v2-preview.md | Getting started

## Distinguish similar titles

Two directories may each contain Demo.gba. Give each full path its own title. Check the original path in Game information and update the title list after a move. Renaming alone does not split saves. Verify the selected profile after applying a patch.

# 04　Launch options

::include en/input.md | Library launch options in v1.1.13

::figure architecture/launch-options.svg | Startup order within a profile

# 05　Save and recover progress

::figure architecture/profiles-en.svg | Two independent profiles for identical content

::include en/v2-preview.md | Saves and recovery

## Give a second player independent progress

Save and exit normally. Press Right in the library, move to Continue and select P2. Start fresh. Switch back to P1 before resuming the first player’s game. A duplicate of the same content remembers the last selected profile too.

# 06　Set up a controller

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

::include en/input.md | Audio settings (v2.0.0)

## Adjust headphones only

With both outputs enabled, select headphones before reducing the volume. Check mute separately. Return to the game, hold Y and press Up or Down. Check the volume overlay.

# 11　Language, display and LEDs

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
