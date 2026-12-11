`timescale 1ns/1ps

module tb_gba_axis_video_mode_route;
  reg aclk = 1'b0;
  reg aresetn = 1'b0;
  reg stream_flushn = 1'b1;
  reg [3:0] cfg = 4'b0000;
  reg [23:0] raw_data = 24'h000000;
  reg raw_valid = 1'b0;
  reg raw_user = 1'b0;
  reg raw_last = 1'b0;
  wire raw_ready;
  wire [23:0] scaler_data;
  wire scaler_valid;
  reg scaler_ready = 1'b0;
  wire scaler_user;
  wire scaler_last;
  reg [23:0] scaled_data = 24'h000000;
  reg scaled_valid = 1'b0;
  wire scaled_ready;
  reg scaled_user = 1'b0;
  reg scaled_last = 1'b0;
  wire [23:0] out_data;
  wire out_valid;
  reg out_ready = 1'b0;
  wire out_user;
  wire out_last;
  wire [31:0] debug_status;
  integer route_frame_output_count = 0;
  integer route_frame_expected_index;
  integer route_frame_width = 4;
  integer route_frame_height = 2;
  reg route_frame_score_enable = 1'b0;
  reg [23:0] route_frame_score_base = 24'h000000;

  always #5 aclk = ~aclk;

  gba_axis_video_mode_route #(
    .MODE_480_WIDTH(4), .MODE_480_HEIGHT(2),
    .MODE_720_WIDTH(5), .MODE_720_HEIGHT(3),
    .MODE_1080_WIDTH(6), .MODE_1080_HEIGHT(4)
  ) dut (
    .aclk(aclk), .aresetn(aresetn), .stream_flushn(stream_flushn), .cfg(cfg),
    .s_axis_raw_tdata(raw_data), .s_axis_raw_tvalid(raw_valid),
    .s_axis_raw_tready(raw_ready), .s_axis_raw_tuser(raw_user),
    .s_axis_raw_tlast(raw_last),
    .m_axis_scaler_tdata(scaler_data), .m_axis_scaler_tvalid(scaler_valid),
    .m_axis_scaler_tready(scaler_ready), .m_axis_scaler_tuser(scaler_user),
    .m_axis_scaler_tlast(scaler_last),
    .s_axis_scaled_tdata(scaled_data), .s_axis_scaled_tvalid(scaled_valid),
    .s_axis_scaled_tready(scaled_ready), .s_axis_scaled_tuser(scaled_user),
    .s_axis_scaled_tlast(scaled_last),
    .m_axis_tdata(out_data), .m_axis_tvalid(out_valid),
    .m_axis_tready(out_ready), .m_axis_tuser(out_user), .m_axis_tlast(out_last),
    .scaler_protocol_error_sticky(1'b0), .debug_status(debug_status)
  );

  always @(posedge aclk) begin
    if (!aresetn) begin
      route_frame_output_count = 0;
    end else if (route_frame_score_enable && out_valid && out_ready) begin
      route_frame_expected_index = route_frame_output_count;
      if (route_frame_expected_index >= (route_frame_width * route_frame_height))
        $fatal(1, "route emitted an extra output frame beat");
      if (out_data !== (route_frame_score_base + route_frame_expected_index))
        $fatal(1, "route frame data mismatch beat=%0d got=%h expected=%h",
               route_frame_expected_index, out_data,
               route_frame_score_base + route_frame_expected_index);
      if (out_user !== (route_frame_expected_index == 0))
        $fatal(1, "route frame SOF mismatch beat=%0d",
               route_frame_expected_index);
      if (out_last !== ((route_frame_expected_index % route_frame_width) ==
                        (route_frame_width - 1)))
        $fatal(1, "route frame EOL mismatch beat=%0d",
               route_frame_expected_index);
      route_frame_output_count = route_frame_output_count + 1;
    end
  end

  task automatic wait_route_sync;
    begin
      repeat (3) @(posedge aclk);
      #1;
    end
  endtask

  task automatic expect_output(input [23:0] data,
                              input user,
                              input last,
                              input [8*48-1:0] label);
    begin
      #1;
      if (!out_valid || out_data !== data || out_user !== user ||
          out_last !== last)
        $fatal(1, "%0s output mismatch: valid=%b data=%h user=%b last=%b",
               label, out_valid, out_data, out_user, out_last);
    end
  endtask

  task automatic send_complete_frame(input [1:0] output_mode,
                                     input game_path,
                                     input [23:0] data_base,
                                     input switch_mode_while_stalled);
    integer beat;
    reg accepted;
    reg toggle_before;
    begin
      case (output_mode)
        2'd0: begin route_frame_width = 4; route_frame_height = 2; end
        2'd1: begin route_frame_width = 5; route_frame_height = 3; end
        default: begin route_frame_width = 6; route_frame_height = 4; end
      endcase
      route_frame_output_count = 0;
      route_frame_score_base = data_base;
      route_frame_score_enable = 1'b1;
      toggle_before = debug_status[22];
      cfg = {1'b1, game_path, output_mode};
      out_ready = 1'b0;
      wait_route_sync();

      for (beat = 0; beat < (route_frame_width * route_frame_height);
           beat = beat + 1) begin
        @(negedge aclk);
        if (game_path) begin
          raw_valid = 1'b0;
          scaled_data = data_base + beat;
          scaled_valid = 1'b1;
          scaled_user = (beat == 0);
          scaled_last = ((beat % route_frame_width) == (route_frame_width - 1));
        end else begin
          scaled_valid = 1'b0;
          raw_data = data_base + beat;
          raw_valid = 1'b1;
          raw_user = (beat == 0);
          raw_last = ((beat % route_frame_width) == (route_frame_width - 1));
        end

        // Fill the two-beat route FIFO under backpressure, then release it.
        if (beat >= 2) out_ready = 1'b1;
        accepted = 1'b0;
        while (!accepted) begin
          @(posedge aclk);
          if ((game_path && scaled_ready) || (!game_path && raw_ready)) begin
            accepted = 1'b1;
          end else begin
            @(negedge aclk);
            out_ready = 1'b1;
          end
        end
        if (beat == 1) begin
          if (switch_mode_while_stalled) begin
            @(negedge aclk);
            cfg[1:0] = 2'd1;
          end
          repeat (3) @(posedge aclk);
          #1;
          if (debug_status[22] !== toggle_before)
            $fatal(1, "frame-complete toggle changed while EVIP was backpressuring");
        end
      end

      @(negedge aclk);
      raw_valid = 1'b0;
      scaled_valid = 1'b0;
      out_ready = 1'b1;
      wait (route_frame_output_count == (route_frame_width * route_frame_height));
      #1;
      if (debug_status[22] === toggle_before)
        $fatal(1, "complete EVIP-accepted frame did not toggle frame-close status");
      route_frame_score_enable = 1'b0;
    end
  endtask

  initial begin
    repeat (4) @(posedge aclk);
    @(negedge aclk);
    aresetn = 1'b1;
    wait_route_sync();

    // The UI source enters a two-beat FIFO. Downstream backpressure must not
    // feed combinationally back into the source-side TREADY.
    @(negedge aclk);
    raw_data = 24'h112233;
    raw_valid = 1'b1;
    raw_user = 1'b1;
    raw_last = 1'b0;
    scaled_valid = 1'b1;
    scaled_data = 24'hABCDEF;
    #1;
    if (!raw_ready || out_valid || scaler_valid || scaled_ready)
      $fatal(1, "UI route selection or initial FIFO readiness mismatch");
    @(posedge aclk);
    #1;
    expect_output(24'h112233, 1'b1, 1'b0, "UI beat 0");
    if (raw_ready !== 1'b1)
      $fatal(1, "UI input ready unexpectedly depends on downstream TREADY");

    @(negedge aclk);
    raw_data = 24'h445566;
    raw_user = 1'b0;
    raw_last = 1'b1;
    @(posedge aclk);
    #1;
    expect_output(24'h112233, 1'b1, 1'b0, "stalled UI beat 0");
    if (raw_ready !== 1'b0)
      $fatal(1, "two-entry FIFO did not deassert TREADY when full");

    @(negedge aclk);
    raw_data = 24'h778899;
    raw_user = 1'b0;
    raw_last = 1'b1;
    #1;
    if (raw_ready !== 1'b0)
      $fatal(1, "full FIFO accepted an extra UI beat");
    raw_valid = 1'b0;
    out_ready = 1'b1;
    @(posedge aclk);
    #1;
    expect_output(24'h445566, 1'b0, 1'b1, "UI beat 1");
    if (raw_ready !== 1'b1)
      $fatal(1, "FIFO did not reopen after an output dequeue");

    @(negedge aclk);
    raw_valid = 1'b1;
    @(posedge aclk);
    #1;
    expect_output(24'h778899, 1'b0, 1'b1, "UI beat 2");
    @(negedge aclk);
    raw_valid = 1'b0;
    @(posedge aclk);
    #1;
    if (out_valid)
      $fatal(1, "UI FIFO did not become empty after all beats transferred");

    // Switching GBA mode sends raw input to the scaler and accepts only the
    // scaler's completed canvas into the shared route FIFO.
    @(negedge aclk);
    raw_valid = 1'b0;
    scaled_valid = 1'b0;
    cfg = 4'b1101;
    wait_route_sync();
    raw_data = 24'h010203;
    raw_valid = 1'b1;
    raw_user = 1'b1;
    raw_last = 1'b1;
    scaled_data = 24'hA1B2C3;
    scaled_valid = 1'b1;
    scaled_user = 1'b1;
    scaled_last = 1'b1;
    scaler_ready = 1'b0;
    out_ready = 1'b0;
    #1;
    if (!scaler_valid || scaler_data !== 24'h010203 || !scaler_user ||
        !scaler_last || raw_ready || !scaled_ready || out_valid)
      $fatal(1, "GBA source selection or FIFO input handshake mismatch");
    @(posedge aclk);
    #1;
    expect_output(24'hA1B2C3, 1'b1, 1'b1, "GBA beat 0");
    if (!scaled_ready)
      $fatal(1, "GBA scaler TREADY depends combinationally on EVIP TREADY");

    // Reset bit 4 flushes queued output during the PS-controlled stream stop.
    @(negedge aclk);
    stream_flushn = 1'b0;
    #1;
    if (out_valid || scaled_ready || scaler_valid || raw_ready)
      $fatal(1, "stream flush did not isolate both AXI directions");
    @(posedge aclk);
    #1;
    raw_valid = 1'b0;
    scaled_valid = 1'b0;
    stream_flushn = 1'b1;
    cfg = 4'b1001;
    wait_route_sync();

    // Return to UI while a stale scaler beat is present. The flush must have
    // removed it, and the new UI frame must be the only output seen.
    raw_data = 24'h0A0B0C;
    raw_valid = 1'b1;
    raw_user = 1'b1;
    raw_last = 1'b1;
    scaled_valid = 1'b1;
    scaled_data = 24'hD0E0F0;
    #1;
    if (out_valid || scaler_valid || scaled_ready || !raw_ready)
      $fatal(1, "UI route leaked scaler data or did not accept the UI source");
    @(posedge aclk);
    #1;
    expect_output(24'h0A0B0C, 1'b1, 1'b1, "UI after source change");

    // Start a clean checker epoch. The source-selection smoke above uses short
    // synthetic streams; the following tests exercise complete frame closure.
    @(negedge aclk);
    aresetn = 1'b0;
    stream_flushn = 1'b1;
    cfg = 4'b0000;
    raw_valid = 1'b0;
    scaled_valid = 1'b0;
    out_ready = 1'b1;
    repeat (4) @(posedge aclk);
    @(negedge aclk);
    aresetn = 1'b1;
    wait_route_sync();

    send_complete_frame(2'd0, 1'b0, 24'h100000, 1'b0);
    send_complete_frame(2'd0, 1'b1, 24'h200000, 1'b0);
    send_complete_frame(2'd1, 1'b0, 24'h300000, 1'b0);
    send_complete_frame(2'd1, 1'b1, 24'h400000, 1'b0);
    send_complete_frame(2'd2, 1'b0, 24'h500000, 1'b0);
    send_complete_frame(2'd2, 1'b1, 24'h600000, 1'b0);
    send_complete_frame(2'd3, 1'b0, 24'h700000, 1'b0);
    send_complete_frame(2'd3, 1'b1, 24'h800000, 1'b0);

    // 帧首滞留在 FIFO 时更新模式，整个旧帧仍应按 480p 正常结束。
    send_complete_frame(2'd0, 1'b0, 24'h900000, 1'b1);
    if (debug_status[31])
      $fatal(1, "Config update corrupted a queued frame");
    send_complete_frame(2'd1, 1'b0, 24'hA00000, 1'b0);

    // A partial frame followed by stream flush must never be acknowledged as
    // complete; the monitor must retain an explicit protocol error instead.
    begin : check_partial_flush
      reg toggle_before;
      toggle_before = debug_status[22];
      @(negedge aclk);
      cfg = 4'b1000;
      wait_route_sync();
      @(negedge aclk);
      raw_data = 24'h300000;
      raw_valid = 1'b1;
      raw_user = 1'b1;
      raw_last = 1'b0;
      out_ready = 1'b1;
      while (!raw_ready) @(negedge aclk);
      @(posedge aclk);
      @(negedge aclk);
      raw_valid = 1'b0;
      @(posedge aclk);
      #1;
      if (debug_status[22] !== toggle_before)
        $fatal(1, "partial frame incorrectly toggled frame-close status");
      @(negedge aclk);
      stream_flushn = 1'b0;
      @(posedge aclk);
      #1;
      if (debug_status[22] !== toggle_before || !debug_status[31])
        $fatal(1, "partial-frame flush was not reported or was acknowledged");
    end

    $display("GBA_AXIS_VIDEO_MODE_ROUTE_PASS complete_frames=10 modes=4 partial_flush=1 mode_update_stalled=1");
    $finish;
  end

  initial begin
    #1000000;
    $fatal(1, "timeout in video-mode route test");
  end
endmodule
