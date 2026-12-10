module nn_canvas_formal #(
  parameter integer COVER_MODE = -1
) (
  input wire        clk,
  input wire        aresetn,
  input wire [3:0]  cfg,
  input wire [23:0] s_data,
  input wire        s_valid,
  input wire        s_user,
  input wire        s_last,
  input wire        m_ready
);
  wire s_ready;
  wire [23:0] m_data;
  wire m_valid;
  wire m_user;
  wire m_last;
  wire protocol_error;

  gba_axis_nn_canvas dut (
    .aclk(clk), .aresetn(aresetn), .cfg(cfg),
    .s_axis_tdata(s_data), .s_axis_tvalid(s_valid),
    .s_axis_tready(s_ready), .s_axis_tuser(s_user), .s_axis_tlast(s_last),
    .m_axis_tdata(m_data), .m_axis_tvalid(m_valid),
    .m_axis_tready(m_ready), .m_axis_tuser(m_user), .m_axis_tlast(m_last),
    .protocol_error_sticky(protocol_error)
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

  function automatic [10:0] canvas_width(input [1:0] mode);
    case (mode)
      2'd0: canvas_width = 11'd640;
      2'd1: canvas_width = 11'd1280;
      default: canvas_width = 11'd1920;
    endcase
  endfunction
  function automatic [10:0] canvas_height(input [1:0] mode);
    case (mode)
      2'd0: canvas_height = 11'd480;
      2'd1: canvas_height = 11'd720;
      default: canvas_height = 11'd1080;
    endcase
  endfunction
  function automatic [10:0] active_left(input [1:0] mode);
    case (mode)
      2'd0: active_left = 11'd80;
      2'd1: active_left = 11'd160;
      default: active_left = 11'd240;
    endcase
  endfunction
  function automatic [10:0] active_width_fn(input [1:0] mode);
    case (mode)
      2'd0: active_width_fn = 11'd480;
      2'd1: active_width_fn = 11'd960;
      default: active_width_fn = 11'd1440;
    endcase
  endfunction
  function automatic [10:0] active_top(input [1:0] mode);
    case (mode)
      2'd0: active_top = 11'd80;
      2'd1: active_top = 11'd40;
      default: active_top = 11'd60;
    endcase
  endfunction
  function automatic [10:0] active_height_fn(input [1:0] mode);
    case (mode)
      2'd0: active_height_fn = 11'd320;
      2'd1: active_height_fn = 11'd640;
      default: active_height_fn = 11'd960;
    endcase
  endfunction
  function automatic [2:0] scale_factor_fn(input [1:0] mode);
    case (mode)
      2'd0: scale_factor_fn = 3'd2;
      2'd1: scale_factor_fn = 3'd4;
      default: scale_factor_fn = 3'd6;
    endcase
  endfunction

  reg f_past_valid = 1'b0;
  reg [1:0] reset_count = 2'd0;
  reg prev_aresetn = 1'b0;
  reg [1:0] prev_cfg_mode = 2'd0;
  reg prev_s_blocked = 1'b0;
  reg [25:0] prev_s_word = 26'd0;
  reg prev_m_blocked = 1'b0;
  reg [25:0] prev_m_word = 26'd0;
  reg prev_protocol_error = 1'b0;

  // 幽灵输入坐标与输出帧跟踪器（emit 侧跟踪即将写入 m_axis_* 的像素坐标；
  // buf 侧跟踪当前已锁存在 m_axis_* 寄存器中的像素坐标，彻底消除 1 拍延迟并实现 1-归纳）
  reg [8:0]  in_x = 9'd0;
  reg [7:0]  in_y = 8'd0;
  reg        mode_locked = 1'b0;
  reg [1:0]  frame_mode = 2'd0;

  reg        emit_active = 1'b0;
  reg [10:0] emit_x = 11'd0;
  reg [10:0] emit_y = 11'd0;
  reg [7:0]  emit_src_x = 8'd0;
  reg [2:0]  emit_h_rep = 3'd0;

  reg        buf_valid = 1'b0;
  reg [10:0] buf_x = 11'd0;
  reg [10:0] buf_y = 11'd0;
  reg [7:0]  buf_src_x = 8'd0;

  wire [10:0] w_frame = canvas_width(frame_mode);
  wire [10:0] h_frame = canvas_height(frame_mode);
  wire [10:0] l_frame = active_left(frame_mode);
  wire [10:0] a_width = active_width_fn(frame_mode);
  wire [10:0] t_frame = active_top(frame_mode);
  wire [10:0] a_height = active_height_fn(frame_mode);
  wire [2:0]  s_frame = scale_factor_fn(frame_mode);
  wire [11:0] r_edge  = {1'b0, l_frame} + {1'b0, a_width};
  wire [11:0] b_edge  = {1'b0, t_frame} + {1'b0, a_height};

  // DUT 实际向 m_axis_* 装载新像素的条件
  wire dut_will_emit = (dut.state == ST_RENDER) &&
                       !((dut.vertical_phase == V_ACTIVE) && !dut.line_ready) &&
                       dut.output_slot_available &&
                       ((dut.vertical_phase != V_ACTIVE) ||
                        (dut.horizontal_phase != H_ACTIVE) ||
                        dut.active_pixel_can_emit);

  wire buf_in_active = (buf_x >= l_frame) && ({1'b0, buf_x} < r_edge) &&
                       (buf_y >= t_frame) && ({1'b0, buf_y} < b_edge);

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_aresetn <= aresetn;
    prev_cfg_mode <= cfg[1:0];
    prev_s_blocked <= (aresetn && s_valid && !s_ready);
    prev_s_word <= {s_user, s_last, s_data};
    prev_m_blocked <= (aresetn && m_valid && !m_ready);
    prev_m_word <= {m_user, m_last, m_data};
    prev_protocol_error <= protocol_error;

    if (reset_count < 2'd2) begin
      assume(!aresetn);
      reset_count <= reset_count + 2'd1;
    end else if (COVER_MODE >= 0) begin
      assume(aresetn);
    end

    // 输出模式假设只在复位/flush 期间切换
    if (f_past_valid && aresetn && prev_aresetn)
      assume(cfg[1:0] == prev_cfg_mode);

    if (!aresetn) begin
      in_x <= 9'd0;
      in_y <= 8'd0;
      mode_locked <= 1'b0;
      frame_mode <= 2'd0;
      emit_active <= 1'b0;
      emit_x <= 11'd0;
      emit_y <= 11'd0;
      emit_src_x <= 8'd0;
      emit_h_rep <= 3'd0;
      buf_valid <= 1'b0;
      buf_x <= 11'd0;
      buf_y <= 11'd0;
      buf_src_x <= 8'd0;
    end else begin
      // 合规 240x160 AXI4-Stream 视频源假设（安全证明允许任意 s_valid 气泡与 m_ready 背压）
      if (s_valid) begin
        assume(s_user == ((in_x == 9'd0) && (in_y == 8'd0)));
        assume(s_last == (in_x == 9'd239));
      end
      if (prev_s_blocked) begin
        assume(s_valid);
        assume({s_user, s_last, s_data} == prev_s_word);
      end
      if (COVER_MODE >= 0) begin
        assume(cfg[1:0] == COVER_MODE[1:0]);
        assume(s_valid);
        assume(m_ready);
      end

      if (s_valid && s_ready) begin
        if (in_x == 9'd239) begin
          in_x <= 9'd0;
          if (in_y == 8'd159)
            in_y <= 8'd0;
          else
            in_y <= in_y + 8'd1;
        end else begin
          in_x <= in_x + 9'd1;
        end
        if (s_user && !s_last) begin
          frame_mode <= cfg[1:0];
          mode_locked <= 1'b1;
          emit_active <= 1'b1;
          emit_x <= 11'd0;
          emit_y <= 11'd0;
          emit_src_x <= 8'd0;
          emit_h_rep <= 3'd0;
        end
      end

      // 输出寄存器影子更新
      if (dut_will_emit) begin
        buf_valid <= 1'b1;
        buf_x <= emit_x;
        buf_y <= emit_y;
        buf_src_x <= emit_src_x;

        if (emit_x == (w_frame - 11'd1)) begin
          emit_x <= 11'd0;
          emit_src_x <= 8'd0;
          emit_h_rep <= 3'd0;
          if (emit_y == (h_frame - 11'd1)) begin
            emit_active <= 1'b0;
            emit_y <= 11'd0;
          end else begin
            emit_y <= emit_y + 11'd1;
          end
        end else begin
          emit_x <= emit_x + 11'd1;
          if ((emit_x >= l_frame) && ({1'b0, emit_x} < r_edge) &&
              (emit_y >= t_frame) && ({1'b0, emit_y} < b_edge)) begin
            if (emit_h_rep + 3'd1 == s_frame) begin
              emit_h_rep <= 3'd0;
              emit_src_x <= emit_src_x + 8'd1;
            end else begin
              emit_h_rep <= emit_h_rep + 3'd1;
            end
          end
        end
      end else if (m_valid && m_ready) begin
        buf_valid <= 1'b0;
      end

      // ==================== 复位后 AXI4-Stream 与几何无界安全断言 ====================
      if (prev_aresetn) begin
        // 1. 输出背压稳定性
        if (prev_m_blocked) begin
          assert(m_valid);
          assert({m_user, m_last, m_data} == prev_m_word);
        end
        if (prev_protocol_error)
          assert(protocol_error);

        // 2. 合规输入下绝不报错、绝不进入 ST_DROP
        assert(!protocol_error);
        assert(dut.state != ST_DROP);
        assert(in_x <= 9'd239);
        assert(in_y <= 8'd159);
        assert(m_valid == buf_valid);

        // 3. 当前输出寄存器 m_axis_* 的精确 SOF / EOL / 黑边 / 最近邻像素复制断言
        if (m_valid) begin
          assert(mode_locked);
          assert(buf_x < w_frame);
          assert(buf_y < h_frame);
          assert(m_user == ((buf_x == 11'd0) && (buf_y == 11'd0)));
          assert(m_last == (buf_x == (w_frame - 11'd1)));
          if (!buf_in_active) begin
            assert(m_data == 24'h000000);
          end else begin
            assert(buf_src_x <= 8'd239);
            assert(m_data == dut.line_buffer[buf_src_x]);
          end
        end

        // 4. 辅助归纳不变量：将 DUT 内部状态机、模式参数与行缓存流水线绑定到幽灵坐标
        if (dut.state == ST_WAIT_SOF) begin
          assert(!emit_active);
          assert(!dut.first_output_pixel);
          assert(!dut.line_ready);
          assert(!dut.current_pixel_valid && !dut.next_pixel_valid && !dut.line_read_pending);
          assert(in_x == 9'd0 && in_y == 8'd0);
        end else begin
          assert(mode_locked);
          assert(emit_active);
          assert(dut.canvas_width == w_frame);
          assert(dut.active_width == a_width);
          assert(dut.left_pad_width == l_frame);
          assert(dut.right_pad_width == l_frame);
          assert(dut.scale_factor == s_frame);
          assert(dut.source_line <= 8'd159);
          assert(dut.first_output_pixel == ((emit_x == 11'd0) && (emit_y == 11'd0)));
          assert(emit_x < w_frame);
          assert(emit_y < h_frame);

          // 输入行捕获位置同步
          if (dut.state == ST_CAPTURE) begin
            assert(!dut.line_ready);
            assert(!dut.current_pixel_valid && !dut.next_pixel_valid && !dut.line_read_pending);
            assert(dut.horizontal_source_x == 8'd0);
            assert(dut.input_x == in_x);
            assert(dut.source_line == in_y);
            // 捕获阶段只发生在首行 (V_TOP) 或活跃行起点 (V_ACTIVE, H_LEFT, vertical_repeat==0)
            if (dut.source_line == 8'd0) begin
              assert(dut.vertical_phase == V_TOP);
              assert(dut.top_rows_left == t_frame);
              assert(dut.bottom_rows_left == t_frame);
              assert(dut.horizontal_phase == H_FULL);
              assert(dut.horizontal_pixels_left == w_frame);
              assert(emit_x == 11'd0 && emit_y == 11'd0);
              assert(emit_src_x == 8'd0 && emit_h_rep == 3'd0);
              assert(dut.input_x >= 9'd1);
              assert(!m_valid);
            end else begin
              assert(dut.vertical_phase == V_ACTIVE);
              assert(dut.vertical_repeat == 3'd0);
              assert(dut.horizontal_phase == H_LEFT);
              assert(dut.horizontal_pixels_left == l_frame);
              assert(dut.bottom_rows_left == t_frame);
              assert(emit_x == 11'd0);
              assert(emit_src_x == 8'd0 && emit_h_rep == 3'd0);
              assert(emit_y == (t_frame + ({3'd0, dut.source_line} * {8'd0, s_frame})));
              // 正在捕获新行时，若 m_axis_* 仍有上一行最后一个右黑边像素，绝不会是活跃区像素
              if (m_valid) assert(!buf_in_active);
            end
          end else begin
            // ST_RENDER
            assert(in_x == 9'd0);
            if (dut.vertical_phase == V_TOP) begin
              assert(dut.line_ready);
              assert(!dut.current_pixel_valid && !dut.next_pixel_valid && !dut.line_read_pending);
              assert(dut.source_line == 8'd0);
              assert(in_y == 8'd1);
              assert(dut.horizontal_phase == H_FULL);
              assert(dut.bottom_rows_left == t_frame);
              assert((dut.top_rows_left >= 11'd1) && (dut.top_rows_left <= t_frame));
              assert(emit_y == (t_frame - dut.top_rows_left));
              assert((dut.horizontal_pixels_left >= 11'd1) && (dut.horizontal_pixels_left <= w_frame));
              assert(emit_x == (w_frame - dut.horizontal_pixels_left));
              assert(emit_src_x == 8'd0 && emit_h_rep == 3'd0);
            end else if (dut.vertical_phase == V_ACTIVE) begin
              assert(dut.line_ready);
              assert(in_y == ((dut.source_line == 8'd159) ? 8'd0 : (dut.source_line + 8'd1)));
              assert(dut.vertical_repeat < s_frame);
              assert(dut.bottom_rows_left == t_frame);
              assert(emit_y == (t_frame + ({3'd0, dut.source_line} * {8'd0, s_frame}) +
                                {8'd0, dut.vertical_repeat}));
              if (dut.horizontal_phase == H_LEFT) begin
                assert((dut.horizontal_pixels_left >= 11'd1) && (dut.horizontal_pixels_left <= l_frame));
                assert(emit_x == (l_frame - dut.horizontal_pixels_left));
                assert(emit_src_x == 8'd0 && emit_h_rep == 3'd0);
                assert(dut.horizontal_source_x == 8'd0);
                assert(!dut.next_pixel_valid);
                if (dut.horizontal_pixels_left == (l_frame - 11'd1))
                  assert(dut.current_pixel_valid || dut.line_read_pending);
                if (dut.horizontal_pixels_left <= (l_frame - 11'd2))
                  assert(dut.current_pixel_valid);
                if (dut.current_pixel_valid) begin
                  assert(dut.horizontal_repeat_left == s_frame);
                  assert(dut.current_pixel == dut.line_buffer[8'd0]);
                  assert(!dut.line_read_pending);
                end else if (dut.line_read_pending) begin
                  assert(dut.line_read_data == dut.line_buffer[8'd0]);
                end
              end else if (dut.horizontal_phase == H_ACTIVE) begin
                assert((dut.horizontal_pixels_left >= 11'd1) && (dut.horizontal_pixels_left <= a_width));
                assert(emit_x == (l_frame + (a_width - dut.horizontal_pixels_left)));
                assert(dut.horizontal_source_x == emit_src_x);
                assert(emit_src_x <= 8'd239);
                assert(emit_h_rep < s_frame);
                assert((emit_x - l_frame) == ({3'd0, emit_src_x} * {8'd0, s_frame} + {8'd0, emit_h_rep}));
                assert(dut.current_pixel_valid);
                assert(dut.horizontal_repeat_left == (s_frame - emit_h_rep));
                assert(dut.current_pixel == dut.line_buffer[emit_src_x]);
                if (dut.next_pixel_valid) begin
                  assert(emit_src_x < 8'd239);
                  assert(dut.next_pixel == dut.line_buffer[emit_src_x + 8'd1]);
                  assert(!dut.line_read_pending);
                end
                if (dut.line_read_pending) begin
                  assert(emit_src_x < 8'd239);
                  assert(!dut.next_pixel_valid);
                  assert(dut.line_read_data == dut.line_buffer[emit_src_x + 8'd1]);
                end
              end else begin
                assert(dut.horizontal_phase == H_RIGHT);
                assert(!dut.current_pixel_valid && !dut.next_pixel_valid && !dut.line_read_pending);
                assert((dut.horizontal_pixels_left >= 11'd1) && (dut.horizontal_pixels_left <= l_frame));
                assert(emit_x == (r_edge[10:0] + (l_frame - dut.horizontal_pixels_left)));
              end
            end else begin
              assert(dut.vertical_phase == V_BOTTOM);
              assert(!dut.line_ready);
              assert(!dut.current_pixel_valid && !dut.next_pixel_valid && !dut.line_read_pending);
              assert(in_y == 8'd0);
              assert(dut.horizontal_phase == H_FULL);
              assert((dut.bottom_rows_left >= 11'd1) && (dut.bottom_rows_left <= t_frame));
              assert(emit_y == (b_edge[10:0] + (t_frame - dut.bottom_rows_left)));
              assert((dut.horizontal_pixels_left >= 11'd1) && (dut.horizontal_pixels_left <= w_frame));
              assert(emit_x == (w_frame - dut.horizontal_pixels_left));
              if (m_valid) assert(!buf_in_active);
            end
          end
        end
      end

      // 覆盖目标：复位释放后到达所选输出模式的首帧 SOF 输出
      if (COVER_MODE >= 0) begin
        cover(mode_locked && m_valid && m_user && (frame_mode == COVER_MODE[1:0]));
      end
    end
  end
endmodule

module nn_canvas_mode_480_formal (
  input wire        clk,
  input wire        aresetn,
  input wire [3:0]  cfg,
  input wire [23:0] s_data,
  input wire        s_valid,
  input wire        s_user,
  input wire        s_last,
  input wire        m_ready
);
  nn_canvas_formal #(.COVER_MODE(0)) u_cover (.*);
endmodule

module nn_canvas_mode_720_formal (
  input wire        clk,
  input wire        aresetn,
  input wire [3:0]  cfg,
  input wire [23:0] s_data,
  input wire        s_valid,
  input wire        s_user,
  input wire        s_last,
  input wire        m_ready
);
  nn_canvas_formal #(.COVER_MODE(1)) u_cover (.*);
endmodule

module nn_canvas_mode_1080p30_formal (
  input wire        clk,
  input wire        aresetn,
  input wire [3:0]  cfg,
  input wire [23:0] s_data,
  input wire        s_valid,
  input wire        s_user,
  input wire        s_last,
  input wire        m_ready
);
  nn_canvas_formal #(.COVER_MODE(2)) u_cover (.*);
endmodule

module nn_canvas_mode_1080p60_formal (
  input wire        clk,
  input wire        aresetn,
  input wire [3:0]  cfg,
  input wire [23:0] s_data,
  input wire        s_valid,
  input wire        s_user,
  input wire        s_last,
  input wire        m_ready
);
  nn_canvas_formal #(.COVER_MODE(3)) u_cover (.*);
endmodule
