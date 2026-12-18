`timescale 1ns/1ps

// Optional held-waveform reconstruction before the shared I2S/HDMI stream.
// FIFO 满时丢弃新样本并锁存溢出状态；输出端始终满足 TVALID/TDATA 背压稳定规则。
module gba_pcm_audio_axis #(
  parameter integer FIFO_DEPTH = 16,
  parameter integer FIFO_ADDR_WIDTH = 4,
  parameter integer CLEAN = 0
) (
  input  wire        clk_100,
  input  wire        rst_n,
  input  wire        sample_ce,
  input  wire [15:0] sample_left,
  input  wire [15:0] sample_right,
  output wire [47:0] m_axis_tdata,
  output wire        m_axis_tvalid,
  input  wire        m_axis_tready,
  output reg         overflow_sticky
);
  reg [47:0] fifo_mem [0:FIFO_DEPTH-1];
  reg [FIFO_ADDR_WIDTH-1:0] wr_ptr;
  reg [FIFO_ADDR_WIDTH-1:0] rd_ptr;
  reg [FIFO_ADDR_WIDTH:0] count;
  wire pop_sample = m_axis_tvalid && m_axis_tready;
  wire fifo_has_space = (count < FIFO_DEPTH) || pop_sample;
  wire push_sample = sample_ce && fifo_has_space;

  wire [47:0] pcm;
  generate if(CLEAN) begin : reconstructed
    ea_held_pcm #(.START_GUARD(1)) frontend (
      .clk(clk_100), .resetn(rst_n), .frame_ce(sample_ce),
      .left(sample_left), .right(sample_right), .pcm(pcm)
    );
  end else begin : raw
    assign pcm = {sample_right, 8'h00, sample_left, 8'h00};
  end endgenerate

  assign m_axis_tvalid = (count != 0);
  assign m_axis_tdata = fifo_mem[rd_ptr];

  always @(posedge clk_100) begin
    if (!rst_n) begin
      wr_ptr <= {FIFO_ADDR_WIDTH{1'b0}};
      rd_ptr <= {FIFO_ADDR_WIDTH{1'b0}};
      count <= {(FIFO_ADDR_WIDTH + 1){1'b0}};
      overflow_sticky <= 1'b0;
    end else begin
      if (sample_ce && !fifo_has_space)
        overflow_sticky <= 1'b1;

      if (push_sample) begin
        fifo_mem[wr_ptr] <= pcm;
        wr_ptr <= wr_ptr + 1'b1;
      end
      if (pop_sample)
        rd_ptr <= rd_ptr + 1'b1;

      case ({push_sample, pop_sample})
        2'b10: count <= count + 1'b1;
        2'b01: count <= count - 1'b1;
        default: count <= count;
      endcase
    end
  end
endmodule

// Shared by the monitor and the DAC. Keep the 100 MHz waveform intact at
// unity. Even a one-clock load request must finish fading the old source
// before the new source can rise. Both channels use the same Q8 envelope.
module gba_pcm_transition (
  input wire clk, rst_n, frame_ce, stop,
  input wire signed [15:0] left, right,
  output wire signed [15:0] left_out, right_out
);
  reg falling;
  reg [8:0] gain;
  reg signed [15:0] held_l, held_r;
  reg signed [25:0] scaled_l, scaled_r;
  wire signed [9:0] scale = {1'b0, gain};
  always @(posedge clk) begin
    if (!rst_n) begin
      falling <= 0;
      gain <= 0;
      held_l <= 0;
      held_r <= 0;
      scaled_l <= 0;
      scaled_r <= 0;
    end else begin
      if (stop || falling) begin
        falling <= gain != 0;
        if (frame_ce && gain != 0) gain <= gain - 1'b1;
      end else begin
        held_l <= left;
        held_r <= right;
        if (frame_ce && !gain[8]) gain <= gain + 1'b1;
      end
      scaled_l <= held_l * scale;
      scaled_r <= held_r * scale;
    end
  end
  assign left_out = scaled_l[23:8];
  assign right_out = scaled_r[23:8];
endmodule
