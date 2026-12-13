// SPDX-License-Identifier: CERN-OHL-W-2.0
// 0: 12.288 MHz external, 1: 100 MHz PLL pair, 2: 100 MHz fractional MMCM.
module ea_clock #(parameter SOURCE=1)(
 input wire refclk, resetn, output wire clk, locked);
 generate if (SOURCE==0) begin : ext
   assign clk=refclk;
   assign locked=resetn;
 end else if (SOURCE==1) begin : pair
   wire fb1, fb2, mid_raw, mid, raw, lock1, lock2;
   PLLE2_BASE #(.CLKIN1_PERIOD(10.0),.CLKFBOUT_MULT(12),.CLKOUT0_DIVIDE(25))
    first(.CLKIN1(refclk),.CLKFBIN(fb1),.CLKFBOUT(fb1),.CLKOUT0(mid_raw),
          .LOCKED(lock1),.PWRDWN(1'b0),.RST(!resetn));
   BUFG bridge(.I(mid_raw),.O(mid));
   PLLE2_BASE #(.CLKIN1_PERIOD(20.833333),.CLKFBOUT_MULT(32),.CLKOUT0_DIVIDE(125))
    second(.CLKIN1(mid),.CLKFBIN(fb2),.CLKFBOUT(fb2),.CLKOUT0(raw),
           .LOCKED(lock2),.PWRDWN(1'b0),.RST(!lock1 || !resetn));
   BUFG output_buf(.I(raw),.O(clk));
   assign locked=lock1 && lock2;
 end else begin : frac
   wire fb, raw;
   MMCME2_BASE #(.CLKIN1_PERIOD(10.0),.CLKFBOUT_MULT_F(48.0),.DIVCLK_DIVIDE(5),
                  .CLKOUT0_DIVIDE_F(78.125))
    synth(.CLKIN1(refclk),.CLKFBIN(fb),.CLKFBOUT(fb),.CLKOUT0(raw),
          .LOCKED(locked),.PWRDWN(1'b0),.RST(!resetn));
   BUFG output_buf(.I(raw),.O(clk));
 end endgenerate
endmodule
