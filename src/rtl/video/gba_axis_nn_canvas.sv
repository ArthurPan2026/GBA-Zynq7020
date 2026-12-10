`timescale 1ns/1ps

// Fixed-purpose 240x160 integer nearest-neighbor scaler. It emits the whole
// mode canvas (including black bars) and uses one synchronous RBG24 line RAM.
module gba_axis_nn_canvas (
  (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aclk, ASSOCIATED_BUSIF s_axis:m_axis, ASSOCIATED_RESET aresetn, FREQ_HZ 150000000" *)
  input  wire        aclk,
  (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST",
     X_INTERFACE_PARAMETER = "XILINTERFACENAME aresetn, POLARITY ACTIVE_LOW" *)
  input  wire        aresetn,
  // cfg[1:0]: 0=480p60 (2x), 1=720p60 (4x), 2/3=1080p30/60 (6x).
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
  localparam [1:0] ST_WAIT_SOF = 2'd0;
  localparam [1:0] ST_CAPTURE  = 2'd1;
  localparam [1:0] ST_RENDER   = 2'd2;
  localparam [1:0] ST_DROP     = 2'd3;
  localparam [1:0] V_TOP       = 2'd0;
  localparam [1:0] V_ACTIVE    = 2'd1;
  localparam [1:0] V_BOTTOM    = 2'd2;
  localparam [1:0] H_FULL      = 2'd0;
  localparam [1:0] H_LEFT      = 2'd1;
  localparam [1:0] H_ACTIVE    = 2'd2;
  localparam [1:0] H_RIGHT     = 2'd3;

  reg [1:0] state;
  reg [1:0] vertical_phase;
  reg [1:0] horizontal_phase;
  reg [10:0] mode_canvas_width;
  reg [10:0] mode_active_width;
  reg [10:0] mode_left_pad;
  reg [10:0] mode_right_pad;
  reg [10:0] mode_top_rows;
  reg [10:0] mode_bottom_rows;
  reg [2:0] mode_scale;
  reg [10:0] canvas_width;
  reg [10:0] active_width;
  reg [10:0] left_pad_width;
  reg [10:0] right_pad_width;
  reg [10:0] top_rows_left;
  reg [10:0] bottom_rows_left;
  reg [2:0] scale_factor;
  reg [10:0] horizontal_pixels_left;
  reg [7:0] source_line;
  reg [8:0] input_x;
  reg line_ready;
  reg [2:0] vertical_repeat;
  reg [7:0] horizontal_source_x;
  reg [2:0] horizontal_repeat_left;
  reg current_pixel_valid;
  reg next_pixel_valid;
  reg line_read_pending;
  reg first_output_pixel;
  reg [23:0] current_pixel;
  reg [23:0] next_pixel;
  reg [23:0] line_read_data;
  (* ram_style = "block" *) reg [23:0] line_buffer [0:239];
  reg [7:0] line_read_addr;
  reg line_read_enable;
  reg line_write_enable;
  reg [7:0] line_write_addr;

  wire output_slot_available = !m_axis_tvalid || m_axis_tready;
  wire consume_read_direct = (state == ST_RENDER) &&
                             (vertical_phase == V_ACTIVE) &&
                             (horizontal_phase == H_ACTIVE) &&
                             output_slot_available &&
                             (horizontal_repeat_left == 1) &&
                             (horizontal_source_x < 8'd239) &&
                             !next_pixel_valid;
  wire active_pixel_can_emit = current_pixel_valid &&
                               (horizontal_repeat_left != 0) &&
                               ((horizontal_repeat_left != 1) ||
                                (horizontal_source_x == 8'd239) ||
                                next_pixel_valid || line_read_pending);

  always @* begin
    mode_canvas_width = 11'd640;
    mode_active_width = 11'd480;
    mode_left_pad = 11'd80;
    mode_right_pad = 11'd80;
    mode_top_rows = 11'd80;
    mode_bottom_rows = 11'd80;
    mode_scale = 3'd2;
    case (cfg[1:0])
      2'd0: begin
        mode_canvas_width = 11'd640;
        mode_active_width = 11'd480;
        mode_left_pad = 11'd80;
        mode_right_pad = 11'd80;
        mode_top_rows = 11'd80;
        mode_bottom_rows = 11'd80;
        mode_scale = 3'd2;
      end
      2'd1: begin
        mode_canvas_width = 11'd1280;
        mode_active_width = 11'd960;
        mode_left_pad = 11'd160;
        mode_right_pad = 11'd160;
        mode_top_rows = 11'd40;
        mode_bottom_rows = 11'd40;
        mode_scale = 3'd4;
      end
      default: begin
        mode_canvas_width = 11'd1920;
        mode_active_width = 11'd1440;
        mode_left_pad = 11'd240;
        mode_right_pad = 11'd240;
        mode_top_rows = 11'd60;
        mode_bottom_rows = 11'd60;
        mode_scale = 3'd6;
      end
    endcase
  end

  always @* begin
    s_axis_tready = 1'b0;
    line_write_enable = 1'b0;
    line_write_addr = 8'd0;
    line_read_enable = 1'b0;
    line_read_addr = horizontal_source_x;

    if ((state == ST_WAIT_SOF) || (state == ST_DROP))
      s_axis_tready = !m_axis_tvalid;
    else if (state == ST_CAPTURE)
      s_axis_tready = 1'b1;

    if (s_axis_tvalid && s_axis_tready) begin
      if (((state == ST_WAIT_SOF) || (state == ST_DROP)) &&
          s_axis_tuser && !s_axis_tlast) begin
        line_write_enable = 1'b1;
        line_write_addr = 8'd0;
      end else if ((state == ST_CAPTURE) && !s_axis_tuser &&
                   (s_axis_tlast == (input_x == 9'd239))) begin
        line_write_enable = 1'b1;
        line_write_addr = input_x[7:0];
      end
    end

    if ((state == ST_RENDER) && line_ready &&
        (vertical_phase == V_ACTIVE)) begin
      if ((horizontal_phase == H_LEFT) && !current_pixel_valid &&
          !line_read_pending) begin
        line_read_enable = 1'b1;
        line_read_addr = 8'd0;
      end else if ((horizontal_phase == H_ACTIVE) &&
                   current_pixel_valid &&
                   (horizontal_repeat_left <= 2) &&
                   (horizontal_source_x < 8'd239) &&
                   !line_read_pending && !next_pixel_valid) begin
        line_read_enable = 1'b1;
        line_read_addr = horizontal_source_x + 1'b1;
      end
    end
  end

  // The input line is fully captured before it is reread for replication.
  always @(posedge aclk) begin
    if (line_write_enable)
      line_buffer[line_write_addr] <= s_axis_tdata;
    if (line_read_enable)
      line_read_data <= line_buffer[line_read_addr];
  end

  task start_new_frame;
    begin
      case (cfg[1:0])
        2'd0: begin
          canvas_width <= 11'd640;
          active_width <= 11'd480;
          left_pad_width <= 11'd80;
          right_pad_width <= 11'd80;
          top_rows_left <= 11'd80;
          bottom_rows_left <= 11'd80;
          scale_factor <= 3'd2;
        end
        2'd1: begin
          canvas_width <= 11'd1280;
          active_width <= 11'd960;
          left_pad_width <= 11'd160;
          right_pad_width <= 11'd160;
          top_rows_left <= 11'd40;
          bottom_rows_left <= 11'd40;
          scale_factor <= 3'd4;
        end
        default: begin
          canvas_width <= 11'd1920;
          active_width <= 11'd1440;
          left_pad_width <= 11'd240;
          right_pad_width <= 11'd240;
          top_rows_left <= 11'd60;
          bottom_rows_left <= 11'd60;
          scale_factor <= 3'd6;
        end
      endcase
      vertical_phase <= V_TOP;
      horizontal_phase <= H_FULL;
      horizontal_pixels_left <= mode_canvas_width;
      source_line <= 0;
      input_x <= 1;
      line_ready <= 1'b0;
      vertical_repeat <= 0;
      horizontal_source_x <= 0;
      horizontal_repeat_left <= 0;
      current_pixel_valid <= 1'b0;
      next_pixel_valid <= 1'b0;
      line_read_pending <= 1'b0;
      first_output_pixel <= 1'b1;
      state <= ST_CAPTURE;
    end
  endtask

  task reset_horizontal_line;
    begin
      horizontal_phase <= H_LEFT;
      horizontal_pixels_left <= left_pad_width;
      horizontal_source_x <= 0;
      horizontal_repeat_left <= 0;
      current_pixel_valid <= 1'b0;
      next_pixel_valid <= 1'b0;
      line_read_pending <= 1'b0;
    end
  endtask

  task finish_output_row;
    begin
      case (vertical_phase)
        V_TOP: begin
          if (top_rows_left > 1) begin
            top_rows_left <= top_rows_left - 1'b1;
            horizontal_phase <= H_FULL;
            horizontal_pixels_left <= canvas_width;
          end else begin
            top_rows_left <= 0;
            vertical_phase <= V_ACTIVE;
            vertical_repeat <= 0;
            reset_horizontal_line();
          end
        end

        V_ACTIVE: begin
          if (vertical_repeat + 1'b1 < scale_factor) begin
            vertical_repeat <= vertical_repeat + 1'b1;
            reset_horizontal_line();
          end else if (source_line < 8'd159) begin
            source_line <= source_line + 1'b1;
            vertical_repeat <= 0;
            line_ready <= 1'b0;
            input_x <= 0;
            state <= ST_CAPTURE;
            reset_horizontal_line();
          end else begin
            vertical_phase <= V_BOTTOM;
            line_ready <= 1'b0;
            horizontal_phase <= H_FULL;
            horizontal_pixels_left <= canvas_width;
            horizontal_source_x <= 0;
            horizontal_repeat_left <= 0;
            current_pixel_valid <= 1'b0;
            next_pixel_valid <= 1'b0;
            line_read_pending <= 1'b0;
          end
        end

        default: begin
          if (bottom_rows_left > 1) begin
            bottom_rows_left <= bottom_rows_left - 1'b1;
            horizontal_phase <= H_FULL;
            horizontal_pixels_left <= canvas_width;
          end else begin
            bottom_rows_left <= 0;
            line_ready <= 1'b0;
            state <= ST_WAIT_SOF;
          end
        end
      endcase
    end
  endtask

  always @(posedge aclk) begin
    if (!aresetn) begin
      state <= ST_WAIT_SOF;
      vertical_phase <= V_TOP;
      horizontal_phase <= H_FULL;
      canvas_width <= 11'd640;
      active_width <= 11'd480;
      left_pad_width <= 11'd80;
      right_pad_width <= 11'd80;
      top_rows_left <= 0;
      bottom_rows_left <= 0;
      scale_factor <= 3'd2;
      horizontal_pixels_left <= 11'd640;
      source_line <= 0;
      input_x <= 0;
      line_ready <= 1'b0;
      vertical_repeat <= 0;
      horizontal_source_x <= 0;
      horizontal_repeat_left <= 0;
      current_pixel_valid <= 1'b0;
      next_pixel_valid <= 1'b0;
      line_read_pending <= 1'b0;
      first_output_pixel <= 1'b0;
      protocol_error_sticky <= 1'b0;
      current_pixel <= 24'd0;
      next_pixel <= 24'd0;
      m_axis_tdata <= 24'd0;
      m_axis_tvalid <= 1'b0;
      m_axis_tuser <= 1'b0;
      m_axis_tlast <= 1'b0;
    end else begin
      if (m_axis_tvalid && m_axis_tready)
        m_axis_tvalid <= 1'b0;

      if (line_read_enable)
        line_read_pending <= 1'b1;
      if (line_read_pending) begin
        if (!current_pixel_valid) begin
          current_pixel <= line_read_data;
          current_pixel_valid <= 1'b1;
          horizontal_repeat_left <= scale_factor;
          line_read_pending <= 1'b0;
        end else if (!((state == ST_RENDER) && output_slot_available &&
                       (vertical_phase == V_ACTIVE) &&
                       (horizontal_phase == H_ACTIVE) &&
                       (horizontal_repeat_left == 1) &&
                       (horizontal_source_x < 8'd239) &&
                       !next_pixel_valid)) begin
          next_pixel <= line_read_data;
          next_pixel_valid <= 1'b1;
          line_read_pending <= 1'b0;
        end
      end

      case (state)
        ST_WAIT_SOF: begin
          if (s_axis_tvalid && s_axis_tready) begin
            if (!s_axis_tuser || s_axis_tlast) begin
              protocol_error_sticky <= 1'b1;
              state <= ST_DROP;
            end else begin
              start_new_frame();
            end
          end
        end

        ST_DROP: begin
          if (s_axis_tvalid && s_axis_tready && s_axis_tuser && !s_axis_tlast)
            start_new_frame();
        end

        ST_CAPTURE: begin
          if (s_axis_tvalid && s_axis_tready) begin
            if (s_axis_tuser ||
                (s_axis_tlast != (input_x == 9'd239))) begin
              protocol_error_sticky <= 1'b1;
              state <= ST_DROP;
              line_ready <= 1'b0;
            end else if (input_x == 9'd239) begin
              input_x <= 0;
              line_ready <= 1'b1;
              state <= ST_RENDER;
            end else begin
              input_x <= input_x + 1'b1;
            end
          end
        end

        ST_RENDER: begin
          if ((vertical_phase == V_ACTIVE) && !line_ready) begin
            input_x <= 0;
            state <= ST_CAPTURE;
          end else if (output_slot_available) begin
            if ((vertical_phase == V_TOP) || (vertical_phase == V_BOTTOM)) begin
              m_axis_tdata <= 24'h000000;
              m_axis_tvalid <= 1'b1;
              m_axis_tuser <= first_output_pixel;
              m_axis_tlast <= (horizontal_phase == H_FULL) &&
                              (horizontal_pixels_left == 1);
              first_output_pixel <= 1'b0;
              if (horizontal_pixels_left == 1)
                finish_output_row();
              else
                horizontal_pixels_left <= horizontal_pixels_left - 1'b1;
            end else begin
              case (horizontal_phase)
                H_LEFT: begin
                  m_axis_tdata <= 24'h000000;
                  m_axis_tvalid <= 1'b1;
                  m_axis_tuser <= first_output_pixel;
                  m_axis_tlast <= 1'b0;
                  first_output_pixel <= 1'b0;
                  if (horizontal_pixels_left == 1) begin
                    horizontal_phase <= H_ACTIVE;
                    horizontal_pixels_left <= active_width;
                  end else begin
                    horizontal_pixels_left <= horizontal_pixels_left - 1'b1;
                  end
                end

                H_ACTIVE: begin
                  if (active_pixel_can_emit) begin
                    m_axis_tdata <= current_pixel;
                    m_axis_tvalid <= 1'b1;
                    m_axis_tuser <= first_output_pixel;
                    m_axis_tlast <= 1'b0;
                    first_output_pixel <= 1'b0;

                    if (horizontal_repeat_left > 1) begin
                      horizontal_repeat_left <= horizontal_repeat_left - 1'b1;
                    end else if (horizontal_source_x < 8'd239) begin
                      horizontal_source_x <= horizontal_source_x + 1'b1;
                      horizontal_repeat_left <= scale_factor;
                      if (next_pixel_valid) begin
                        current_pixel <= next_pixel;
                        next_pixel_valid <= 1'b0;
                      end else if (line_read_pending) begin
                        current_pixel <= line_read_data;
                        line_read_pending <= 1'b0;
                      end
                    end else begin
                      current_pixel_valid <= 1'b0;
                      horizontal_repeat_left <= 0;
                    end

                    if (horizontal_pixels_left == 1) begin
                      horizontal_phase <= H_RIGHT;
                      horizontal_pixels_left <= right_pad_width;
                    end else begin
                      horizontal_pixels_left <= horizontal_pixels_left - 1'b1;
                    end
                  end
                end

                H_RIGHT: begin
                  m_axis_tdata <= 24'h000000;
                  m_axis_tvalid <= 1'b1;
                  m_axis_tuser <= first_output_pixel;
                  m_axis_tlast <= (horizontal_pixels_left == 1);
                  first_output_pixel <= 1'b0;
                  if (horizontal_pixels_left == 1)
                    finish_output_row();
                  else
                    horizontal_pixels_left <= horizontal_pixels_left - 1'b1;
                end

                default: begin
                  protocol_error_sticky <= 1'b1;
                  state <= ST_DROP;
                end
              endcase
            end
          end
        end

        default: begin
          state <= ST_DROP;
          protocol_error_sticky <= 1'b1;
        end
      endcase
    end
  end
endmodule
