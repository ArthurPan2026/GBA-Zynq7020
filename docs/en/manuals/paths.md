## Object address and serializer period

At 720p60 the worst setup path runs from ty_reg[0] in igba_drawer_obj to pixeladdr_pre_1_reg/A[23] on a DSP48E1. The clk_fpga_1 period is 10 ns. Three CARRY4, two LUT2 and one LUT6 cells form the six logic levels.

| Data path | Delay | Share |
|---|---|---|
| Logic | 1.807 ns | 34.008% |
| Routing | 3.506 ns | 65.992% |
| Total | 5.313 ns | 100% |

Subtracting data delay from the period leaves 4.687 ns before clock paths and endpoint requirements. Reported setup slack is 0.503 ns. Examine placement near the multiplier and verify address alignment before inserting pipeline stages.

At 1080p60 one failing endpoint is u_clock_serdes/serializer_master/CLK. The OSERDESE2 requires 1.667 ns and receives 1.347 ns, leaving −0.320 ns. Changes to object drawing cannot remove this cell constraint. See 720p60.txt and 1080p60.txt in the evidence archive.
