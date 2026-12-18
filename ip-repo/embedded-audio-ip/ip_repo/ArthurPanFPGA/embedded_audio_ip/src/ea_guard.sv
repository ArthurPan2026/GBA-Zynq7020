// SPDX-License-Identifier: CERN-OHL-W-2.0
// All decisions are local to aclk. One step per physical frame, even if
// the PS has stopped running. No gain or watermark bus crosses domains.
module ea_guard #(parameter integer DEPTH=32)(
 input wire clk,up,run,safe,soft_mute,ramp_en,tick,arriving,
 input wire [15:0] level,target,
 output reg [15:0] gain,
 output reg filled,low,
 output wire quiet);
 localparam integer HIGH=DEPTH*3/4;
 localparam integer LOW=DEPTH/2;
 // Finish a forced fade before the last four words. At 1024 frames the
 // emergency step is 65, compared with 64 for a normal fade.
 localparam integer FALL=(32768+LOW-5)/(LOW-4);
 reg [1:0] zeros;
 wire [15:0] goal=(safe && (!run || !filled || low || soft_mute))?0:target;
 wire [16:0] rising={1'b0,gain}+17'd64;
 wire [16:0] falling={1'b0,gain}-17'd64;
 wire [16:0] emergency={1'b0,gain}-FALL;
 assign quiet=&zeros;
 always @(posedge clk) begin
   if(!up) begin
     gain<=0;filled<=0;low<=0;zeros<=0;
   end else begin
     if(!safe || !run) begin filled<=0;low<=0;end
     else if(level>=HIGH) begin filled<=1;low<=0;end
     else if(level==0) begin filled<=0;low<=1;end
     // Drain the tail when the source stops. If it resumes at the
     // playback rate, pause consumption to rebuild the missing reserve.
     else if(low && quiet && arriving) filled<=0;
     else if(level<=LOW) low<=1;
     if(!safe && !ramp_en) gain<=target;
     // Raw idle may have left unity gain in the accumulator. Preload
     // can complete faster than one audio tick, so clear it on aclk.
     else if(safe && (!run || !filled)) gain<=0;
     else if(tick) begin
       if(safe && low) gain<=emergency[16]?0:emergency[15:0];
       else if(rising<goal) gain<=rising[15:0];
       else if(!falling[16] && falling>goal) gain<=falling[15:0];
       else gain<=goal;
     end
     if(gain!=0 || goal!=0) zeros<=0;
     else if(tick && !quiet) zeros<=zeros+1'b1;
   end
 end
`ifdef FORMAL
 reg past_valid=0;
 always @(posedge clk) begin
   past_valid<=1;
   if(!past_valid) assume(!up);
   assume(target<=32768);
   if(past_valid) begin
     assert(gain<=32768);
     if(!$past(up)) assert(!filled && !low && !gain);
     if($past(up && run && safe)) begin
       if($past(filled && !tick)) assert(gain==$past(gain));
       if($past(level==0)) assert(!filled && low);
       if($past(level>=HIGH)) assert(filled && !low);
       if($past(low || soft_mute || !filled)) assert(gain<=$past(gain));
       assert({1'b0,gain}<={1'b0,$past(gain)}+17'd64);
     end
   end
 end
`endif
endmodule
