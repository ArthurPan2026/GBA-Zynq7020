# PS software architecture

**English** · [简体中文](../zh-CN/software-architecture.md) · [Home](../../README.md)

Start at `main.c` under `src/ps/app/src/`, then follow the App runtime services. FreeRTOS tasks access devices and shared state through explicit contexts.

## Ownership

| Module | Responsibility |
|---|---|
| App | Boot, assemble contexts, coordinate ROM state and dispatch console commands |
| Common | Shared configuration, types and platform adaptation without application dependencies |
| Gba | AXI-Lite access, snapshots and handshakes using generated registers |
| Rom, Storage, Save | Cartridge detection, files and save recovery scoped to a ROM generation |
| UsbHost, Input | USB transport and [report translation](input.md) |
| Ui | LVGL menu, lists, notifications and settings |
| Video, Vdma | Capture, copy, buffer selection, submission and recovery |
| Hdmi, Audio | Mode, HPD/EDID policy and audio routes |
| Diagnostics | State, counters and fault context with limited synchronous logging |

## Runtime

1. Initialize peripherals and check PL ABI, build ID and capabilities. Use matching hardware and ELF. Scan SD once the menu is ready.
2. App coordinates reset, ROM transfer, cartridge setup and save restoration. Loading state and generation invalidate old requests. Wait for first scanout before switching UI.
3. With display ownership, the video task snapshots a frame, selects a safe buffer and copies it. Recheck bank generation, writer flag and ROM epoch. Count successful submissions only. Recovery and console paths follow the same ownership rules.
4. Diagnostics bound requests to a separate mailbox. The video task accumulates 64-bit copy time and publishes a single-word average. Windows use modular differences. Sampling leaves the serial output lock free.
5. Finish state and save handling, unload the game, release input and restore the menu. Invalidate commands spanning sessions.

## Extending the application

Keep policy in upper layers. Pass minimal context to drivers. Put public headers in `Inc` and implementations in `Src`. Keep commands in their console module and parsing, storage and display in their owners. Specify one writer, initial value, cleanup and read synchronization for new state.

Use `ps_` filenames and `Ps` public functions. Preserve external ABI, callbacks, third-party names and CherryUSB's `g_usbhost_bus`. Include dependencies directly and declare prototypes. Check pointers, lengths and timeouts. Use explicit integer widths and keep optional platform definitions in Common.

## Review

Check lock release, nulls, error paths, callback lifetime, wraparound and stale generations. Build the application after refactoring. Document console compatibility and run the affected host, simulation and board [tests](build-and-test.md).
