`timescale 1ns/1ps

module tb_gba_evip_axis_frame_pad;
  localparam integer ACTIVE_WIDTH = 1080;
  localparam integer ACTIVE_HEIGHT = 720;
  localparam integer OUTPUT_WIDTH = 1280;
  localparam integer OUTPUT_HEIGHT = 720;

  reg clk = 1'b0;
  reg resetn = 1'b0;
  reg [3:0] cfg = 4'b1101; // frame-pad released, GAME, 720p60
  reg [23:0] s_data = 24'b0; // AMD AXI Video RBG packing
  reg s_valid = 1'b0;
  wire s_ready;
  reg s_user = 1'b0;
  reg s_last = 1'b0;
  wire [23:0] m_data;
  wire m_valid;
  wire m_ready;
  wire m_user;
  wire m_last;
  wire axis_error;

  reg [31:0] cycles = 0;
  integer output_beats = 0;
  integer out_x = 0;
  integer out_y = 0;
  integer in_row;
  integer in_col;
  integer out_row;
  integer out_col;
  reg [7:0] exp_r;
  reg [7:0] exp_g;
  reg [7:0] exp_b;
  reg [23:0] exp_data;

  always #5 clk = ~clk;

  always @(posedge clk) begin
    if (!resetn)
      cycles <= 0;
    else
      cycles <= cycles + 1;
  end

  assign m_ready = (cycles[2:0] != 3'b011);

  gba_axis_frame_pad frame_pad (
    .aclk(clk), .aresetn(resetn), .cfg(cfg),
    .s_axis_tdata(s_data),
    .s_axis_tvalid(s_valid), .s_axis_tready(s_ready),
    .s_axis_tuser(s_user), .s_axis_tlast(s_last),
    .m_axis_tdata(m_data), .m_axis_tvalid(m_valid),
    .m_axis_tready(m_ready), .m_axis_tuser(m_user),
    .m_axis_tlast(m_last), .protocol_error_sticky(axis_error)
  );

  always @(posedge clk) begin
    if (resetn && m_valid && m_ready) begin
      if ((out_x >= 100) && (out_x < 1180)) begin
        out_row = out_y;
        out_col = out_x - 100;
        exp_r = (out_row + 5) & 255;
        exp_g = out_col & 255;
        exp_b = (out_row ^ out_col) & 255;
        exp_data = {exp_r, exp_b, exp_g};
      end else begin
        exp_data = 24'h000000;
      end

      if (m_data !== exp_data)
        $fatal(1, "pixel mismatch at (%0d,%0d): got=%06x expected=%06x",
               out_x, out_y, m_data, exp_data);
      if (m_user !== ((out_x == 0) && (out_y == 0)))
        $fatal(1, "SOF mismatch at (%0d,%0d): got=%b", out_x, out_y, m_user);
      if (m_last !== (out_x == OUTPUT_WIDTH - 1))
        $fatal(1, "EOL mismatch at (%0d,%0d): got=%b", out_x, out_y, m_last);

      output_beats = output_beats + 1;
      if (out_x == OUTPUT_WIDTH - 1) begin
        out_x = 0;
        if (out_y == OUTPUT_HEIGHT - 1)
          out_y = 0;
        else
          out_y = out_y + 1;
      end else begin
        out_x = out_x + 1;
      end
    end
  end

  task automatic send_pixel(input integer y, input integer x);
    reg [7:0] r;
    reg [7:0] g;
    reg [7:0] b;
    begin
      r = (y + 5) & 255;
      g = x & 255;
      b = (y ^ x) & 255;
      @(negedge clk);
      // The AMD Subset Converter upstream performs the XRGB8888 -> RBG remap.
      s_data = {r, b, g};
      s_valid = 1'b1;
      s_user = (y == 0) && (x == 0);
      s_last = (x == ACTIVE_WIDTH - 1);
      begin : wait_handshake
        forever begin
          @(posedge clk);
          if (s_ready)
            disable wait_handshake;
        end
      end
      @(negedge clk);
      s_valid = 1'b0;
      s_user = 1'b0;
      s_last = 1'b0;
    end
  endtask

  initial begin
    repeat (8) @(posedge clk);
    resetn = 1'b1;
    // Let the asynchronous GPIO configuration cross into the pixel clock.
    repeat (3) @(posedge clk);
    for (in_row = 0; in_row < ACTIVE_HEIGHT; in_row = in_row + 1) begin
      for (in_col = 0; in_col < ACTIVE_WIDTH; in_col = in_col + 1)
        send_pixel(in_row, in_col);
    end

    wait (output_beats == OUTPUT_WIDTH * OUTPUT_HEIGHT);
    repeat (4) @(posedge clk);
    if (axis_error)
      $fatal(1, "unexpected frame-pad protocol error");
    $display("GBA_EVIP_AXIS_FRAME_PAD_PASS beats=%0d", output_beats);
    $finish;
  end

  initial begin
    #100000000;
    $fatal(1, "timeout waiting for complete 720p output frame");
  end
endmodule
