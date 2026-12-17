// SPDX-License-Identifier: CERN-OHL-W-2.0
// WS changes one bit before the next MSB. On that edge SD still carries
// the last bit of the previous slot, even for unpadded 16-bit slots.
module ea_serial #(
 parameter integer BITS=24, SLOT=32
)(
 input wire bclk, resetn,
 input wire [47:0] tx, input wire tx_valid, tx_enable, rx_enable, mute,
 output wire take, output reg ws, sd, output reg frame, output reg consumed, starving,
 input wire din, output reg [47:0] rx, output reg rx_valid
);
 localparam integer PAD=SLOT-BITS;
 reg [$clog2(SLOT)-1:0] idx;
 reg [2*SLOT-1:0] shift;
 wire last = &idx;
 wire [2*SLOT-1:0] packed_tx =
    {tx[23 -: BITS], {PAD{1'b0}}, tx[47 -: BITS], {PAD{1'b0}}};
 assign take = last && ws && tx_enable && tx_valid;
 always @(negedge bclk or negedge resetn) begin
   if (!resetn) begin
     idx<='1; ws<=1; sd<=0; frame<=0; shift<=0; consumed<=0; starving<=0;
   end else begin
     frame<=last && ws;
     consumed<=take;
     starving<=last && ws && tx_enable && !tx_valid;
     idx<=idx+1'b1;
     sd<=shift[2*SLOT-1];
     if(last) ws<=~ws;
     if(last && ws) shift<=take && !mute ? packed_tx : '0;
     else shift<=shift<<1;
   end
 end
 reg [2*SLOT-1:0] rec;
 reg prev_ws, armed;
 wire [2*SLOT-1:0] incoming = {rec[2*SLOT-2:0],din};
 always @(posedge bclk or negedge resetn) begin
   if(!resetn) begin
     rec<=0; rx<=0; rx_valid<=0; prev_ws<=1; armed<=0;
   end else begin
     rec<=incoming;
     prev_ws<=ws;
     rx_valid<=0;
     if(prev_ws && !ws) begin
       armed<=rx_enable;
       if(armed && rx_enable) begin
         rx<={incoming[SLOT-1 -: BITS],{(24-BITS){1'b0}},
              incoming[2*SLOT-1 -: BITS],{(24-BITS){1'b0}}};
         rx_valid<=1;
       end
     end
   end
 end
endmodule
