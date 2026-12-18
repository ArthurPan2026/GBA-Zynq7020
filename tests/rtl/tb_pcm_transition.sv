`timescale 1ns/1ps
module tb_pcm_transition;
  bit clk, rst_n, tick, stop;
  logic signed [15:0] l=32767,r=-32768;
  wire signed [15:0] ol,orr;
  always #5 clk = !clk;
  gba_pcm_transition dut(clk,rst_n,tick,stop,l,r,ol,orr);
  task automatic check_gain(input integer gain, input integer a,b);
    if ($signed(ol) !== ((a*gain)>>>8) || $signed(orr) !== ((b*gain)>>>8))
      $fatal(1,"gain=%d out=%d,%d expected inputs=%d,%d",gain,ol,orr,a,b);
  endtask
  task automatic frame;
    tick=1; @(negedge clk); tick=0; repeat(3) @(negedge clk);
  endtask
  initial begin
    repeat(3) @(negedge clk); check_gain(0,0,0); rst_n=1;
    for (int i=1;i<=256;i++) begin frame(); check_gain(i,32767,-32768); end
    l=-3; r=1; repeat(2) @(negedge clk); check_gain(256,-3,1);
    l=32767; r=-32768; frame(); check_gain(256,32767,-32768);
    stop=1; l=-32768; r=32767; @(negedge clk); stop=0;
    repeat(25) @(negedge clk); check_gain(256,32767,-32768);
    for (int i=255;i>=0;i--) begin
      stop=(i==17 || i==120); frame(); check_gain(i,32767,-32768);
    end
    for (int i=1;i<=79;i++) begin frame(); check_gain(i,-32768,32767); end
    stop=1; l=0; r=0;
    for (int i=78;i>=0;i--) begin frame(); check_gain(i,-32768,32767); end
    repeat(300) begin frame(); check_gain(0,0,0); end
    stop=0; l=123; r=-456; repeat(300) frame(); check_gain(256,123,-456);
    rst_n=0; @(negedge clk); check_gain(0,0,0);
    $display("TEST_PASS: stereo transition pulse, reversal, hold, unity, reset");
    $finish;
  end
endmodule
