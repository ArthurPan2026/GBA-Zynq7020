# Ten-channel AXI4-Lite LED controller

One 32-bit control word drives four single-color LEDs and two RGB LEDs. Each channel has eight levels. Select steady, blink, chase or breathing for the group. Reset turns all outputs off.

## Light control

Bits [3i+2:3i] of CONTROL set channel i. Channels 0 through 9 map to LD0 through LD3, LD5 red, green and blue, then LD6 red, green and blue. Outputs are active high. PWM runs at about 1526 Hz at 100 MHz. Single-color levels 0 through 6 give duties of 0/8 through 6/8. Level 7 is continuously on. RGB duty is the level divided by 16, capped at 43.75%.

**Mode selection and full-word writes**

| Bits 31 to 30 | Value | Effect |
|---|---|---|
| 00 | 0x00000007 | Only LD0 on |
| 01 | 0x40000FFF | Four single-color LEDs blink with a 0.671 s period |
| 10 | 0xBFFFFFFF | Chase all ten channels at 0.168 s per step |
| 11 | 0xFFFFFFFF | All channels breathe with a 2.684 s period |

Write zero to turn off the outputs. Writes preserve the running phase. STATUS holds outputs in bits 9 to 0, the chase index in bits 13 to 10 and counter bits 27 to 10 in bits 31 to 14. Outputs lag the counter by one clock. Readback reports logic levels only. Writes to STATUS and invalid accesses return SLVERR.

## Vivado integration

Extract `LedController-1.0.0-vivado.zip`. Add `ip_repo` to the Vivado IP repositories, refresh the catalog and select `local.control:peripheral:LedController:1.0`. See `docs/product-guide.md` in the archive for connections and verification.

## Build from source

Run these commands from the source repository with the FPGAFlow docs extra, Python 3.15 and Vivado 2025.2.1 installed.

```sh
fpga-flow validate --suite host
fpga-flow ip docs review
fpga-flow build --stage package --with-deps
```

Host validation checks the source against the contract. The build runs simulation, out-of-context implementation, packaging and import into a separate project. `CLEAN_CONSUMER_PASS` records successful target generation. Verify integrated timing and board behavior in the target system.

Based on an FPGAFlow example. See the [template license](FPGAFlow-LICENSE.txt) and [third-party notices](FPGAFlow-NOTICES.txt).
