# 01   Prepare the board

::figure architecture/boot-en.svg | Choose the card by boot source

Use a Zybo Z7-20, a microSD card with a FAT32 first partition, a USB gamepad and an HDMI display. No FPGA tools are required.

> Back up the entire card before an upgrade. Version 2.0.0 does not automatically import older states, saves or settings. Keep the old image with its original card.

With power off, connect HDMI TX to your display and the controller or receiver to USB Host. Select the matching input on the display.

# 02   Prepare the card

Download BOOT.BIN from the [v2.0.0 release](https://github.com/ArthurPan2026/GBA-Zynq7020/releases/tag/v2.0.0). Place it directly in the FAT32 root. Use legally obtained, uncompressed .gba files.

```
SD
├── BOOT.BIN
└── games
    └── Demo.gba
```

The image is {{release.boot_bytes}} bytes. Compare the PowerShell result with SHA256SUMS.

```
Get-FileHash .\BOOT.BIN -Algorithm SHA256
```

Back up and remove any external boot.rom from the root for the built-in BIOS. Select SD boot with power off and insert the card.

> A board already booting v2.0.0 from QSPI can use a supported FAT32 or exFAT data card. Replacing the SD image does not update QSPI. A single exFAT partition cannot boot this system.

# 03   Start a game

::figure captures/en-library.png | Library at 720p60 on PIXEL GBA v2.0.0

Power on and let the library scan finish. Release the controls before confirming any controller prompt. Press Y and choose Language to change the interface. Fresh settings start in English.

| Control | Action |
|---|---|
| Up, Down | Select a game |
| LB, RB | Turn pages |
| Left | Switch views |
| Right | Launch options |
| A | Confirm or start |
| B | Back |
| Y | System settings in the library |

Select a game and press A. To skip a previous exit snapshot, choose Start fresh. The cartridge save remains available.

# 04   Picture and sound

::figure captures/en-system.png | Press Y in the library to open settings

Start with automatic display selection. For manual output try 720p60. The 1080p60 implementation has a known serializer timing exception.

Open Audio settings in the library. Choose headphones, HDMI or both. Lower the headphone volume before listening. Hold Y and press Up or Down in a game. The shortcut targets headphones by default in dual mode. Check mute separately.

In classic mode LD5 flashes amber twice on disconnect. Blue, cyan and a brief green indicate detection, waiting for a frame and frame output. Verify the picture on the actual display.

# 05   Save and exit

Save inside the game first. Hold Y, then hold START for 1.5 seconds. Release early to cancel. Alternatively hold BTN4 and BTN5 together for two seconds.

> Wait for the library and for writes to finish before switching off. LD6 shows amber while writing and red on a storage fault when indicators are active.

Auto-resume is enabled by default. A normal exit attempts to preserve the running state. Press A next time to resume a valid exit snapshot. Otherwise start normally and load the in-game save.

# 06   Quick recovery

| Symptom | Action |
|---|---|
| No picture | Verify the SD selector, FAT32 root, BOOT.BIN and HDMI TX. Hold BTN4 and BTN5 at boot for VGA-resolution DVI recovery |
| Empty list | Use nonempty .gba files up to 32 MiB under games. Press X to scan again |
| No input | Use SW2 for settings, BTN2 and BTN1 to move, SW0 to confirm, SW1 to return |
| Write error | Stay powered and reconnect the original card. Wait for identity checks |

[Report an issue](https://github.com/ArthurPan2026/GBA-Zynq7020/issues) with the firmware version, boot source and last successful step. Keep game files private.
