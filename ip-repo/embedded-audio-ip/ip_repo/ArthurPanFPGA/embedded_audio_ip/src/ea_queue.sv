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
 assign valid=|level;
 wire drop_head=valid && pop;
 assign ready=level<DEPTH || drop_head;
 wire store=push && ready;
 generate if(DEPTH>=128) begin : block_fifo
   // Synchronous next-head read. Bypass collisions on empty insertion
   // and replacement of a single word, independent of RAM write mode.
   (* ram_style="block" *) reg [47:0] mem[0:DEPTH-1];
   reg [47:0] read_data,bypass_data;
   reg bypass;
   wire [W-1:0] next_rd=rd+drop_head;
   always @(posedge clk) begin
     if(resetn && store) mem[wr]<=data;
     read_data<=mem[next_rd];
     bypass<=store && (wr==next_rd);
     bypass_data<=data;
   end
   assign head=bypass?bypass_data:read_data;
 end else begin : small_fifo
   (* ram_style="distributed" *) reg [47:0] mem[0:DEPTH-1];
   always @(posedge clk) if(resetn && store) mem[wr]<=data;
   assign head=mem[rd];
 end endgenerate
 always @(posedge clk) begin
   if(!resetn) begin wr<=0; rd<=0; level<=0; end
   else begin
     if(store) wr<=wr+1'b1;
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
