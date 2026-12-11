module axis_route_formal (
  input wire        clk,
  input wire        aresetn,
  input wire        stream_flushn,
  input wire [3:0]  cfg,
  input wire [23:0] raw_data,
  input wire        raw_valid,
  input wire        raw_user,
  input wire        raw_last,
  input wire [23:0] scaled_data,
  input wire        scaled_valid,
  input wire        scaled_user,
  input wire        scaled_last,
  input wire        scaler_ready,
  input wire        output_ready
);
  wire raw_ready;
  wire [23:0] scaler_data;
  wire scaler_valid;
  wire scaler_user;
  wire scaler_last;
  wire scaled_ready;
  wire [23:0] output_data;
  wire output_valid;
  wire output_user;
  wire output_last;
  wire [31:0] debug_status;

  gba_axis_video_mode_route dut (
    .aclk(clk), .aresetn(aresetn), .stream_flushn(stream_flushn), .cfg(cfg),
    .s_axis_raw_tdata(raw_data), .s_axis_raw_tvalid(raw_valid),
    .s_axis_raw_tready(raw_ready), .s_axis_raw_tuser(raw_user),
    .s_axis_raw_tlast(raw_last),
    .m_axis_scaler_tdata(scaler_data), .m_axis_scaler_tvalid(scaler_valid),
    .m_axis_scaler_tready(scaler_ready), .m_axis_scaler_tuser(scaler_user),
    .m_axis_scaler_tlast(scaler_last),
    .s_axis_scaled_tdata(scaled_data), .s_axis_scaled_tvalid(scaled_valid),
    .s_axis_scaled_tready(scaled_ready), .s_axis_scaled_tuser(scaled_user),
    .s_axis_scaled_tlast(scaled_last),
    .m_axis_tdata(output_data), .m_axis_tvalid(output_valid),
    .m_axis_tready(output_ready), .m_axis_tuser(output_user),
    .m_axis_tlast(output_last), .scaler_protocol_error_sticky(1'b0),
    .debug_status(debug_status)
  );

  // 独立 2 项参考 FIFO 与代次标签，验证顺序不变与 flush 后不泄漏旧源像素
  reg f_past_valid = 1'b0;
  reg prev_valid = 1'b0;
  reg [27:0] ref_fifo [0:1];
  reg [1:0]  ref_frame_mode = 2'd0;
  reg [3:0]  ref_epoch [0:1];
  reg        ref_wptr = 1'b0;
  reg        ref_rptr = 1'b0;
  reg [1:0]  ref_count = 2'd0;
  reg [3:0]  flush_epoch = 4'd0;

  reg        prev_aresetn = 1'b0;
  reg        prev_flushn = 1'b0;
  reg        prev_raw_blocked = 1'b0;
  reg [25:0] prev_raw_word = 26'd0;
  reg        prev_scaled_blocked = 1'b0;
  reg [25:0] prev_scaled_word = 26'd0;
  reg        prev_cfg2 = 1'b0;
  reg        prev_out_blocked = 1'b0;
  reg [25:0] prev_out_word = 26'd0;

  // cover 观察寄存器
  reg cov_seen_raw_full = 1'b0;
  reg cov_seen_flush_after_raw = 1'b0;
  reg cov_seen_scaled_out = 1'b0;

  wire in_fire = dut.output_fifo_input_fire;
  wire out_fire = dut.output_fifo_output_fire;
  wire [27:0] in_word = {cfg[1:0], dut.selected_input_word};

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_valid <= f_past_valid;
    prev_aresetn <= aresetn;
    prev_flushn <= stream_flushn;
    prev_raw_blocked <= (aresetn && stream_flushn && raw_valid && !raw_ready);
    prev_raw_word <= {raw_user, raw_last, raw_data};
    prev_scaled_blocked <= (aresetn && stream_flushn && scaled_valid && !scaled_ready);
    prev_scaled_word <= {scaled_user, scaled_last, scaled_data};
    prev_cfg2 <= cfg[2];
    prev_out_blocked <= (aresetn && stream_flushn && output_valid && !output_ready);
    prev_out_word <= {output_user, output_last, output_data};

    if (!f_past_valid) begin
      assume(!aresetn);
    end

    // AXI4-Stream 生产者契约：被背压时保持有效且数据不变（复位和 flush 释放期间）
    if (f_past_valid && aresetn && stream_flushn && prev_raw_blocked) begin
      assume(raw_valid);
      assume({raw_user, raw_last, raw_data} == prev_raw_word);
    end
    if (f_past_valid && aresetn && stream_flushn && prev_scaled_blocked) begin
      assume(scaled_valid);
      assume({scaled_user, scaled_last, scaled_data} == prev_scaled_word);
    end

    // 源切换只允许在 PS 控制的 flush 有效期间发生
    if (f_past_valid && (cfg[2] != prev_cfg2))
      assume(!stream_flushn);

    // 仅在接收帧首时采用该项入队时的模式。
    if (!aresetn)
      ref_frame_mode <= 2'd0;
    else if (out_fire && ref_fifo[ref_rptr][25])
      ref_frame_mode <= ref_fifo[ref_rptr][27:26];

    // 参考 FIFO 状态更新
    if (!aresetn || !stream_flushn) begin
      ref_wptr <= 1'b0;
      ref_rptr <= 1'b0;
      ref_count <= 2'd0;
      if (f_past_valid && prev_aresetn && !stream_flushn)
        flush_epoch <= flush_epoch + 4'd1;
    end else begin
      if (in_fire) begin
        ref_fifo[ref_wptr] <= in_word;
        ref_epoch[ref_wptr] <= flush_epoch;
        ref_wptr <= ~ref_wptr;
      end
      if (out_fire)
        ref_rptr <= ~ref_rptr;
      case ({in_fire, out_fire})
        2'b10: ref_count <= ref_count + 2'd1;
        2'b01: ref_count <= ref_count - 2'd1;
        default: ref_count <= ref_count;
      endcase
    end

    // ==================== 复位后无界安全断言 ====================
    if (f_past_valid) begin
      // 指针与占用的 1-归纳同步不变量
      assert(dut.output_count <= 2'd2);
      assert(dut.output_count == ref_count);
      assert(dut.output_frame_mode == ref_frame_mode);
      assert(dut.output_write_ptr == ref_wptr);
      assert(dut.output_read_ptr == ref_rptr);
      assert((ref_count == 2'd1) == (ref_wptr != ref_rptr));

      // 不下溢、不溢出
      if (dut.output_count == 2'd0)
        assert(!dut.output_fifo_output_fire);
      if (dut.output_count == 2'd2)
        assert(!dut.output_fifo_input_fire);

      // 严格 FIFO 顺序及内容匹配（含两项满载时的次项不变量）
      assert(output_valid == (aresetn && stream_flushn && (ref_count != 2'd0)));
      if (ref_count != 2'd0) begin
        assert(dut.output_fifo[ref_rptr] == ref_fifo[ref_rptr]);
        assert({output_user, output_last, output_data} == ref_fifo[ref_rptr][25:0]);
        // 绝不泄漏 flush 之前的旧像素
        assert(ref_epoch[ref_rptr] == flush_epoch);
      end
      if (ref_count == 2'd2) begin
        assert(dut.output_fifo[~ref_rptr] == ref_fifo[~ref_rptr]);
        assert(ref_epoch[~ref_rptr] == flush_epoch);
      end

      // 输出背压稳定性
      if (prev_valid && aresetn && stream_flushn && prev_out_blocked) begin
        assert(output_valid);
        assert({output_user, output_last, output_data} == prev_out_word);
      end

      // flush 期间阻断所有接口并在下一拍彻底清空 FIFO
      if (!stream_flushn) begin
        assert(!output_valid);
        assert(!raw_ready);
        assert(!scaled_ready);
        assert(!scaler_valid);
      end
      if (prev_valid && !prev_flushn) begin
        assert(dut.output_count == 2'd0);
      end

      // 覆盖路径：raw 满 2 项且遇背压 -> flush 清空切换至 scaled 路径 -> scaled 输出像素
      if (aresetn && stream_flushn && !dut.game_path_active &&
          (dut.output_count == 2'd2) && !output_ready)
        cov_seen_raw_full <= 1'b1;
      if (cov_seen_raw_full && aresetn && !stream_flushn && cfg[2])
        cov_seen_flush_after_raw <= 1'b1;
      if (cov_seen_flush_after_raw && aresetn && stream_flushn &&
          dut.game_path_active && output_valid && output_ready)
        cov_seen_scaled_out <= 1'b1;
      cover(cov_seen_scaled_out);
    end
  end
endmodule
