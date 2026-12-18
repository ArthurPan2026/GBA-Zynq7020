// SPDX-License-Identifier: CERN-OHL-W-2.0
// Q15 gain with nine extra fractional bits. A new request starts at
// the current audible value. The exact endpoint is reached in 256/512
// ticks, independent of the phase of the bus write.
module ea_envelope #(parameter integer DEPTH=32)(
 input wire clk,up,tick,flush,low,slow,
 input wire [15:0] target,
 output wire [15:0] gain);
 reg [24:0] pos;
 reg [15:0] dest,brake;
 reg signed [16:0] step;
 reg braking;
 assign gain=pos[24:9];
 // Separate the request calculation from the audio-rate accumulator.
 // A write coincident with tick takes effect on the following frame.
 wire signed [16:0] delta=$signed({1'b0,target})-$signed({1'b0,gain});
 wire small_delta=delta>=-17'sd16384 && delta<=17'sd16384;
 wire [24:0] goal={dest,9'b0};
 wire signed [25:0] next_value=$signed({1'b0,pos})+step;
 wire reached=step[16] ? next_value<=$signed({1'b0,goal}) :
                           next_value>=$signed({1'b0,goal});
 // A quarter queue gives at least four frames of reserve, including
 // the forward mailbox. Latch the rate once, never decay asymptotically.
 localparam SHIFT=$clog2(DEPTH)-2;
 wire [15:0] fall=braking ? brake : ((gain+(DEPTH/4-1))>>SHIFT);
 always @(posedge clk) begin
   if(!up || flush) begin
     pos<=0; dest<=0; step<=0; brake<=0; braking<=0;
   end else if(low) begin
     if(tick) begin
       braking<=1;
       brake<=fall;
       pos<=(gain<=fall) ? 0 : {gain-fall,9'b0};
     end
   end else if(dest!=target || braking) begin
     braking<=0;
     dest<=target;
     pos<={gain,9'b0};
     step<=(!slow && small_delta) ? (delta<<<1) : delta;
   end else if(tick) begin
     pos<=reached ? goal : next_value[24:0];
   end
 end
`ifdef FORMAL
 reg past_valid=0;
 always @(posedge clk) begin
   past_valid<=1;
   if(!past_valid) assume(!up);
   assume(target<=32768);
   if(past_valid) begin
     assert(pos<={16'd32768,9'b0});
     assert(dest<=32768 && step<=32768 && step>=-32768);
     if(!braking && pos!=goal)begin
       if(pos<goal) assert(step>0);
       else assert(step<0);
     end
     if(!$past(up) || $past(flush)) assert(!pos);
     else if(!$past(tick)) assert(gain==$past(gain));
     else if($past(low)) assert(gain<=$past(gain));
     else begin
       if($past(target)>= $past(gain))
         assert(gain>=$past(gain) && gain<=$past(target));
       else assert(gain<=$past(gain) && gain>=$past(target));
       assert({1'b0,gain}<={1'b0,$past(gain)}+17'd64);
       assert({1'b0,$past(gain)}<={1'b0,gain}+17'd64);
     end
   end
 end
`endif
endmodule
