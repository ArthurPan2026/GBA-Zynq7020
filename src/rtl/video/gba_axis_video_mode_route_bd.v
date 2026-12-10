`timescale 1ns/1ps

// Verilog module-reference shell for Vivado Block Design. The datapath and
// status counters remain in gba_axis_video_mode_route.sv; this shell gives
// Vivado a Verilog top whose interface metadata survives clean BD rebuilds.
module gba_axis_video_mode_route_bd (
  (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aclk, ASSOCIATED_BUSIF s_axis_raw:m_axis_scaler:s_axis_scaled:m_axis, ASSOCIATED_RESET aresetn, FREQ_HZ 150000000" *)
  input wire aclk,
  (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aresetn, POLARITY ACTIVE_LOW" *)
  input wire aresetn,
  input wire stream_flushn,
  input wire [3:0] cfg,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME s_axis_raw, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  input wire [23:0] s_axis_raw_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TVALID" *)
  input wire s_axis_raw_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TREADY" *)
  output wire s_axis_raw_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TUSER" *)
  input wire s_axis_raw_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TLAST" *)
  input wire s_axis_raw_tlast,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME m_axis_scaler, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  output wire [23:0] m_axis_scaler_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TVALID" *)
  output wire m_axis_scaler_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TREADY" *)
  input wire m_axis_scaler_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TUSER" *)
  output wire m_axis_scaler_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TLAST" *)
  output wire m_axis_scaler_tlast,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME s_axis_scaled, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  input wire [23:0] s_axis_scaled_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TVALID" *)
  input wire s_axis_scaled_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TREADY" *)
  output wire s_axis_scaled_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TUSER" *)
  input wire s_axis_scaled_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TLAST" *)
  input wire s_axis_scaled_tlast,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME m_axis, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  output wire [23:0] m_axis_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TVALID" *)
  output wire m_axis_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TREADY" *)
  input wire m_axis_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TUSER" *)
  output wire m_axis_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TLAST" *)
  output wire m_axis_tlast,

  input wire scaler_protocol_error_sticky,
  output wire [31:0] debug_status
);
  gba_axis_video_mode_route core (
    .aclk(aclk),
    .aresetn(aresetn),
    .stream_flushn(stream_flushn),
    .cfg(cfg),
    .s_axis_raw_tdata(s_axis_raw_tdata),
    .s_axis_raw_tvalid(s_axis_raw_tvalid),
    .s_axis_raw_tready(s_axis_raw_tready),
    .s_axis_raw_tuser(s_axis_raw_tuser),
    .s_axis_raw_tlast(s_axis_raw_tlast),
    .m_axis_scaler_tdata(m_axis_scaler_tdata),
    .m_axis_scaler_tvalid(m_axis_scaler_tvalid),
    .m_axis_scaler_tready(m_axis_scaler_tready),
    .m_axis_scaler_tuser(m_axis_scaler_tuser),
    .m_axis_scaler_tlast(m_axis_scaler_tlast),
    .s_axis_scaled_tdata(s_axis_scaled_tdata),
    .s_axis_scaled_tvalid(s_axis_scaled_tvalid),
    .s_axis_scaled_tready(s_axis_scaled_tready),
    .s_axis_scaled_tuser(s_axis_scaled_tuser),
    .s_axis_scaled_tlast(s_axis_scaled_tlast),
    .m_axis_tdata(m_axis_tdata),
    .m_axis_tvalid(m_axis_tvalid),
    .m_axis_tready(m_axis_tready),
    .m_axis_tuser(m_axis_tuser),
    .m_axis_tlast(m_axis_tlast),
    .scaler_protocol_error_sticky(scaler_protocol_error_sticky),
    .debug_status(debug_status)
  );
endmodule
