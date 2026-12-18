`timescale 1ns/1ps
module tb_gba_audio_safe;
  bit clk, refclk, started, stop;
  reg resetn=1;
  reg [7:0] control=0;
  always #5 clk=!clk;
  always #40.690104 refclk=!refclk;
  wire ready, tick, valid, overflow, up, commit, unmute, monitor_valid;
  wire [3:0] fault;
  wire [15:0] l,r,fill;
  wire [47:0] tx,monitor,played;
  wire [18:0] guard;
  wire ce=started ? tick : ready;
  always @(posedge clk) if(!resetn) started<=0; else if(ready) started<=1;
  logic signed [15:0] left=32767;
  gba_pcm_transition env(clk,resetn,tick,stop,left,~left,l,r);
  gba_pcm_audio_axis #(.CLEAN(1)) adapter(clk,resetn,ce,l,r,tx,valid,ready,overflow);
  ea_engine #(.CLOCK_SOURCE(0),.BITS(24),.SLOT(32),.DEPTH(32),.RX_DEPTH(16),.MON_DEPTH(32)) audio(
    .aclk(clk),.aresetn(resetn),.audio_ref_clk(refclk),.control(control),.gain(16'd20675),
    .tx_data(tx),.tx_valid(valid),.tx_ready(ready),.rx_ready(1'b1),.rx_sdata(1'b0),
    .mon_data(monitor),.mon_valid(monitor_valid),.mon_ready(1'b1),.committed(played),
    .sample_ce(tick),.up(up),.tx_commit(commit),.fault(fault),.codec_muten(unmute),
    .out_cfg(6'd0),.out_cmd(10'd0),.out_submit(1'b0),
    .guard_state(guard),.tx_fill(fill));
  int commits, samples, nonzero, muted_audio, ticks;
  reg [47:0] expected;
  always @(posedge clk) if(up) begin
    if (overflow || fault!==0 || guard[15:0]>20675 || fill>32)
      $fatal(1,"transport fault %h guard %h fill %d",fault,guard,fill);
    if(tick) begin
      ticks++;
      if(commits>0 && !commit) $fatal(1,"missing commit");
      if(ticks%24==0) left<=~left;
    end
    if(commit) begin commits++; expected<=played; end
    if(monitor_valid) begin
      if(monitor!==expected || ^monitor===1'bx) $fatal(1,"monitor mismatch");
      samples++;
      if(monitor!=0) begin
        nonzero++;
        if(!unmute && control[2]) muted_audio++;
      end
    end
  end
  initial begin
    #1 resetn=0; #110 resetn=1;
    wait(up); repeat(10000) @(negedge clk);
    control=8'h45;
    wait(commits==310); @(negedge clk);
    if(unmute || !guard[18] || muted_audio==0) $fatal(1,"muted startup");
    control=8'h49;
    wait(commits==700); @(negedge clk);
    if(!unmute || guard[15:0]!=20675) $fatal(1,"unmute");
    stop=1; @(negedge clk); stop=0;
    wait(commits==1300); @(negedge clk); control=8'h4d;
    wait(commits==1700); repeat(10) @(negedge clk);
    if(!guard[18] || unmute || samples!=commits || nonzero<1000)
      $fatal(1,"soft mute %h samples=%d nz=%d",guard,samples,nonzero);
    $display("TEST_PASS: safe commits=%d nonzero=%d analog_muted_nonzero=%d",commits,nonzero,muted_audio);
    $finish;
  end
  initial #40000000 $fatal(1,"timeout");
endmodule
