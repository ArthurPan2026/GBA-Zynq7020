# Controllers and USB host

**English** · [简体中文](../zh-CN/input.md) · [Home](../../README.md)

## From menu to game

ROM loading clears game keys and short-press buffers. LVGL continues receiving raw controller input. Before releasing core reset, drain pending reports and mask each held source until release, stick centering or trigger return. Other new presses work immediately. Reloading resets the mask. Board buttons use an independent PL path.

Run `python -m unittest discover -s tests/host -p test_input_handoff.py` for handoff, taps, disconnect and reload.

## Device matching

Under `src/ps/app/src/`, UsbHost handles enumeration and transport. Input owns `PsAppInputState`, decodes 20- or 32-byte Xbox 360-style reports and Switch HID reports 0x30, 0x21 and 0x3F. Match Switch profiles first, then known VID/PID pairs, then generic XInput interfaces. Connection, detach and transfer APIs require nonzero generations. Compatibility wrappers assign a generation on connect and stamp queued disconnects and interrupt reports. Stale reports are discarded.

## Default controls

D-pad and left stick beyond the dead zone drive directions. Back maps to Select and Start to Start. LB or LT at threshold drives L. RB or RT at threshold drives R. With `PS_APP_INPUT_MAP_AB_BY_POSITION=0`, bottom A maps to GBA A and right B maps to GBA B. Configure this flag, `PS_APP_INPUT_LSTICK_DEADZONE` and `PS_APP_INPUT_TRIGGER_THRESHOLD` in `Common/Inc/ps_project_config.h`.

## UART

Inspect `usb status` and `input status`. Use `input inject <hex>` to test parsing, send a release report and finish with `input detach`. Injection does not exercise the physical link.

## Hot-plug recovery

Debounce both transitions of `PORTSC.CCS`. Scan the root hub and observe first. Use `PortReset` only after an enumeration timeout with exponential backoff. A stable disconnect without an upper-layer event triggers a delayed logical detach to clear held keys.

Tune these values in `Common/Inc/ps_project_config.h`.

- `PS_APP_USBHOST_CONNECT_DEBOUNCE_TICKS`
- `PS_APP_USBHOST_DISCONNECT_DEBOUNCE_TICKS`
- `PS_APP_USBHOST_ENUM_OBSERVE_TICKS`
- `PS_APP_USBHOST_SCAN_RETRY_TICKS`
- `PS_APP_USBHOST_STALE_DETACH_TICKS`
- `PS_APP_USBHOST_ENUM_RETRY_COOLDOWN_BASE_TICKS`
- `PS_APP_USBHOST_ENUM_RETRY_COOLDOWN_MAX_TICKS`

## Add a device

1. Register VID/PID, interface mask, capabilities and timing in `Input/Drivers/ps_app_input_profile.c`.
2. Reuse a parser or register operations in `ps_app_input_driver.c` with decoding in the protocol module.
3. Add matching, policy, timing and valid report cases to `tests/host/ps/test_input_driver_registry.c`. Run host regression and physically reconnect the device.
