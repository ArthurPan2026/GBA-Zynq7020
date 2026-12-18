// SPDX-License-Identifier: CERN-OHL-W-2.0
// Commands are accepted on aclk; ack identifies the last completed command.
// Only valid zero-gain words that finished BOTH slots count toward drain.
module ea_output_ctrl #(parameter integer RATE=48000)(
 input wire clk,up,enabled,run,allow,filled,low,primed,tick,done_zero,
 input wire transport_error,timeout_error,at_zero,
 input wire [7:0] open_ms,
 input wire [9:0] command,
 input wire submit,
 output wire valid_cmd, audible, pin,
 output wire [31:0] status,
 output reg [1:0] reason);
 localparam [2:0] CLOSED=0, PRIME=1, WARM=2, PLAY=3, DRAIN=4, SETTLE=5, HOLD=6, FAULT=7;
 reg [2:0] state;
 reg [7:0] ack,tag;
 reg [1:0] zeros;
 reg [11:0] timer;
 reg permit,closing;
 wire bad=transport_error || timeout_error;
 wire [1:0] op=command[1:0];
 wire quiet=zeros>=2;
 wire ready=primed && filled && !low;
 wire busy=state==PRIME || state==WARM || state==DRAIN || state==SETTLE;
 wire duplicate=command[9:2]==tag;
 wire opening=op==1;
 wire close_req=op==3;
 assign valid_cmd=enabled && up && run && !bad && state!=FAULT &&
   op!=0 && (!opening || allow) && !duplicate &&
   (!busy || (close_req && !closing && state!=SETTLE));
 assign pin=up && enabled && run && permit && !bad;
 assign audible=state==PLAY && pin && allow;
 assign status={16'b0,ack,1'b0,permit,state==CLOSED,quiet,busy,state};
 // open_ms limited to 0..15 by AXI. One extra tick guarantees a full
 // interval if the register access coincides with a frame boundary.
 localparam integer PER_MS=RATE/1000;
 wire [11:0] warm_frames=open_ms[3:0]*PER_MS;
 always @(posedge clk or negedge up) begin
   if(!up) begin
     state<=CLOSED; permit<=0; timer<=0; zeros<=0; closing<=0;
     ack<=0; tag<=0; reason<=0;
   end else if(!enabled || !run) begin
     state<=CLOSED; permit<=0; timer<=0; zeros<=0; closing<=0;
     ack<=0; tag<=0; reason<=0;
   end else if(bad || state==FAULT) begin
     state<=FAULT; permit<=0; zeros<=0;
     if(!reason) reason<=transport_error ? 1 : 2;
   end else begin
     if(!at_zero || (tick && !done_zero)) zeros<=0;
     else if(tick && !(&zeros)) zeros<=zeros+1'b1;
     if(submit && valid_cmd) begin
       tag<=command[9:2]; closing<=close_req; zeros<=0;
       if(opening) begin
         if(state==PLAY) ack<=command[9:2];
         else state<=PRIME;
       end else state<=DRAIN;
     end else if(!allow && (state==PLAY || state==WARM || state==PRIME || state==HOLD)) begin
       state<=DRAIN; closing<=1; zeros<=0;
     end else case(state)
       PRIME: if(ready && quiet) begin
         permit<=1; timer<=warm_frames; state<=WARM;
       end
       WARM: if(!ready) begin permit<=0; state<=PRIME; end
             else if(tick) begin
               if(timer==0) begin state<=PLAY; ack<=tag; end
               else timer<=timer-1'b1;
             end
       PLAY: if(!primed) begin permit<=0; state<=PRIME; end
       DRAIN: if(quiet && at_zero) begin
         if(closing || !allow) begin
           permit<=0; timer<=10*PER_MS; state<=SETTLE;
         end else begin state<=HOLD; ack<=tag; end
       end
       SETTLE: if(tick) begin
         if(timer==0) begin state<=CLOSED; ack<=tag; closing<=0; end
         else timer<=timer-1'b1;
       end
       default: ;
     endcase
   end
 end
`ifdef FORMAL
 reg past_valid=0;
 always @(posedge clk) begin
   past_valid<=1;
   if(!past_valid) assume(!up);
   if(past_valid) begin
     if(!up || !enabled || !run || bad) assert(!pin);
     if(state==FAULT || state==CLOSED || state==SETTLE) assert(!permit);
     if(audible) assert(pin && state==PLAY && allow);
     if(permit && !$past(permit)) assert($past(state==PRIME && ready && quiet));
     if(state==SETTLE && $past(state)!=SETTLE)
       assert($past(state==DRAIN && quiet && at_zero));
     if(quiet && !$past(quiet)) assert($past(tick && done_zero && at_zero));
     if($past(up && enabled && run && bad) && up) assert(state==FAULT);
   end
 end
`endif
endmodule
