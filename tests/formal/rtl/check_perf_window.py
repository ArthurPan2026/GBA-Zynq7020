"""Exercise the actual monitor block without elaborating the full Zynq platform."""
import subprocess
import os
from pathlib import Path

root = Path(__file__).resolve().parents[3]
rtl = (root / "src/rtl/top/zynq_gba_top.v").read_text()
monitor = rtl[rtl.index("  wire perf_active ="):rtl.index("\n  end\n",rtl.index("  wire perf_active ="))+7]
out = root / "build/perf1212-window"
out.mkdir(parents=True, exist_ok=True)
prefix = """
module window(input clk_100, rst_n, input [23:0] perf_events,
    input [31:0] w_core_cfg_ctrl, cycles_missing, fbcap_frame_seq, rom_epoch_core,
    input perf_snap_dst_valid, input [31:0] perf_snap_dst_payload);
wire [1:0] perf_start_sync = {perf_snap_dst_payload[31],1\x27b0};
"""
proof = """
reg past_valid=0;
always @(posedge clk_100) begin
  past_valid <= 1;
  if (past_valid) begin
    if (!$past(rst_n)) begin
      assert(perf_target==0 && perf_peak==0 && perf_run==0 && perf_epoch==0);
    end else begin
      if ($past(perf_snap_dst_valid))
        assert(perf_snapshot_core == $past({13'd0,perf_events[23:5],rom_epoch_core,fbcap_frame_seq,
                perf_peak,perf_target,cycles_missing,perf_epoch,perf_status}));
      else assert($stable(perf_snapshot_core));
      assert(perf_epoch == $past(perf_epoch)+$past(perf_prev_active && !perf_active));
      if (!$past(perf_active)) assert(!perf_target && !perf_run && !perf_peak);
      else begin
        assert(perf_target == $past(perf_target)+$past(perf_events[0]));
        if ($past(perf_begin)) assert(perf_peak==$past(perf_events[1]) && perf_run==perf_peak);
        else if ($past(perf_events[1])) assert(perf_run==$past(perf_run)+1'b1);
        else if ($past(perf_events[0])) assert(!perf_run);
      end
    end
  end
end
endmodule
"""
bench = """
endmodule
module tb;
reg clk=0, rst=0, snap=0;
reg [31:0] missing=0;
reg [23:0] ev=0;
window dut(clk,rst,ev,32'd2,missing,32'd0,32'd7,snap,32'd0);
task tick;
begin #1; clk=1; #1; clk=0; end
endtask
initial begin
  tick; rst=1; ev=23;
  repeat(50000) begin tick; missing=missing+1; end
  ev[23:5]=19'd327680; snap=1; tick;
  if(dut.perf_snapshot_core[255:224] !== 32'd327680) $fatal;
  if(dut.perf_snapshot_core[159:64] !== {32'd50000,32'd50000,32'd50000}) $fatal;
  snap=0; ev=21; tick;
  if(dut.perf_run!==0 || dut.perf_peak!==50001) $fatal;
  dut.perf_target=32'hffffffff; tick;
  if(dut.perf_target!==0) $fatal;
  ev=0; repeat(4) tick;
  if(dut.perf_epoch!==1 || dut.perf_peak!==0) $fatal;
  $display("PERF_WINDOW_PASS");
end
endmodule
"""
subprocess.run(["iverilog","-g2012","-o",str(out/"sim"),"/dev/stdin"], input=prefix+monitor+bench,text=True,check=True)
subprocess.run(["vvp",str(out/"sim")],check=True)
fd = os.memfd_create("monitor.sv")
os.write(fd,(prefix+monitor+proof).encode())
os.lseek(fd,0,0)
subprocess.run(["yosys","-Q","-p",f"read_verilog -formal -sv /proc/self/fd/{fd}; prep -top window; async2sync; chformal -lower; sat -verify -prove-asserts -seq 4 -tempinduct -maxsteps 8"],
               pass_fds=(fd,),text=True,check=True)
