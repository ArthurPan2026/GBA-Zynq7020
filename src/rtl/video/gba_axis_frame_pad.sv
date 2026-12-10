`timescale 1ns/1ps

// Add black borders around the GBA's 3:2 image and emit one full EVIP frame.
// LVGL uses the same block in 1:1 pass-through mode. The block has only raster
// counters and handshake control; it stores no line or frame data.
// cfg[1:0]: 0=480p, 1=720p, 2=1080p30, 3=1080p60; cfg[2]: 1=GBA, 0=UI.
// cfg[3] controls the hardware resetn pin and is ignored by this module.
module gba_axis_frame_pad (
  (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aclk, ASSOCIATED_BUSIF s_axis:m_axis, ASSOCIATED_RESET aresetn, FREQ_HZ 150000000" *)
  input  wire        aclk,
  (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aresetn, POLARITY ACTIVE_LOW" *)
  input  wire        aresetn,
  input  wire [3:0]  cfg,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME s_axis, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TKEEP 0, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TSTRB 0" *)
  input  wire [23:0] s_axis_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TVALID" *)
  input  wire        s_axis_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TREADY" *)
  output reg         s_axis_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TUSER" *)
  input  wire        s_axis_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 s_axis TLAST" *)
  input  wire        s_axis_tlast,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TDATA",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME m_axis, TDATA_NUM_BYTES 3, HAS_TREADY 1, HAS_TKEEP 0, HAS_TLAST 1, HAS_TUSER 1, TUSER_WIDTH 1, HAS_TSTRB 0" *)
  output reg  [23:0] m_axis_tdata,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TVALID" *)
  output reg         m_axis_tvalid,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TREADY" *)
  input  wire        m_axis_tready,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TUSER" *)
  output reg         m_axis_tuser,
  (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 m_axis TLAST" *)
  output reg         m_axis_tlast,
  output reg         protocol_error_sticky
);
  localparam [0:0] ST_WAIT_SOF = 1'b0;
  localparam [0:0] ST_FRAME    = 1'b1;

  reg state;
  reg [2:0] frame_cfg;
  (* ASYNC_REG = "TRUE" *) reg [2:0] cfg_meta;
  (* ASYNC_REG = "TRUE" *) reg [2:0] cfg_sync;
  reg [10:0] out_x;
  reg [10:0] out_y;

  reg [10:0] out_width;
  reg [10:0] out_height;
  reg [10:0] active_width;
  reg [10:0] active_height;
  reg [10:0] left_pad;
  reg [10:0] top_pad;
  wire active_pixel;
  wire end_of_output_frame;

  always @* begin
    out_width = 11'd640;
    out_height = 11'd480;
    active_width = 11'd640;
    active_height = 11'd480;
    left_pad = 11'd0;
    top_pad = 11'd0;

    case (frame_cfg[1:0])
      2'd0: begin
        out_width = 11'd640;
        out_height = 11'd480;
        if (frame_cfg[2]) begin
          // 636x424 preserves the GBA 3:2 aspect exactly at 2.65x.
          active_width = 11'd636;
          active_height = 11'd424;
          left_pad = 11'd2;
          top_pad = 11'd28;
        end
      end
      2'd1: begin
        out_width = 11'd1280;
        out_height = 11'd720;
        if (frame_cfg[2]) begin
          active_width = 11'd1080;
          active_height = 11'd720;
          left_pad = 11'd100;
        end
      end
      default: begin
        out_width = 11'd1920;
        out_height = 11'd1080;
        if (frame_cfg[2]) begin
          active_width = 11'd1620;
          active_height = 11'd1080;
          left_pad = 11'd150;
        end
      end
    endcase
  end

  assign active_pixel = (out_x >= left_pad) &&
                        (out_x < (left_pad + active_width)) &&
                        (out_y >= top_pad) &&
                        (out_y < (top_pad + active_height));
  assign end_of_output_frame = (out_x == (out_width - 1'b1)) &&
                               (out_y == (out_height - 1'b1));

  always @* begin
    s_axis_tready = 1'b0;
    m_axis_tdata = 24'h000000;
    m_axis_tvalid = 1'b0;
    m_axis_tuser = 1'b0;
    m_axis_tlast = 1'b0;

    if (state == ST_FRAME) begin
      m_axis_tuser = (out_x == 0) && (out_y == 0);
      m_axis_tlast = (out_x == (out_width - 1'b1));
      if (active_pixel) begin
        s_axis_tready = m_axis_tready;
        m_axis_tdata = s_axis_tdata;
        m_axis_tvalid = s_axis_tvalid;
      end else begin
        m_axis_tvalid = 1'b1;
      end
    end
  end

  always @(posedge aclk) begin
    if (!aresetn) begin
      state <= ST_WAIT_SOF;
      frame_cfg <= 3'b000;
      cfg_meta <= 3'b000;
      cfg_sync <= 3'b000;
      out_x <= 0;
      out_y <= 0;
      protocol_error_sticky <= 1'b0;
    end else begin
      cfg_meta <= cfg[2:0];
      cfg_sync <= cfg_meta;

      case (state)
        ST_WAIT_SOF: begin
          if (s_axis_tvalid && s_axis_tuser) begin
            frame_cfg <= cfg_sync;
            out_x <= 0;
            out_y <= 0;
            protocol_error_sticky <= 1'b0;
            state <= ST_FRAME;
          end
        end

        ST_FRAME: begin
          if (m_axis_tvalid && m_axis_tready) begin
            if (active_pixel) begin
              if (s_axis_tuser != ((out_x == left_pad) && (out_y == top_pad)))
                protocol_error_sticky <= 1'b1;
              if (s_axis_tlast != (out_x == (left_pad + active_width - 1'b1)))
                protocol_error_sticky <= 1'b1;
            end

            if (end_of_output_frame) begin
              out_x <= 0;
              out_y <= 0;
              state <= ST_WAIT_SOF;
            end else if (out_x == (out_width - 1'b1)) begin
              out_x <= 0;
              out_y <= out_y + 1'b1;
            end else begin
              out_x <= out_x + 1'b1;
            end
          end
        end

        default: begin
          state <= ST_WAIT_SOF;
        end
      endcase
    end
  end
endmodule
