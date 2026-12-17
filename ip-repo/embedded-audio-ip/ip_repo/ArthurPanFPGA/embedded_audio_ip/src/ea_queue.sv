// SPDX-License-Identifier: CERN-OHL-W-2.0
// Same-clock queue. Replacement on full + pop is allowed.
module ea_queue #(parameter DEPTH=32)(
 input wire clk,resetn, push, pop,
 input wire [47:0] data, output wire [47:0] head,
 output wire ready, valid,
 output reg [$clog2(DEPTH):0] level
);
 localparam W=$clog2(DEPTH);
 reg [W-1:0] wr,rd;
 (* ram_style="distributed" *) reg [47:0] mem[0:DEPTH-1];
 assign head=mem[rd];
 assign valid=|level;
 wire drop_head=valid && pop;
 assign ready=level<DEPTH || drop_head;
 wire store=push && ready;
 always @(posedge clk) begin
   if(!resetn) begin wr<=0; rd<=0; level<=0; end
   else begin
     if(store) begin mem[wr]<=data; wr<=wr+1'b1; end
     if(drop_head) rd<=rd+1'b1;
     case ({store,drop_head})
       2'b10:level<=level+1'b1;
       2'b01:level<=level-1'b1;
       default:level<=level;
     endcase
   end
 end
`ifdef FORMAL
 reg past_ok=0;
 always @(posedge clk) begin
   past_ok<=1;
   if(!past_ok) assume(!resetn);
   if(past_ok) begin
     assert(level<=DEPTH);
     if($past(resetn && valid && !pop)) assert(head==$past(head));
     if(!$past(resetn)) assert(level==0);
     else assert(level==$past(level)+$past(store)-$past(drop_head));
   end
 end
`endif
endmodule
