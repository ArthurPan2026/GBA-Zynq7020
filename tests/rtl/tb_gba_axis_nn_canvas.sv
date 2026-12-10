`timescale 1ns/1ps

module tb_gba_axis_nn_canvas;
  reg clk = 1'b0;
  reg resetn = 1'b0;
  reg [3:0] cfg = 4'd0;
  reg [23:0] s_data = 24'd0;
  reg s_valid = 1'b0;
  wire s_ready;
  reg s_user = 1'b0;
  reg s_last = 1'b0;
  wire [23:0] m_data;
  wire m_valid;
  reg m_ready = 1'b1;
  wire m_user;
  wire m_last;
  wire protocol_error;

  integer cycle_count = 0;
  integer mode_index;
  integer output_count = 0;
  integer canvas_w;
  integer canvas_h;
  integer scale;
  integer active_w;
  integer active_h;
  integer offset_x;
  integer offset_y;
  integer expected_x;
  integer expected_y;
  integer source_x;
  integer source_y;
  integer expected_beats;
  reg stalled_previous = 1'b0;
  reg [23:0] stalled_data = 24'd0;
  reg stalled_user = 1'b0;
  reg stalled_last = 1'b0;

  always #3.333 clk = ~clk;

  gba_axis_nn_canvas dut (
    .aclk(clk), .aresetn(resetn), .cfg(cfg),
    .s_axis_tdata(s_data), .s_axis_tvalid(s_valid),
    .s_axis_tready(s_ready), .s_axis_tuser(s_user), .s_axis_tlast(s_last),
    .m_axis_tdata(m_data), .m_axis_tvalid(m_valid),
    .m_axis_tready(m_ready), .m_axis_tuser(m_user), .m_axis_tlast(m_last),
    .protocol_error_sticky(protocol_error)
  );

  always @(negedge clk) begin
    if (!resetn)
      m_ready = 1'b1;
    else
      m_ready = ((cycle_count % 23) != 4) && ((cycle_count % 23) != 5) &&
                ((cycle_count % 23) != 6);
  end

  always @(posedge clk) begin
    if (!resetn) begin
      cycle_count <= 0;
      stalled_previous <= 1'b0;
    end else begin
      cycle_count <= cycle_count + 1;
      if (cycle_count > 20000000)
        $fatal(1, "GBA scaler timeout mode=%0d output=%0d/%0d",
               cfg[1:0], output_count, expected_beats);

      if (stalled_previous &&
          (!m_valid || (m_data !== stalled_data) ||
           (m_user !== stalled_user) || (m_last !== stalled_last)))
        $fatal(1, "AXI output changed while stalled mode=%0d beat=%0d",
               cfg[1:0], output_count);
      stalled_previous <= m_valid && !m_ready;
      if (m_valid && !m_ready) begin
        stalled_data <= m_data;
        stalled_user <= m_user;
        stalled_last <= m_last;
      end

      if (m_valid && m_ready) begin
        if (output_count >= expected_beats)
          $fatal(1, "GBA scaler emitted an extra beat mode=%0d", cfg[1:0]);
        expected_x = output_count % canvas_w;
        expected_y = output_count / canvas_w;
        if (m_user !== ((expected_x == 0) && (expected_y == 0)))
          $fatal(1, "SOF mismatch mode=%0d at (%0d,%0d)",
                 cfg[1:0], expected_x, expected_y);
        if (m_last !== (expected_x == canvas_w - 1))
          $fatal(1, "EOL mismatch mode=%0d at (%0d,%0d)",
                 cfg[1:0], expected_x, expected_y);

        if ((expected_x >= offset_x) &&
            (expected_x < offset_x + active_w) &&
            (expected_y >= offset_y) &&
            (expected_y < offset_y + active_h)) begin
          source_x = (expected_x - offset_x) / scale;
          source_y = (expected_y - offset_y) / scale;
          if (m_data !== source_pixel(source_x, source_y))
            $fatal(1, "pixel mismatch mode=%0d out=(%0d,%0d) src=(%0d,%0d) got=%h expected=%h",
                   cfg[1:0], expected_x, expected_y, source_x, source_y,
                   m_data, source_pixel(source_x, source_y));
        end else if (m_data !== 24'h000000) begin
          $fatal(1, "border is not black mode=%0d at (%0d,%0d) data=%h",
                 cfg[1:0], expected_x, expected_y, m_data);
        end
        output_count <= output_count + 1;
      end
    end
  end

  function [23:0] source_pixel;
    input integer x;
    input integer y;
    begin
      source_pixel = (((y & 255) << 16) | ((x & 255) << 8) |
                      ((x ^ y) & 255));
    end
  endfunction

  task configure_mode;
    input [1:0] mode;
    begin
      cfg = {2'b000, mode};
      case (mode)
        2'd0: begin
          canvas_w = 640; canvas_h = 480; scale = 2;
          active_w = 480; active_h = 320; offset_x = 80; offset_y = 80;
        end
        2'd1: begin
          canvas_w = 1280; canvas_h = 720; scale = 4;
          active_w = 960; active_h = 640; offset_x = 160; offset_y = 40;
        end
        default: begin
          canvas_w = 1920; canvas_h = 1080; scale = 6;
          active_w = 1440; active_h = 960; offset_x = 240; offset_y = 60;
        end
      endcase
      expected_beats = canvas_w * canvas_h;
      output_count = 0;
    end
  endtask

  task send_beat;
    input [23:0] data;
    input user;
    input last;
    begin
      @(negedge clk);
      s_data = data;
      s_user = user;
      s_last = last;
      s_valid = 1'b1;
      begin : wait_for_handshake
        forever begin
          @(posedge clk);
          if (s_ready) disable wait_for_handshake;
        end
      end
    end
  endtask

  task send_frame;
    integer x;
    integer y;
    begin
      for (y = 0; y < 160; y = y + 1) begin
        for (x = 0; x < 240; x = x + 1) begin
          if ((x == 0) && (y == 0))
            send_beat(source_pixel(x,y), 1'b1, 1'b0);
          else
            send_beat(source_pixel(x,y), 1'b0, (x == 239));
        end
      end
      @(negedge clk);
      s_valid = 1'b0;
      s_user = 1'b0;
      s_last = 1'b0;
    end
  endtask

  task run_mode;
    input [1:0] mode;
    begin
      resetn = 1'b0;
      s_valid = 1'b0;
      configure_mode(mode);
      repeat (4) @(posedge clk);
      @(negedge clk);
      resetn = 1'b1;
      send_frame();
      wait (output_count == expected_beats);
      repeat (3) @(posedge clk);
      if (m_valid || protocol_error)
        $fatal(1, "GBA scaler did not finish cleanly mode=%0d", mode);
      $display("GBA_NN_CANVAS_MODE_PASS mode=%0d size=%0dx%0d scale=%0d beats=%0d",
               mode, canvas_w, canvas_h, scale, expected_beats);
    end
  endtask

  initial begin
    run_mode(2'd0);
    run_mode(2'd1);
    run_mode(2'd2);
    run_mode(2'd3);

    resetn = 1'b0;
    s_valid = 1'b0;
    configure_mode(2'd0);
    repeat (4) @(posedge clk);
    @(negedge clk);
    resetn = 1'b1;
    send_beat(source_pixel(0,0), 1'b1, 1'b1);
    repeat (3) @(posedge clk);
    if (!protocol_error || m_valid)
      $fatal(1, "malformed one-pixel source line was not rejected");

    $display("GBA_NN_CANVAS_PASS modes=4 malformed=1");
    $finish;
  end
endmodule
