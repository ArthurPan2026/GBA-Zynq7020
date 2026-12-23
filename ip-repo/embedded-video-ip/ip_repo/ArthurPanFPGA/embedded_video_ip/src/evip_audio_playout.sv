`timescale 1ns/1ps
// Single-domain playout boundary. Upstream FIFO exposes its head and fill.
// out_valid is held through backpressure. Control changes only take effect
// on accepted output boundaries, except for explicit link reset.
module evip_audio_playout #(
  parameter integer SEQ_WIDTH=32,
  parameter bit HAS_SEQUENCE=1,
  parameter bit CAN_PAUSE=1,
  parameter bit PRESERVE=0
)(
 input wire clk,rst_n,tick,
 input wire [2:0] command,
 input wire [47:0] head,
 input wire [SEQ_WIDTH-1:0] seq_id,
 input wire available,prefilled,reference_ok,resync_ack,
 output wire pop,flush,paused,drain,needs_sync,
 output reg [47:0] out_data,output reg out_valid,input wire out_ready,
 output reg [31:0] gaps,discarded,silence,missed_ticks,
 output reg [SEQ_WIDTH-1:0] position
);
 localparam [2:0] RUN=0,MUTE=1,PAUSE=2,STOP=3,DISABLE=4;
 wire disabled=command>=DISABLE;
 assign paused=(command==PAUSE) && CAN_PAUSE;
 assign flush=command>=STOP;
 assign drain=flush && !CAN_PAUSE;
 wire active=!paused && !flush;
 reg primed,waiting;
 assign needs_sync=waiting;
 wire [SEQ_WIDTH-1:0] distance=seq_id-position;
 wire late=HAS_SEQUENCE && primed && distance[SEQ_WIDTH-1];
 wire match=!HAS_SEQUENCE || !primed || (distance==0);
 wire room=!out_valid || out_ready;
 wire eligible=active && reference_ok && !waiting && (primed || prefilled);
 wire use_sample=eligible && available && (match || PRESERVE);
 wire discard_late=eligible && available && late && !PRESERVE;
 assign pop=discard_late || (tick && room && use_sample);
 always @(posedge clk) begin
   if(!rst_n) begin
     position<=0; primed<=0; waiting<=0; out_valid<=0; out_data<=0;
     gaps<=0; discarded<=0; silence<=0; missed_ticks<=0;
   end else begin
     if(out_ready) out_valid<=0;
     if(flush) begin position<=0; primed<=0; waiting<=0; end
     else if(waiting && resync_ack) begin waiting<=0; primed<=0; end
     if(discard_late) discarded<=discarded+1'b1;
     if(tick && !disabled) begin
       if(!room) missed_ticks<=missed_ticks+1'b1;
       else begin
         out_valid<=1;
         out_data<=(use_sample && command==RUN) ? head : 48'd0;
         if(use_sample) begin
           primed<=1;
           position<=HAS_SEQUENCE ? seq_id+1'b1 : position+1'b1;
         end else if(active && primed && !waiting) begin
           gaps<=gaps+1'b1;
           if(PRESERVE) primed<=0;
           else if(HAS_SEQUENCE) position<=position+1'b1;
           else waiting<=1;
         end
         if(command!=RUN) silence<=silence+1'b1;
       end
     end
   end
 end
endmodule
