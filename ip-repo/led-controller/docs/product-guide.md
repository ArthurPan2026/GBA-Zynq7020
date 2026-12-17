# Ten-channel AXI4-Lite LED controller

## Function and operating limits

This guide applies to LedController 1.0.0.

One 32-bit control word drives four single-color LEDs and two RGB LEDs. Each channel has eight levels. Select steady, blink, chase or breathing for the group. Reset turns all outputs off.

![Read and write channels, write commit condition and register data path](interface.svg)

Write address and data can arrive in either order. The peripheral captures each independently. On the next rising edge with both pending flags set, it commits the request and issues the response. One read and one write can be outstanding concurrently.

## Zybo Z7-20 connections

**Active-high outputs and package pins**

| Channels | Board labels | Pins in ascending channel order |
|---|---|---|
| 0 to 3 | LD0 to LD3 | M14, M15, G14, D18 |
| 4 to 6 | LD5 red, green, blue | Y11, T5, Y12 |
| 7 to 9 | LD6 red, green, blue | V16, F17, M17 |

The demo PLL derives 100 MHz from the 125 MHz input on K17. Use LVCMOS33. Recheck pin assignments and electrical constraints when targeting another board.

<!-- pagebreak -->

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

## Clock and reset

Drive `s_axi_aclk` at 100 MHz. The rising edge samples the active-low synchronous reset `s_axi_aresetn`. Reset clears the register and discards incomplete transactions. Keep requests inactive during reset.

## Register map

Offsets are in bytes relative to the peripheral base address. The register occupies bits `[31:0]`.

**Register offset, access and reset value**

| Offset | Register | Access | Reset value |
|---|---|---|---|
| `0x00` | CONTROL | RW | `0x00000000` |
| 0x04 | STATUS | RO | 0x00000000 |

`WSTRB[i]` enables writes to bits `[8i+7:8i]`. A read address accepted on the write commit edge returns the previous value. Invalid reads return zero data. Invalid writes leave the register unchanged.

<!-- pagebreak -->

## Port definitions

Directions are relative to the IP.

**Port directions, widths and functions**

| Port | Direction | Bits | Function |
|---|---|---|---|
| `s_axi_aclk` | IN | 1 | Interface clock |
| `s_axi_aresetn` | IN | 1 | Active-low reset |
| `s_axi_awaddr` | IN | 12 | Write address |
| `s_axi_awprot` | IN | 3 | Write protection, ignored |
| `s_axi_awvalid` | IN | 1 | Write address valid |
| `s_axi_awready` | OUT | 1 | Write address ready |
| `s_axi_wdata` | IN | 32 | Write data |
| `s_axi_wstrb` | IN | 4 | Byte write enables |
| `s_axi_wvalid` | IN | 1 | Write data valid |
| `s_axi_wready` | OUT | 1 | Write data ready |
| `s_axi_bresp` | OUT | 2 | Write response |
| `s_axi_bvalid` | OUT | 1 | Write response valid |
| `s_axi_bready` | IN | 1 | Write response ready |
| `s_axi_araddr` | IN | 12 | Read address |
| `s_axi_arprot` | IN | 3 | Read protection, ignored |
| `s_axi_arvalid` | IN | 1 | Read address valid |
| `s_axi_arready` | OUT | 1 | Read address ready |
| `s_axi_rdata` | OUT | 32 | Read data |
| `s_axi_rresp` | OUT | 2 | Read response |
| `s_axi_rvalid` | OUT | 1 | Read response valid |
| `s_axi_rready` | IN | 1 | Read response ready |
| led | OUT | 10 | Active-high PWM outputs |

<!-- pagebreak -->

## Integration and troubleshooting

Connect the AXI4-Lite manager and peripheral to the same clock domain. Translate addresses to byte offsets from the assigned base. The peripheral ignores protection attributes. Enforce access policy in the system.

**Diagnosing bus responses**

| Observation | First check | Recovery condition |
|---|---|---|
| No write response | Check AW and W handshakes separately | Both items captured and previous response accepted |
| Read data unchanged | Inspect `RVALID` and `RREADY` | Accept the pending response before requesting another read |
| `SLVERR` returned | Inspect the low 12 address bits at the peripheral | Retry with a valid byte offset |

## Byte-write verification

1. Write `0x11223344` at the valid offset with `WSTRB = 0xF`. Wait for the write response.
2. Write `0xAABBCCDD` with `WSTRB = 0x5`. Verify that both writes return `OKAY`.
3. Read the register. Expect `0x11BB33DD`. If the value differs, check byte order and response handshakes.

## Verification scope

Simulation checks 1280 channel, level and phase combinations, all four modes, both write channel orders, partial writes, stalled responses, invalid offsets and reset.

The reference target uses Vivado 2025.2.1 and `xc7z020clg400-1`. Out-of-context analysis covers internal timing only. Apply system clock and I/O constraints, review integrated timing and verify the target hardware.
