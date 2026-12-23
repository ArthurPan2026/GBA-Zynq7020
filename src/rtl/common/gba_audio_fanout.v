`timescale 1ns/1ps
// Live PCM, 100 MHz. Never propagate a stopped sink's backpressure.
// Each endpoint advertises capacity independently of TVALID. Admit new
// samples only while it has room. Hold an advertised beat until accepted.
// Do not accumulate an offline backlog. HDMI tags include skipped slots.
module gba_audio_fanout(
  (* X_INTERFACE_INFO="xilinx.com:signal:clock:1.0 clk CLK", X_INTERFACE_PARAMETER="ASSOCIATED_BUSIF s_axis:hp_axis:hdmi_axis, ASSOCIATED_RESET aresetn, FREQ_HZ 100000000" *)
  input wire clk,
  (* X_INTERFACE_INFO="xilinx.com:signal:reset:1.0 aresetn RST", X_INTERFACE_PARAMETER="POLARITY ACTIVE_LOW" *)
  input wire aresetn,
  output wire sample_ce, output wire ref_valid, output wire sync_ack,
  input wire [47:0] s_axis_tdata, input wire s_axis_tvalid, output wire s_axis_tready,
  output reg [47:0] hp_axis_tdata, output reg hp_axis_tvalid, input wire hp_axis_tready,
  output reg [47:0] hdmi_axis_tdata, output reg hdmi_axis_tvalid, input wire hdmi_axis_tready,
  output reg [31:0] hdmi_axis_tuser
);
  reg [12:0] phase;
  reg [31:0] seq_id;
  assign sample_ce = aresetn && phase >= 13'd6247;
  assign ref_valid = aresetn;
  assign sync_ack = 1'b0; // tagged playout never requests untagged alignment
  assign s_axis_tready = aresetn;
  always @(posedge clk) begin
    if (!aresetn) begin
      phase <= 0;
      seq_id <= 0;
      hp_axis_tvalid <= 0;
      hdmi_axis_tvalid <= 0;
      hp_axis_tdata <= 0;
      hdmi_axis_tdata <= 0;
      hdmi_axis_tuser <= 0;
    end else begin
      phase <= sample_ce ? phase - 13'd6247 : phase + 13'd3;
      if (s_axis_tvalid) seq_id <= seq_id + 1'b1;
      if (hp_axis_tready) begin
        hp_axis_tvalid <= s_axis_tvalid;
        if (s_axis_tvalid) hp_axis_tdata <= s_axis_tdata;
      end
      if (hdmi_axis_tready) begin
        hdmi_axis_tvalid <= s_axis_tvalid;
        if (s_axis_tvalid) begin
          hdmi_axis_tdata <= s_axis_tdata;
          hdmi_axis_tuser <= seq_id;
        end
      end
    end
  end
endmodule
