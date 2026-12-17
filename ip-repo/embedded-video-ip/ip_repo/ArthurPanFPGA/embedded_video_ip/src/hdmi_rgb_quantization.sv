`timescale 1ns/1ps
// Apply the HDMI default RGB quantization range for the active video format.
// VGA is full range; the supported CEA VICs use limited range.
module hdmi_rgb_quantization (
  input  logic [7:0]  video_vic,
  input  logic [23:0] rgb_full_rbg,
  output logic [23:0] rgb_default_rbg
);
  function automatic logic [13:0] full_to_limited_numerator(input logic [7:0] component);
    begin
      // Exact range-reduction identity, proved for every 8-bit input:
      // floor((219*c+127)/255) = c-floor((36*c+127)/255).
      // Keeping the numerator in a register breaks the former wide /255 cone.
      full_to_limited_numerator = (14'(component) * 14'd36) + 14'd127;
    end
  endfunction

  function automatic logic [7:0] full_to_limited_from_numerator(
    input logic [7:0] component,
    input logic [13:0] numerator
  );
    logic [8:0] high_plus_low;
    logic [6:0] quotient;
    logic [8:0] result;
    begin
      // numerator = 256*h+l = 255*h+(h+l); h+l is below 510,
      // so a single comparison supplies the exact quotient correction.
      high_plus_low = {3'b000, numerator[13:8]} + {1'b0, numerator[7:0]};
      quotient = {1'b0, numerator[13:8]} + 7'(high_plus_low >= 9'd255);
      result = 9'd16 + {1'b0, component} - {2'b00, quotient};
      full_to_limited_from_numerator = result[7:0];
    end
  endfunction

  function automatic logic [7:0] full_to_limited(input logic [7:0] component);
    logic [13:0] numerator;
    begin
      numerator = full_to_limited_numerator(component);
      full_to_limited = full_to_limited_from_numerator(component, numerator);
    end
  endfunction

  always_comb begin
    if (video_vic == 8'd1) begin
      rgb_default_rbg = rgb_full_rbg;
    end else begin
      rgb_default_rbg = {
        full_to_limited(rgb_full_rbg[23:16]),
        full_to_limited(rgb_full_rbg[15:8]),
        full_to_limited(rgb_full_rbg[7:0])
      };
    end
  end
endmodule

// Ten-pixel-cycle RGB quantization pipeline. The input and VIC are captured
// together so runtime mode changes cannot select the wrong range for a pixel.
module hdmi_rgb_quantization_pipeline #(
  parameter integer LATENCY = 10
) (
  input  logic        pixel_clk,
  input  logic        resetn,
  input  logic [7:0]  video_vic,
  input  logic [23:0] rgb_full_rbg,
  output logic [23:0] rgb_default_rbg
);
  logic [23:0] rgb_stage0, rgb_stage1, rgb_stage2;
  logic [7:0] vic_stage0, vic_stage1, vic_stage2;
  logic [41:0] numerator_stage1;
  logic [20:0] quotient_stage2;
  logic [23:0] result_pipe [3:LATENCY];
  integer pipeline_index;

  function automatic logic [13:0] numerator_for_component(input logic [7:0] component);
    numerator_for_component = (14'(component) * 14'd36) + 14'd127;
  endfunction

  function automatic logic [6:0] quotient_for_numerator(
    input logic [13:0] numerator
  );
    logic [8:0] high_plus_low;
    begin
      high_plus_low = {3'b000, numerator[13:8]} + {1'b0, numerator[7:0]};
      quotient_for_numerator = {1'b0, numerator[13:8]} + 7'(high_plus_low >= 9'd255);
    end
  endfunction

  function automatic logic [7:0] limited_from_quotient(
    input logic [7:0] component,
    input logic [6:0] quotient
  );
    logic [8:0] result;
    begin
      result = 9'd16 + {1'b0, component} - {2'b00, quotient};
      limited_from_quotient = result[7:0];
    end
  endfunction

  always_ff @(posedge pixel_clk or negedge resetn) begin
    if (!resetn) begin
      rgb_stage0 <= 24'd0;
      vic_stage0 <= 8'd0;
      rgb_stage1 <= 24'd0;
      vic_stage1 <= 8'd0;
      rgb_stage2 <= 24'd0;
      vic_stage2 <= 8'd0;
      numerator_stage1 <= 42'd0;
      quotient_stage2 <= 21'd0;
      for (pipeline_index = 3; pipeline_index <= LATENCY; pipeline_index = pipeline_index + 1)
        result_pipe[pipeline_index] <= 24'd0;
    end else begin
      rgb_stage0 <= rgb_full_rbg;
      vic_stage0 <= video_vic;
      rgb_stage1 <= rgb_stage0;
      vic_stage1 <= vic_stage0;
      numerator_stage1 <= {
        numerator_for_component(rgb_stage0[23:16]),
        numerator_for_component(rgb_stage0[15:8]),
        numerator_for_component(rgb_stage0[7:0])
      };
      rgb_stage2 <= rgb_stage1;
      vic_stage2 <= vic_stage1;
      quotient_stage2 <= {
        quotient_for_numerator(numerator_stage1[41:28]),
        quotient_for_numerator(numerator_stage1[27:14]),
        quotient_for_numerator(numerator_stage1[13:0])
      };
      if (vic_stage2 == 8'd1) begin
        result_pipe[3] <= rgb_stage2;
      end else begin
        result_pipe[3] <= {
          limited_from_quotient(rgb_stage2[23:16], quotient_stage2[20:14]),
          limited_from_quotient(rgb_stage2[15:8], quotient_stage2[13:7]),
          limited_from_quotient(rgb_stage2[7:0], quotient_stage2[6:0])
        };
      end
      for (pipeline_index = 4; pipeline_index <= LATENCY; pipeline_index = pipeline_index + 1)
        result_pipe[pipeline_index] <= result_pipe[pipeline_index-1];
    end
  end

  always_comb rgb_default_rbg = result_pipe[LATENCY];

  initial begin
    if (LATENCY < 3)
      $fatal(1, "RGB quantization pipeline LATENCY must be at least 3");
  end
endmodule
