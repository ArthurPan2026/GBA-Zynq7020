`timescale 1ns/1ps

// Select the native UI stream or route the GBA stream through its dedicated
// integer nearest-neighbor canvas scaler. AMD's Subset Converter remaps lanes.
module gba_axis_video_mode_route #(
  parameter integer MODE_480_WIDTH = 640,
  parameter integer MODE_480_HEIGHT = 480,
  parameter integer MODE_720_WIDTH = 1280,
  parameter integer MODE_720_HEIGHT = 720,
  parameter integer MODE_1080_WIDTH = 1920,
  parameter integer MODE_1080_HEIGHT = 1080
) (
  (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aclk, ASSOCIATED_BUSIF s_axis_raw:m_axis_scaler:s_axis_scaled:m_axis, ASSOCIATED_RESET aresetn, FREQ_HZ 150000000" *)
  input  wire        aclk,
  (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aresetn, POLARITY ACTIVE_LOW" *)
  input  wire        aresetn,
  // Deasserted while PS reconfigures the VDMA/source. This flushes the route
  // FIFO so no old-source pixels cross a mode transition.
  input  wire        stream_flushn,
  // cfg[1:0] selects output mode, cfg[2] selects the GBA source path, and
  // cfg[3] is the GBA scaler resetn state.
  input  wire [3:0]  cfg,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME s_axis_raw, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  input  wire [23:0] s_axis_raw_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TVALID" *)
  input  wire        s_axis_raw_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TREADY" *)
  output reg         s_axis_raw_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TUSER" *)
  input  wire        s_axis_raw_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_raw TLAST" *)
  input  wire        s_axis_raw_tlast,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME m_axis_scaler, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  output reg  [23:0] m_axis_scaler_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TVALID" *)
  output reg         m_axis_scaler_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TREADY" *)
  input  wire        m_axis_scaler_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TUSER" *)
  output reg         m_axis_scaler_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis_scaler TLAST" *)
  output reg         m_axis_scaler_tlast,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME s_axis_scaled, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  input  wire [23:0] s_axis_scaled_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TVALID" *)
  input  wire        s_axis_scaled_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TREADY" *)
  output reg         s_axis_scaled_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TUSER" *)
  input  wire        s_axis_scaled_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis_scaled TLAST" *)
  input  wire        s_axis_scaled_tlast,

  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME m_axis, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
  output reg  [23:0] m_axis_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TVALID" *)
  output reg         m_axis_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TREADY" *)
  input  wire        m_axis_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TUSER" *)
  output reg         m_axis_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TLAST" *)
  output reg         m_axis_tlast,
  input  wire        scaler_protocol_error_sticky,
  output wire [31:0] debug_status
);
  (* ASYNC_REG = "TRUE" *) reg [1:0] game_mode_sync;
  wire game_path_active = game_mode_sync[1];
  reg [27:0] output_fifo [0:1];
  reg output_write_ptr;
  reg output_read_ptr;
  reg [1:0] output_count;

  wire output_fifo_has_space = (output_count != 2'd2);
  wire selected_input_valid = game_path_active ? s_axis_scaled_tvalid :
                                                 s_axis_raw_tvalid;
  wire [25:0] selected_input_word = game_path_active ?
      {s_axis_scaled_tuser, s_axis_scaled_tlast, s_axis_scaled_tdata} :
      {s_axis_raw_tuser, s_axis_raw_tlast, s_axis_raw_tdata};
  wire output_fifo_input_fire = aresetn && stream_flushn &&
                                output_fifo_has_space &&
                                selected_input_valid;
  wire output_fifo_output_fire = aresetn && stream_flushn &&
                                 (output_count != 2'd0) && m_axis_tready;
  wire raw_sof_fire = s_axis_raw_tvalid && s_axis_raw_tready &&
                      s_axis_raw_tuser;
  wire scaled_sof_fire = s_axis_scaled_tvalid && s_axis_scaled_tready &&
                         s_axis_scaled_tuser;
  wire output_sof_fire = output_fifo_output_fire &&
                         output_fifo[output_read_ptr][25];
  reg [3:0] debug_raw_sof_count;
  reg [3:0] debug_scaled_sof_count;
  reg [3:0] debug_output_sof_count;
  reg [11:0] output_pixels_in_line;
  reg [11:0] output_lines_in_frame;
  reg output_frame_active;
  reg output_frame_valid;
  reg [1:0] output_frame_mode;
  reg output_frame_complete_toggle;
  reg output_frame_protocol_error_sticky;

  function [11:0] expected_output_width;
    input [1:0] mode;
    begin
      case (mode)
        2'd0: expected_output_width = MODE_480_WIDTH;
        2'd1: expected_output_width = MODE_720_WIDTH;
        default: expected_output_width = MODE_1080_WIDTH;
      endcase
    end
  endfunction

  function [11:0] expected_output_height;
    input [1:0] mode;
    begin
      case (mode)
        2'd0: expected_output_height = MODE_480_HEIGHT;
        2'd1: expected_output_height = MODE_720_HEIGHT;
        default: expected_output_height = MODE_1080_HEIGHT;
      endcase
    end
  endfunction

  wire [11:0] frame_width = expected_output_width(output_frame_mode);
  wire [11:0] frame_height = expected_output_height(output_frame_mode);
  wire [12:0] next_output_pixels = {1'b0, output_pixels_in_line} + 13'd1;
  wire [12:0] next_output_lines = {1'b0, output_lines_in_frame} + 13'd1;

  // Saturating frame-start counters expose the three AXI boundaries without
  // adding logic to any READY path. GPIO channel 2 carries this read-only
  // status to PS/JTAG diagnostics while channel 1 retains video configuration.
  always @(posedge aclk) begin
    if (!aresetn) begin
      debug_raw_sof_count <= 4'd0;
      debug_scaled_sof_count <= 4'd0;
      debug_output_sof_count <= 4'd0;
    end else begin
      if (raw_sof_fire && (debug_raw_sof_count != 4'hF))
        debug_raw_sof_count <= debug_raw_sof_count + 1'b1;
      if (scaled_sof_fire && (debug_scaled_sof_count != 4'hF))
        debug_scaled_sof_count <= debug_scaled_sof_count + 1'b1;
      if (output_sof_fire && (debug_output_sof_count != 4'hF))
        debug_output_sof_count <= debug_output_sof_count + 1'b1;
    end
  end

  // Count only beats accepted by EVIP. A low VALID/FIFO level alone does not
  // prove that the last line of a frame was accepted. GPIO bit 22 is a toggle
  // acknowledgement for PS source/mode switches; bit 31 reports either an
  // upstream scaler protocol error or a malformed output-frame boundary.
  always @(posedge aclk) begin
    if (!aresetn) begin
      output_pixels_in_line <= 12'd0;
      output_lines_in_frame <= 12'd0;
      output_frame_active <= 1'b0;
      output_frame_valid <= 1'b0;
      output_frame_mode <= 2'd0;
      output_frame_complete_toggle <= 1'b0;
      output_frame_protocol_error_sticky <= 1'b0;
    end else if (!stream_flushn) begin
      if (output_frame_active)
        output_frame_protocol_error_sticky <= 1'b1;
      output_pixels_in_line <= 12'd0;
      output_lines_in_frame <= 12'd0;
      output_frame_active <= 1'b0;
      output_frame_valid <= 1'b0;
    end else if (output_fifo_output_fire) begin
      if (m_axis_tuser) begin
        // 使用帧首入队时的模式，配置更新不改变在途帧的校验尺寸。
        output_frame_mode <= output_fifo[output_read_ptr][27:26];
        if (output_frame_active)
          output_frame_protocol_error_sticky <= 1'b1;
        output_pixels_in_line <= 12'd1;
        output_lines_in_frame <= 12'd0;
        output_frame_active <= 1'b1;
        output_frame_valid <= 1'b1;
        if (m_axis_tlast) begin
          output_frame_protocol_error_sticky <= 1'b1;
          output_frame_active <= 1'b0;
          output_frame_valid <= 1'b0;
        end
      end else if (!output_frame_active) begin
        output_frame_protocol_error_sticky <= 1'b1;
      end else if (m_axis_tlast) begin
        if (next_output_pixels != frame_width)
          output_frame_protocol_error_sticky <= 1'b1;
        if (next_output_lines == frame_height) begin
          if ((next_output_pixels == frame_width) &&
              output_frame_valid) begin
            output_frame_complete_toggle <= ~output_frame_complete_toggle;
          end else begin
            output_frame_protocol_error_sticky <= 1'b1;
          end
          output_pixels_in_line <= 12'd0;
          output_lines_in_frame <= 12'd0;
          output_frame_active <= 1'b0;
          output_frame_valid <= 1'b0;
        end else if (next_output_lines < frame_height) begin
          output_pixels_in_line <= 12'd0;
          output_lines_in_frame <= next_output_lines[11:0];
          if (next_output_pixels != frame_width)
            output_frame_valid <= 1'b0;
        end else begin
          output_frame_protocol_error_sticky <= 1'b1;
          output_frame_active <= 1'b0;
          output_frame_valid <= 1'b0;
          output_pixels_in_line <= 12'd0;
          output_lines_in_frame <= 12'd0;
        end
      end else begin
        output_pixels_in_line <= next_output_pixels[11:0];
        if (next_output_pixels >= frame_width) begin
          output_frame_protocol_error_sticky <= 1'b1;
          output_frame_valid <= 1'b0;
        end
      end
    end
  end

  assign debug_status = {
    (scaler_protocol_error_sticky | output_frame_protocol_error_sticky),
    m_axis_tready,
    selected_input_valid,
    output_count,
    game_path_active,
    cfg[3],
    stream_flushn,
    aresetn,
    output_frame_complete_toggle,
    debug_output_sof_count[2:0],
    debug_scaled_sof_count,
    debug_raw_sof_count,
    output_fifo_output_fire,
    output_fifo_input_fire,
    s_axis_scaled_tready,
    s_axis_scaled_tvalid,
    m_axis_scaler_tready,
    m_axis_scaler_tvalid,
    s_axis_raw_tready,
    s_axis_raw_tvalid,
    cfg[1:0],
    cfg[2]
  };

  always @(posedge aclk) begin
    if (!aresetn) begin
      game_mode_sync <= 2'b00;
      output_write_ptr <= 1'b0;
      output_read_ptr <= 1'b0;
      output_count <= 2'd0;
    end else begin
      game_mode_sync <= {game_mode_sync[0], cfg[2]};

      if (!stream_flushn) begin
        output_write_ptr <= 1'b0;
        output_read_ptr <= 1'b0;
        output_count <= 2'd0;
      end else begin
        if (output_fifo_input_fire) begin
          output_fifo[output_write_ptr] <= {cfg[1:0], selected_input_word};
          output_write_ptr <= ~output_write_ptr;
        end
        if (output_fifo_output_fire)
          output_read_ptr <= ~output_read_ptr;

        case ({output_fifo_input_fire, output_fifo_output_fire})
          2'b10: output_count <= output_count + 1'b1;
          2'b01: output_count <= output_count - 1'b1;
          default: output_count <= output_count;
        endcase
      end
    end
  end

  always @* begin
    s_axis_raw_tready = 1'b0;
    m_axis_scaler_tdata = s_axis_raw_tdata;
    m_axis_scaler_tvalid = 1'b0;
    m_axis_scaler_tuser = s_axis_raw_tuser;
    m_axis_scaler_tlast = s_axis_raw_tlast;
    s_axis_scaled_tready = 1'b0;
    m_axis_tdata = 24'h000000;
    m_axis_tvalid = aresetn && stream_flushn && (output_count != 2'd0);
    m_axis_tuser = 1'b0;
    m_axis_tlast = 1'b0;

    if (output_count != 2'd0) begin
      m_axis_tdata = output_fifo[output_read_ptr][23:0];
      m_axis_tuser = output_fifo[output_read_ptr][25];
      m_axis_tlast = output_fifo[output_read_ptr][24];
    end

    if (aresetn && stream_flushn && game_path_active) begin
      // GBA: raw 240x160 enters the GBA scaler; its output enters the FIFO.
      s_axis_raw_tready = m_axis_scaler_tready;
      m_axis_scaler_tvalid = s_axis_raw_tvalid;
      s_axis_scaled_tready = output_fifo_has_space;
    end else if (aresetn && stream_flushn) begin
      // LVGL: native-size full canvas bypasses the scaler and enters the FIFO.
      s_axis_raw_tready = output_fifo_has_space;
    end
  end
endmodule
