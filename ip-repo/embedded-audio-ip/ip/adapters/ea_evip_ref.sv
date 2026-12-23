// SPDX-License-Identifier: CERN-OHL-W-2.0
// Qualify sample_ce from the I2S feedback mailbox, independently of PCM READY.
// Shared 100 MHz control/PCM clock. Disable on a detected transport fault.
module ea_evip_ref #(
 parameter integer HZ=48000, CLK_HZ=100000000
)(
 input wire aclk, aresetn, enable, sample_ce,
 output wire audio_ref_ce, output reg audio_ref_valid,
 output reg lost
);
 localparam integer MAX_PERIOD=(CLK_HZ*3)/(HZ*2), MIN_PERIOD=CLK_HZ/(HZ*2);
 localparam integer W=$clog2(MAX_PERIOD+1);
 reg [W-1:0] age;
 reg [2:0] good;
 reg seen;
 wire plausible=age>=MIN_PERIOD-1 && age<MAX_PERIOD;
 assign audio_ref_ce=aresetn && enable && audio_ref_valid && sample_ce && plausible;
 always @(posedge aclk) begin
   if(!aresetn || !enable) begin
     age<=0; good<=0; seen<=0; audio_ref_valid<=0; lost<=0;
   end else if(sample_ce) begin
     seen<=1; age<=0;
     if(!seen || !plausible) begin
       if(audio_ref_valid) lost<=1;
       good<=0; audio_ref_valid<=0;
     end else if(!audio_ref_valid) begin
       if(good==3) audio_ref_valid<=1;
       else good<=good+1'b1;
     end
   end else if(age==MAX_PERIOD-1) begin
     if(audio_ref_valid) lost<=1;
     seen<=0; good<=0; audio_ref_valid<=0;
   end else age<=age+1'b1;
 end
`ifdef FORMAL
 reg past_ok=0;
 always @(posedge aclk) begin
   past_ok<=1;
   if(!past_ok) assume(!aresetn);
   if(past_ok) begin
     assert(!audio_ref_ce || (audio_ref_valid && sample_ce && enable && aresetn));
     if(!$past(aresetn && enable)) assert(!audio_ref_valid && !lost);
     if($past(aresetn && enable && lost)) assert(lost);
     if($past(aresetn && enable && audio_ref_valid &&
              ((!sample_ce && age==MAX_PERIOD-1) || (sample_ce && !plausible))))
       assert(lost && !audio_ref_valid);
     if(audio_ref_valid) assert(seen && good==3);
   end
 end
`endif
endmodule
