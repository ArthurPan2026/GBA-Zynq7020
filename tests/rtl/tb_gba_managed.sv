// SPDX-License-Identifier: CERN-OHL-W-2.0
`timescale 1ns/1ps
module tb_gba_managed;
 reg clk=0,refclk=0,rst=1,started=0,send=0;
 always #5 clk=!clk;
 always #40.6901 refclk=!refclk;
 reg [9:0] cmd=0;
 wire [47:0] tx,tap;
 wire ready,valid,tick,up,overflow,pin,mon,accept,serial;
 wire [31:0] status;
 wire [3:0] errors;
 reg [15:0] wave=0;
 reg [47:0] history[0:63];
 integer put=0,take=0,heard=0;
 always @(posedge clk) begin
   if(!rst) started<=0;
   else if(ready) started<=1;
   if(tick) wave<=wave+16'd1301;
   if(up && valid && ready)begin history[put%64]<=tx;put<=put+1;end
   if(up && mon)begin
     if(put==take || tap!==history[take%64])$fatal(1,"HDMI PCM mismatch");
     take<=take+1;
   end
   if(up && (overflow || errors!=0))$fatal(1,"audio fault");
   if(pin && serial) heard<=1;
 end
 gba_pcm_audio_axis #(.CLEAN(1),.FIFO_DEPTH(16)) source(
    clk,rst,started?tick:ready,wave,~wave,tx,valid,ready,overflow);
 ea_engine #(.CLOCK_SOURCE(0),.DEPTH(32),.RX_DEPTH(16),.MON_DEPTH(32)) audio(
    .aclk(clk),.aresetn(rst),.audio_ref_clk(refclk),.control(8'h49),.gain(16'd734),
    .tx_data(tx),.tx_valid(valid),.tx_ready(ready),.rx_ready(1'b1),.rx_sdata(1'b0),
    .mon_data(tap),.mon_valid(mon),.mon_ready(1'b1),.tx_sdata(serial),
    .sample_ce(tick),.up(up),.fault(errors),.codec_muten(pin),
    .out_cfg(6'd9),.out_cmd(cmd),.out_submit(send),.out_valid(accept),.out_status(status));
 task request(input [9:0] c);
 begin
   @(negedge clk);cmd=c;send=1;#1;if(!accept)$fatal(1,"reject");
   @(negedge clk);send=0;wait(status[15:8]==c[9:2]);
 end endtask
 initial begin
   #3 rst=0;#111 rst=1;
   wait(take>40); if(pin||heard)$fatal(1,"early start");
   request(5);repeat(280)@(posedge tick);
   if(!heard)$fatal(1,"no playback");
   request(10);if(!pin||!status[4])$fatal(1,"hold");
   request(13);repeat(50)@(posedge tick);request(19);
   if(pin || take<1000 || put-take>36)$fatal(1,"close broke monitor");
   $display("TEST_PASS: managed GBA CLEAN=1, %d monitor frames",take);$finish;
 end
 initial #65000000 $fatal(1,"timeout");
endmodule
