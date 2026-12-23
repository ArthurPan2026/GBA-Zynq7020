`timescale 1ns/1ps
// 将48-bit双声道24-bit PCM整理为HDMI 1.4b音频包，采样率采用静态profile。
module hdmi_pcm_packet_source #(
  parameter bit ENABLE_HDMI_AUDIO = 1'b1,
  parameter integer AUDIO_SAMPLE_RATE_HZ = 48_000,
  parameter bit EXTERNAL_AUDIO_REF = 1'b0,
  parameter bit MANAGED_AUDIO = 1'b0,
  parameter integer FIFO_ADDR_WIDTH = 4,
  parameter integer MAX_AUDIO_SAMPLES_PER_PACKET =
      (AUDIO_SAMPLE_RATE_HZ >= 96_000) ? 2 : 4,
  parameter integer EXTRA_SAMPLE_CREDIT_INCREMENT = 3_839,
  parameter bit USE_PACKET_PHASE_CREDIT = 1'b0,
  parameter integer ACR_N =
      (AUDIO_SAMPLE_RATE_HZ == 32_000) ? 4_096 :
      (AUDIO_SAMPLE_RATE_HZ == 44_100) ? 6_272 :
      (AUDIO_SAMPLE_RATE_HZ == 88_200) ? 12_544 :
      (AUDIO_SAMPLE_RATE_HZ == 176_400) ? 25_088 :
      (AUDIO_SAMPLE_RATE_HZ == 96_000) ? 12_288 :
      (AUDIO_SAMPLE_RATE_HZ == 192_000) ? 24_576 : 6_144,
  parameter bit USE_VIDEO_PROFILE_CLOCKS = 1'b0,
  parameter integer VGA_PROFILE_CLOCK_HZ = 25_169_492,
  parameter integer HD_PROFILE_CLOCK_HZ = 74_250_000,
  parameter bit DYNAMIC_AVI_COLOR_MODE = 1'b0,
  parameter integer AVI_COLOR_MODE = 0,
  parameter integer AVI_COLORIMETRY = 0,
  parameter integer AVI_YCC_RANGE = 0
) (
  input  logic        pixel_clk,
  input  logic        audio_pcm_clk,
  input  logic        audio_ref_ce,
  input  logic [2:0]  audio_rate_id,
  input  logic        audio_request,
  output wire         audio_accept,
  input  logic [31:0] pixel_clock_hz,
  input  logic [31:0] h_total,
  input  logic [7:0]  video_vic,
  input  logic        output_color_ycbcr,
  input  logic        pixel_aresetn,
  input  logic        audio_pcm_aresetn,
  input  logic        hdmi_mode_active,
  input  logic        vsync,
  input  logic        line_prepare,
  input  logic        second_slot_window,
  input  logic        packet_active,
  input  logic        packet_island_committed,
  input  logic [47:0] audio_pcm_tdata,
  input  logic        audio_pcm_tvalid,
  output logic        audio_pcm_tready,
  input  logic        hdmi_audio_enable,
  input  logic        audio_mute,
  input  logic [16:0] audio_gain_q15,
  input  logic        packet_ready,
  output logic        packet_valid,
  output logic        packet_is_avi_offer,
  output logic        packet_cancel,
  output logic        packet_cancel_link,
  output logic [23:0] packet_header,
  output logic [55:0] packet_sub0,
  output logic [55:0] packet_sub1,
  output logic [55:0] packet_sub2,
  output logic [55:0] packet_sub3,
  output logic        audio_underflow_event,
  output logic        audio_overflow_event
);
  function automatic logic [31:0] profile_clock_from_vic(input logic [7:0] vic);
    profile_clock_from_vic = evip_modes::pixel_hz(evip_modes::clock_for(evip_modes::from_vic(vic)));
  endfunction

  function automatic logic [35:0] phase_credit_next_threshold(
    input logic [7:0] vic,
    input logic [3:0] total_pixel_clocks,
    input logic [31:0] runtime_pixel_clock_hz
  );
    logic [35:0] runtime_clock_extended;
    begin
      if (USE_VIDEO_PROFILE_CLOCKS != 0) begin
        case (evip_modes::clock_for(evip_modes::from_vic(vic)))
          2'd0: begin
            case (total_pixel_clocks)
              4'd2: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 2 - AUDIO_SAMPLE_RATE_HZ);
              4'd3: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 3 - AUDIO_SAMPLE_RATE_HZ);
              4'd4: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 4 - AUDIO_SAMPLE_RATE_HZ);
              4'd5: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 5 - AUDIO_SAMPLE_RATE_HZ);
              4'd6: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 6 - AUDIO_SAMPLE_RATE_HZ);
              4'd7: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 7 - AUDIO_SAMPLE_RATE_HZ);
              4'd8: phase_credit_next_threshold = 36'(VGA_PROFILE_CLOCK_HZ * 8 - AUDIO_SAMPLE_RATE_HZ);
              default: phase_credit_next_threshold = 36'd0;
            endcase
          end
          2'd1: begin
            case (total_pixel_clocks)
              4'd2: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 2 - AUDIO_SAMPLE_RATE_HZ);
              4'd3: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 3 - AUDIO_SAMPLE_RATE_HZ);
              4'd4: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 4 - AUDIO_SAMPLE_RATE_HZ);
              4'd5: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 5 - AUDIO_SAMPLE_RATE_HZ);
              4'd6: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 6 - AUDIO_SAMPLE_RATE_HZ);
              4'd7: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 7 - AUDIO_SAMPLE_RATE_HZ);
              4'd8: phase_credit_next_threshold = 36'(HD_PROFILE_CLOCK_HZ * 8 - AUDIO_SAMPLE_RATE_HZ);
              default: phase_credit_next_threshold = 36'd0;
            endcase
          end
          2'd2: begin
            case (total_pixel_clocks)
              4'd2: phase_credit_next_threshold = 36'(27_000_000 * 2 - AUDIO_SAMPLE_RATE_HZ);
              4'd3: phase_credit_next_threshold = 36'(27_000_000 * 3 - AUDIO_SAMPLE_RATE_HZ);
              4'd4: phase_credit_next_threshold = 36'(27_000_000 * 4 - AUDIO_SAMPLE_RATE_HZ);
              4'd5: phase_credit_next_threshold = 36'(27_000_000 * 5 - AUDIO_SAMPLE_RATE_HZ);
              4'd6: phase_credit_next_threshold = 36'(27_000_000 * 6 - AUDIO_SAMPLE_RATE_HZ);
              4'd7: phase_credit_next_threshold = 36'(27_000_000 * 7 - AUDIO_SAMPLE_RATE_HZ);
              4'd8: phase_credit_next_threshold = 36'(27_000_000 * 8 - AUDIO_SAMPLE_RATE_HZ);
              default: phase_credit_next_threshold = 36'd0;
            endcase
          end
          2'd3: begin
            case (total_pixel_clocks)
              4'd2: phase_credit_next_threshold = 36'd297000000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              4'd3: phase_credit_next_threshold = 36'd445500000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              4'd4: phase_credit_next_threshold = 36'd594000000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              4'd5: phase_credit_next_threshold = 36'd742500000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              4'd6: phase_credit_next_threshold = 36'd891000000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              4'd7: phase_credit_next_threshold = 36'd1039500000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              4'd8: phase_credit_next_threshold = 36'd1188000000 - 36'(AUDIO_SAMPLE_RATE_HZ);
              default: phase_credit_next_threshold = 36'd0;
            endcase
          end
          default: phase_credit_next_threshold = 36'd0;
        endcase
      end else begin
        runtime_clock_extended = {4'b0000, runtime_pixel_clock_hz};
        case (total_pixel_clocks)
          4'd2: phase_credit_next_threshold = (runtime_clock_extended << 1) - 36'(AUDIO_SAMPLE_RATE_HZ);
          4'd3: phase_credit_next_threshold = (runtime_clock_extended << 1) + runtime_clock_extended - 36'(AUDIO_SAMPLE_RATE_HZ);
          4'd4: phase_credit_next_threshold = (runtime_clock_extended << 2) - 36'(AUDIO_SAMPLE_RATE_HZ);
          4'd5: phase_credit_next_threshold = (runtime_clock_extended << 2) + runtime_clock_extended - 36'(AUDIO_SAMPLE_RATE_HZ);
          4'd6: phase_credit_next_threshold = ((runtime_clock_extended << 2) + (runtime_clock_extended << 1)) - 36'(AUDIO_SAMPLE_RATE_HZ);
          4'd7: phase_credit_next_threshold = ((runtime_clock_extended << 2) + (runtime_clock_extended << 1) + runtime_clock_extended) - 36'(AUDIO_SAMPLE_RATE_HZ);
          4'd8: phase_credit_next_threshold = (runtime_clock_extended << 3) - 36'(AUDIO_SAMPLE_RATE_HZ);
          default: phase_credit_next_threshold = 36'd0;
        endcase
      end
    end
  endfunction

  function automatic logic phase_error_positive_overflow(
    input logic signed [63:0] phase_error,
    input logic signed [34:0] phase_delta
  );
    begin
      phase_error_positive_overflow =
          !phase_delta[34] && !phase_error[63] &&
          (phase_delta[34:32] == 3'b000) &&
          (phase_error[63:32] == 32'h7fffffff) &&
          (phase_error[31:0] > (32'hffffffff - phase_delta[31:0]));
    end
  endfunction

  function automatic logic phase_error_negative_underflow(
    input logic signed [63:0] phase_error,
    input logic phase_delta_negative,
    input logic [34:0] delta_magnitude
  );
    logic [31:0] underflow_high;
    begin
      underflow_high = 32'h80000000;
      phase_error_negative_underflow = 1'b0;
      if (phase_delta_negative && phase_error[63]) begin
        underflow_high = 32'h80000000 + {29'd0, delta_magnitude[34:32]};
        if ((phase_error[63:32] < underflow_high) ||
            ((phase_error[63:32] == underflow_high) &&
             (phase_error[31:0] < delta_magnitude[31:0])))
          phase_error_negative_underflow = 1'b1;
      end
    end
  endfunction

  function automatic logic phase_error_ge_positive_threshold(
    input logic signed [63:0] phase_error,
    input logic [35:0] threshold
  );
    begin
      if (phase_error[63])
        phase_error_ge_positive_threshold = 1'b0;
      else if (|phase_error[62:36])
        phase_error_ge_positive_threshold = 1'b1;
      else
        phase_error_ge_positive_threshold = phase_error[35:0] >= threshold;
    end
  endfunction

  function automatic logic signed [34:0] phase_delta_for_count(
    input logic [2:0] sample_count,
    input logic [31:0] selected_pixel_clock_hz
  );
    logic [33:0] pixel_clock_extended;
    logic [33:0] sample_credit;
    logic signed [34:0] sample_rate_extended;
    logic signed [34:0] sample_credit_extended;
    begin
      pixel_clock_extended = {2'b00, selected_pixel_clock_hz};
      case (sample_count)
        3'd1: sample_credit = pixel_clock_extended;
        3'd2: sample_credit = pixel_clock_extended << 1;
        3'd3: sample_credit = (pixel_clock_extended << 1) + pixel_clock_extended;
        3'd4: sample_credit = pixel_clock_extended << 2;
        default: sample_credit = 34'd0;
      endcase
      sample_rate_extended = $signed({3'b000, 32'(AUDIO_SAMPLE_RATE_HZ)});
      sample_credit_extended = $signed({1'b0, sample_credit});
      phase_delta_for_count = sample_rate_extended - sample_credit_extended;
    end
  endfunction

  function automatic logic [34:0] phase_delta_magnitude(
    input logic signed [34:0] phase_delta
  );
    begin
      phase_delta_magnitude = phase_delta[34] ? ((~phase_delta) + 35'd1) : 35'(phase_delta);
    end
  endfunction

  // Select one elaboration-time profile table, then store the signed credit
  // delta with the packet snapshot. This avoids a dynamic 64-bit multiply and
  // subtraction on the per-pixel accumulator feedback path.
  function automatic logic signed [34:0] sample_phase_delta_for_packet(
    input logic [7:0] vic,
    input logic [2:0] sample_count,
    input logic [31:0] runtime_pixel_clock_hz
  );
    begin
      if (USE_VIDEO_PROFILE_CLOCKS != 0) begin
        case (evip_modes::clock_for(evip_modes::from_vic(vic)))
          2'd0: begin
            case (sample_count)
              3'd1: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ);
              3'd2: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ * 2);
              3'd3: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ * 3);
              3'd4: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ * 4);
              default: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          2'd1: begin
            case (sample_count)
              3'd1: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ);
              3'd2: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ * 2);
              3'd3: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ * 3);
              3'd4: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ * 4);
              default: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          2'd2: begin
            case (sample_count)
              3'd1: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000);
              3'd2: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000 * 2);
              3'd3: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000 * 3);
              3'd4: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000 * 4);
              default: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          2'd3: begin
            case (sample_count)
              3'd1: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 148500000);
              3'd2: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 297000000);
              3'd3: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 445500000);
              3'd4: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ - 594000000);
              default: sample_phase_delta_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          default: sample_phase_delta_for_packet = 35'sd0;
        endcase
      end else begin
        sample_phase_delta_for_packet = phase_delta_for_count(sample_count, runtime_pixel_clock_hz);
      end
    end
  endfunction

  // Store the absolute value beside the signed phase delta. Profile entries
  // are compile-time constants, so the negate is folded into the VIC/count
  // lookup instead of sitting on the 1080p60 compare path.
  function automatic logic [34:0] sample_phase_delta_magnitude_for_packet(
    input logic [7:0] vic,
    input logic [2:0] sample_count,
    input logic [31:0] runtime_pixel_clock_hz
  );
    logic signed [34:0] runtime_delta;
    begin
      if (USE_VIDEO_PROFILE_CLOCKS != 0) begin
        case (evip_modes::clock_for(evip_modes::from_vic(vic)))
          2'd0: begin
            case (sample_count)
              3'd1: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ));
              3'd2: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ * 2));
              3'd3: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ * 3));
              3'd4: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - VGA_PROFILE_CLOCK_HZ * 4));
              default: sample_phase_delta_magnitude_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          2'd1: begin
            case (sample_count)
              3'd1: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ));
              3'd2: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ * 2));
              3'd3: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ * 3));
              3'd4: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - HD_PROFILE_CLOCK_HZ * 4));
              default: sample_phase_delta_magnitude_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          2'd2: begin
            case (sample_count)
              3'd1: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000));
              3'd2: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000 * 2));
              3'd3: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000 * 3));
              3'd4: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 27_000_000 * 4));
              default: sample_phase_delta_magnitude_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          2'd3: begin
            case (sample_count)
              3'd1: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 148500000));
              3'd2: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 297000000));
              3'd3: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 445500000));
              3'd4: sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(35'(AUDIO_SAMPLE_RATE_HZ - 594000000));
              default: sample_phase_delta_magnitude_for_packet = 35'(AUDIO_SAMPLE_RATE_HZ);
            endcase
          end
          default: sample_phase_delta_magnitude_for_packet = 35'd0;
        endcase
      end else begin
        runtime_delta = phase_delta_for_count(sample_count, runtime_pixel_clock_hz);
        sample_phase_delta_magnitude_for_packet = phase_delta_magnitude(runtime_delta);
      end
    end
  endfunction

  function automatic logic [31:0] profile_h_total_from_vic(input logic [7:0] vic);
    evip_modes::raster_t r;
    r = evip_modes::timing(evip_modes::from_vic(vic));
    profile_h_total_from_vic = 32'(r.ht);
  endfunction

  function automatic logic profile_vic_supported(input logic [7:0] vic);
    profile_vic_supported = evip_modes::from_vic(vic) != 4'hf;
  endfunction

  function automatic logic [7:0] advance_frame_index(
      input logic [7:0] frame_index,
      input logic [2:0] count
  );
    logic [8:0] sum;
    begin
      sum = {1'b0,frame_index} + {6'd0,count};
      if (sum >= 9'd192)
        sum = sum - 9'd192;
      advance_frame_index = 8'(sum);
    end
  endfunction

  generate if (ENABLE_HDMI_AUDIO) begin : g_hdmi_audio_enabled
    localparam integer SAMPLE_PHASE_WIDTH = USE_VIDEO_PROFILE_CLOCKS ? 28 : 32;
    localparam integer ACR_PHASE_WIDTH = USE_VIDEO_PROFILE_CLOCKS ? 28 : 32;
    localparam integer ACR_PACKET_RATE_HZ = (128 * AUDIO_SAMPLE_RATE_HZ) / ACR_N;

    (* ASYNC_REG = "TRUE" *) logic audio_enable_meta, audio_enable_sync;
    (* ASYNC_REG = "TRUE" *) logic audio_link_meta, audio_link_sync;
    logic audio_enable_prev;
    (* ASYNC_REG = "TRUE" *) logic pixel_enable_meta, pixel_enable_sync;
    logic pixel_enable_prev;
    (* ASYNC_REG = "TRUE" *) logic mute_meta, mute_sync;
    logic pixel_audio_enable, audio_run_enable;
    logic wr_clear, rd_clear;
    logic rd_flush_pending;
    logic [47:0] fifo_rd_data;
    logic fifo_wr_ready, fifo_rd_valid, fifo_rd_ready;
    logic fifo_wr_full, fifo_rd_empty;
    logic [FIFO_ADDR_WIDTH:0] fifo_wr_level, fifo_rd_level;
    logic [SAMPLE_PHASE_WIDTH-1:0] sample_phase;
    logic [SAMPLE_PHASE_WIDTH-1:0] sample_phase_threshold;
    logic [SAMPLE_PHASE_WIDTH-1:0] sample_phase_threshold_comb;
    logic [SAMPLE_PHASE_WIDTH-1:0] sample_phase_next;
    localparam integer PHASE_LOW_WIDTH = SAMPLE_PHASE_WIDTH / 2;
    localparam integer PHASE_HIGH_WIDTH = SAMPLE_PHASE_WIDTH - PHASE_LOW_WIDTH;
    logic [PHASE_LOW_WIDTH:0] phase_low_difference;
    logic [PHASE_HIGH_WIDTH-1:0] phase_high_difference;
    logic [PHASE_HIGH_WIDTH-1:0] phase_high_difference_with_borrow;
    logic phase_high_equal, phase_high_greater, phase_low_borrow;
    logic sample_due;
    logic [ACR_PHASE_WIDTH-1:0] acr_line_phase;
    logic [63:0] acr_line_phase_increment;
    // Elaboration-time arithmetic avoids putting a multiplier in the mode path.
    wire [ACR_PHASE_WIDTH-1:0] line_step [0:15];
    wire [ACR_PHASE_WIDTH-1:0] line_limit [0:15];
    for (genvar m=0; m<16; m++) begin : g_acr_timing
      localparam evip_modes::raster_t R = evip_modes::timing(4'(m));
      localparam integer STEP = ACR_PACKET_RATE_HZ * R.ht;
      localparam integer LIMIT = evip_modes::pixel_hz(R.clock_id) - STEP;
      assign line_step[m] = ACR_PHASE_WIDTH'(STEP);
      assign line_limit[m] = m < 9 ? ACR_PHASE_WIDTH'(LIMIT) : '0;
    end
    wire [3:0] format_index = evip_modes::from_vic(video_vic);
    logic [63:0] acr_line_phase_increment_comb;
    logic [ACR_PHASE_WIDTH-1:0] acr_line_phase_threshold;
    logic [ACR_PHASE_WIDTH-1:0] acr_line_phase_threshold_comb;
    logic [63:0] acr_line_phase_sum;
    logic acr_line_tick, acr_line_tick_next;
    logic [31:0] pixel_clock_hz_prev, h_total_prev;
    logic [7:0] video_vic_prev;
    logic [31:0] scheduler_pixel_clock_hz, scheduler_h_total;
    logic sample_clock_valid;
    logic profile_params_changed;
    logic rd_fire;
    logic audio_started;
    logic [2:0] startup_sample_count;
    logic [4:0] sample_debt;
    logic [2:0] buffered_sample_count;
    logic [47:0] sample_buffer [0:3];
    logic [7:0] next_frame_index;
    logic [7:0] first_buffer_frame_index;
    logic [2:0] packet_sample_count_to_send;
    logic [31:0] phase_credit_pixel_clock_hz;
    logic [2:0] phase_credit_commit_adjustment;
    logic [6:0] phase_credit_threshold_ge;
    logic phase_credit_positive_overflow_no_commit;
    logic phase_credit_positive_overflow_packet;
    logic phase_credit_negative_underflow_packet;
    logic phase_credit_positive_overflow_selected;
    logic phase_credit_negative_underflow_selected;
    logic phase_ge_2x_threshold_selected;
    logic phase_ge_3x_threshold_selected;
    logic phase_ge_4x_threshold_selected;
    logic phase_ge_2x_q, phase_ge_3x_q, phase_ge_4x_q;
    logic phase_ge_2x_next, phase_ge_3x_next, phase_ge_4x_next;
    logic [2:0] packet_sample_count_q;
    logic [2:0] packet_samples_remaining;
    logic [31:0] extra_sample_credit;
    logic [32:0] extra_sample_credit_sum;
    logic extra_sample_credit_mode;
    logic signed [63:0] packet_sample_phase_error;
    logic signed [34:0] packet_sample_phase_delta_q;
    logic [34:0] packet_sample_phase_delta_magnitude_q;
    logic phase_error_reset_pending_q;
    logic packet_active_q, packet_island_committed_q, pending_sample_commit;
    logic sample_packet_commit_now, sample_packet_buffer_commit;
    wire signed [23:0] gained_left, gained_right;
    logic signed [23:0] gain_sample_left, gain_sample_right;
    logic signed [17:0] gain_coefficient;
    (* use_dsp = "yes" *) logic signed [41:0] gain_product_left, gain_product_right;
    logic gain_input_valid, gain_output_valid;
    logic audio_packets_enabled;
    logic acr_request, avi_request, infoframe_request, sample_request;
    logic select_acr, select_avi, select_infoframe, select_sample;
    logic select_acr_q, select_avi_q, select_infoframe_q, select_sample_q;
    logic packet_launch, packet_offer_q, packet_payload_ready_q, packet_handshake;
    logic second_slot_used;
    logic packet_prepare_window;
    logic packet_sample_fire;
    logic [23:0] candidate_packet_header, packet_header_q;
    logic [55:0] candidate_packet_sub0, candidate_packet_sub1;
    logic [55:0] candidate_packet_sub2, candidate_packet_sub3;
    logic [55:0] packet_sub0_q, packet_sub1_q, packet_sub2_q, packet_sub3_q;
    logic acr_due;
    logic [1:0] acr_pending_count;
    logic infoframe_due;
    logic avi_due;
    logic vsync_q;
    logic vsync_rise;
    logic [23:0] sample_header, acr_header, info_header, avi_header;
    logic [55:0] sample_sub [0:3];
    logic [55:0] acr_sub [0:3];
    logic [55:0] info_sub [0:3];
    logic [55:0] avi_sub [0:3];
    integer sample_index;

    // HDMI 请求分别同步到 PCM 与像素时钟域，再与像素域的实际链路状态组合。
    (* ASYNC_REG="TRUE" *) logic [2:0] req_sync;
    (* ASYNC_REG="TRUE" *) logic [2:0] rate_meta,rate_sync;
    logic [2:0] active_rate;
    logic accepting;
    wire [7:0] intervals = active_rate==0 ? 32 : active_rate==1 ? 49 :
      active_rate==2 ? 48 : active_rate==3 ? 98 : active_rate==4 ? 96 :
      active_rate==5 ? 196 : 192;
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if(!pixel_aresetn) begin
        req_sync<=0;rate_meta<=0;rate_sync<=0;active_rate<=2;accepting<=0;
      end else begin
        req_sync<={req_sync[1:0],audio_request};
        rate_meta<=audio_rate_id; rate_sync<=rate_meta;
        if(!accepting && req_sync[2] && !packet_active && !rd_flush_pending) begin
          active_rate<=rate_sync;
          accepting<=1;
        end else if(accepting && !req_sync[2] && !packet_active) accepting<=0;
      end
    end
    // Register the complete acknowledgement in its source domain.
    // A combinational AND here could glitch at the first CDC flip-flop.
    logic accept_q;
    always_ff @(posedge pixel_clk or negedge pixel_aresetn)
      if(!pixel_aresetn) accept_q<=0;
      else accept_q<=accepting && pixel_enable_sync && hdmi_mode_active &&
                     !rd_flush_pending && pixel_enable_prev;
    assign audio_accept = MANAGED_AUDIO && accept_q;
    assign pixel_audio_enable = pixel_enable_sync && hdmi_mode_active &&
                                (!MANAGED_AUDIO || (accepting && req_sync[2]));
    assign audio_run_enable = audio_enable_sync && audio_link_sync &&
                              (!MANAGED_AUDIO || audio_request);
    assign profile_params_changed = USE_VIDEO_PROFILE_CLOCKS ?
                                    (video_vic != video_vic_prev) :
                                    ((pixel_clock_hz != pixel_clock_hz_prev) ||
                                     (h_total != h_total_prev));

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        pixel_clock_hz_prev <= 32'd0;
        h_total_prev <= 32'd0;
        video_vic_prev <= 8'd0;
        sample_phase_threshold <= '0;
      end else begin
        pixel_clock_hz_prev <= pixel_clock_hz;
        h_total_prev <= h_total;
        video_vic_prev <= video_vic;
        sample_phase_threshold <= sample_phase_threshold_comb;
      end
    end

    always_ff @(posedge audio_pcm_clk or negedge audio_pcm_aresetn) begin
      if (!audio_pcm_aresetn) begin
        audio_enable_meta <= 1'b0;
        audio_enable_sync <= 1'b0;
        audio_link_meta <= 1'b0;
        audio_link_sync <= 1'b0;
        audio_enable_prev <= 1'b0;
      end else begin
        audio_enable_meta <= hdmi_audio_enable;
        audio_enable_sync <= audio_enable_meta;
        audio_link_meta <= hdmi_mode_active;
        audio_link_sync <= audio_link_meta;
        audio_enable_prev <= audio_run_enable;
      end
    end

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        pixel_enable_meta <= 1'b0;
        pixel_enable_sync <= 1'b0;
        pixel_enable_prev <= 1'b0;
        mute_meta <= 1'b0;
        mute_sync <= 1'b0;
        rd_flush_pending <= 1'b1;
      end else begin
        pixel_enable_meta <= hdmi_audio_enable;
        pixel_enable_sync <= pixel_enable_meta;
        pixel_enable_prev <= pixel_audio_enable;
        mute_meta <= audio_mute;
        mute_sync <= mute_meta;

        if (pixel_audio_enable != pixel_enable_prev)
          rd_flush_pending <= 1'b1;
        else if (rd_flush_pending && !packet_active)
          rd_flush_pending <= 1'b0;
      end
    end

    assign wr_clear = (audio_run_enable != audio_enable_prev);
    assign rd_clear = rd_flush_pending && !packet_active;
    assign audio_pcm_tready = !audio_run_enable || (fifo_wr_ready && !wr_clear);
    assign audio_overflow_event = 1'b0;
    // A pending packet may be discarded only after the link has safely selected DVI.
    // Audio disable stops future audio packets; a loaded packet completes at its boundary.
    // Cancellation blocks only packets that have not reached a committed
    // island. The assembler and scheduler already protect committed packets;
    // do not feed packet_active back through the shared buffer control cone.
    assign packet_cancel = !pixel_audio_enable;
    assign packet_cancel_link = !hdmi_mode_active;

    audio_pcm_async_fifo #(
      .DATA_WIDTH(48), .ADDR_WIDTH(FIFO_ADDR_WIDTH)
    ) u_audio_fifo (
      .wr_clk(audio_pcm_clk), .wr_resetn(audio_pcm_aresetn), .wr_clear(wr_clear),
      .wr_data(audio_pcm_tdata), .wr_valid(audio_pcm_tvalid && audio_run_enable && !wr_clear),
      .wr_ready(fifo_wr_ready), .wr_full(fifo_wr_full), .wr_level(fifo_wr_level),
      .rd_clk(pixel_clk), .rd_resetn(pixel_aresetn), .rd_clear(rd_clear),
      .rd_data(fifo_rd_data), .rd_valid(fifo_rd_valid),
      .rd_ready(fifo_rd_ready), .rd_empty(fifo_rd_empty), .rd_level(fifo_rd_level)
    );

    // Fractional accumulators use the active pixel clock and horizontal total.
    always_comb begin
      scheduler_pixel_clock_hz = USE_VIDEO_PROFILE_CLOCKS ?
          profile_clock_from_vic(video_vic) : pixel_clock_hz;
      scheduler_h_total = USE_VIDEO_PROFILE_CLOCKS ?
          profile_h_total_from_vic(video_vic) : h_total;
      sample_clock_valid = USE_VIDEO_PROFILE_CLOCKS ?
          profile_vic_supported(video_vic) : (pixel_clock_hz > AUDIO_SAMPLE_RATE_HZ);
      sample_phase_threshold_comb = '0;
      if (USE_VIDEO_PROFILE_CLOCKS) begin
        sample_phase_threshold_comb = SAMPLE_PHASE_WIDTH'(scheduler_pixel_clock_hz - AUDIO_SAMPLE_RATE_HZ);
      end else if (pixel_clock_hz > AUDIO_SAMPLE_RATE_HZ) begin
        sample_phase_threshold_comb =
            SAMPLE_PHASE_WIDTH'(pixel_clock_hz - AUDIO_SAMPLE_RATE_HZ);
      end
      // Resolve the high half in parallel with the low-half borrow.
      phase_low_difference = {1'b0, sample_phase[PHASE_LOW_WIDTH-1:0]} -
                             {1'b0, sample_phase_threshold[PHASE_LOW_WIDTH-1:0]};
      phase_low_borrow = phase_low_difference[PHASE_LOW_WIDTH];
      phase_high_difference = sample_phase[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH] -
                              sample_phase_threshold[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH];
      phase_high_difference_with_borrow =
          sample_phase[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH] +
          ~sample_phase_threshold[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH];
      phase_high_equal = (sample_phase[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH] ==
                          sample_phase_threshold[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH]);
      phase_high_greater = (sample_phase[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH] >
                            sample_phase_threshold[SAMPLE_PHASE_WIDTH-1:PHASE_LOW_WIDTH]);
      sample_due = sample_clock_valid &&
                   (phase_high_greater || (phase_high_equal && !phase_low_borrow));
      if (sample_due)
        sample_phase_next = {phase_low_borrow ? phase_high_difference_with_borrow :
                                               phase_high_difference,
                             phase_low_difference[PHASE_LOW_WIDTH-1:0]};
      else
        sample_phase_next = sample_phase + SAMPLE_PHASE_WIDTH'(AUDIO_SAMPLE_RATE_HZ);

      if (USE_VIDEO_PROFILE_CLOCKS) begin
        acr_line_phase_increment_comb = 64'(line_step[format_index]);
      end else begin
        acr_line_phase_increment_comb = 64'(ACR_PACKET_RATE_HZ) * 64'(h_total);
      end

      // For supported profiles, acr_line_phase is in [0, P) and the
      // per-line credit D is less than P. Therefore
      //   E + D >= P  iff  E >= P - D.
      // Register P-D with D so the per-pixel ACR due path is one 28-bit
      // compare, rather than a 64-bit phase add followed by another compare.
      acr_line_phase_threshold_comb = '0;
      if (USE_VIDEO_PROFILE_CLOCKS) begin
        acr_line_phase_threshold_comb = line_limit[format_index];
      end else if ((scheduler_pixel_clock_hz != 32'd0) &&
                   (acr_line_phase_increment_comb < 64'(scheduler_pixel_clock_hz))) begin
        acr_line_phase_threshold_comb = ACR_PHASE_WIDTH'(
            scheduler_pixel_clock_hz - acr_line_phase_increment_comb);
      end

      acr_line_phase_sum = 64'(acr_line_phase) + acr_line_phase_increment;
      if ((scheduler_pixel_clock_hz == 32'd0) || (scheduler_h_total == 32'd0) ||
          profile_params_changed)
        acr_line_tick_next = 1'b0;
      else if (USE_VIDEO_PROFILE_CLOCKS ||
               (acr_line_phase_increment < 64'(scheduler_pixel_clock_hz)))
        acr_line_tick_next = acr_line_phase >= acr_line_phase_threshold;
      else
        acr_line_tick_next = acr_line_phase_sum >= 64'(scheduler_pixel_clock_hz);
    end

    // Register mode-constant phase increment and P-D threshold before the
    // pixel-by-pixel compare. Both correspond to the same active profile.
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        acr_line_phase_increment <= 0;
        acr_line_phase_threshold <= 32'd0;
        acr_line_tick <= 1'b0;
      end else begin
        acr_line_phase_increment <= acr_line_phase_increment_comb;
        acr_line_phase_threshold <= acr_line_phase_threshold_comb;
        // Phase changes only at line_prepare; settle this decision before the next line.
        acr_line_tick <= acr_line_tick_next;
      end
    end

    assign fifo_rd_ready = pixel_audio_enable && !rd_flush_pending &&
                           (buffered_sample_count < 3'd4) && !gain_input_valid && !gain_output_valid;
    assign rd_fire = fifo_rd_valid && fifo_rd_ready;
    assign vsync_rise = vsync && !vsync_q;
    // Reserve one FIFO sample while the two-stage Q1.15 multiply completes.
    // Gain is clamped to unity, so a signed 24-bit input cannot overflow.
    assign gained_left = gain_product_left[38:15];
    assign gained_right = gain_product_right[38:15];
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        gain_input_valid <= 1'b0;
        gain_output_valid <= 1'b0;
        gain_sample_left <= '0;
        gain_sample_right <= '0;
        gain_coefficient <= '0;
        gain_product_left <= '0;
        gain_product_right <= '0;
      end else if (rd_clear || !pixel_audio_enable) begin
        gain_input_valid <= 1'b0;
        gain_output_valid <= 1'b0;
      end else begin
        gain_input_valid <= rd_fire;
        gain_output_valid <= gain_input_valid;
        if (rd_fire) begin
          gain_sample_left <= $signed(fifo_rd_data[23:0]);
          gain_sample_right <= $signed(fifo_rd_data[47:24]);
          gain_coefficient <= mute_sync ? 18'sd0 :
              ((audio_gain_q15 > 17'd32768) ? 18'sd32768 : $signed({1'b0,audio_gain_q15}));
        end
        if (gain_input_valid) begin
          gain_product_left <= gain_sample_left * gain_coefficient;
          gain_product_right <= gain_sample_right * gain_coefficient;
        end
      end
    end

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        sample_phase <= '0;
        audio_started <= 1'b0;
        startup_sample_count <= 3'd0;
        sample_debt <= 5'd0;
        audio_underflow_event <= 1'b0;
      end else begin
        audio_underflow_event <= 1'b0;
        if (!pixel_audio_enable || rd_flush_pending || profile_params_changed ||
            !sample_clock_valid) begin
          sample_phase <= '0;
          audio_started <= 1'b0;
          startup_sample_count <= 3'd0;
          sample_debt <= 5'd0;
        end else begin
          sample_phase <= sample_phase_next;

          if (rd_fire) begin
            if (startup_sample_count < 3'd4)
              startup_sample_count <= startup_sample_count + 1'b1;
            if (startup_sample_count >= 3'd3)
              audio_started <= 1'b1;
            sample_debt <= 5'd0;
          end else if (sample_due && buffered_sample_count == 3'd0 &&
                       !fifo_rd_valid && audio_started && !mute_sync) begin
            if (sample_debt < 5'd2)
              sample_debt <= sample_debt + 1'b1;
            if (sample_debt >= 5'd2)
              audio_underflow_event <= 1'b1;
          end else if (sample_due && (buffered_sample_count != 3'd0 || fifo_rd_valid)) begin
            sample_debt <= 5'd0;
          end
        end
      end
    end

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        buffered_sample_count <= 3'd0;
        next_frame_index <= 8'd0;
        first_buffer_frame_index <= 8'd0;
        for (sample_index = 0; sample_index < 4; sample_index = sample_index + 1)
          sample_buffer[sample_index] <= '0;
      end else begin
        if (rd_clear) begin
          buffered_sample_count <= 3'd0;
        end else if (sample_packet_buffer_commit) begin
          // Consume only the snapshotted packet count. Keep the remaining
          // samples ordered and append a same-cycle gained sample afterward.
          for (sample_index = 0; sample_index < 4; sample_index = sample_index + 1)
            if (sample_index < packet_samples_remaining)
              sample_buffer[sample_index] <=
                  sample_buffer[sample_index + packet_sample_count_q];
          if (gain_output_valid && packet_samples_remaining < 3'd4)
            sample_buffer[packet_samples_remaining] <= {gained_right, gained_left};
          buffered_sample_count <= packet_samples_remaining +
                                   (gain_output_valid ? 3'd1 : 3'd0);
          if (packet_samples_remaining == 3'd0) begin
            if (gain_output_valid)
              first_buffer_frame_index <= next_frame_index;
          end else begin
            first_buffer_frame_index <=
                advance_frame_index(first_buffer_frame_index, packet_sample_count_q);
          end
        end else if (gain_output_valid) begin
          if (buffered_sample_count == 3'd0)
            first_buffer_frame_index <= next_frame_index;
          if (buffered_sample_count < 3'd4) begin
            sample_buffer[buffered_sample_count] <= {gained_right, gained_left};
            buffered_sample_count <= buffered_sample_count + 1'b1;
          end
        end

        if (gain_output_valid) begin
          if (next_frame_index == 8'd191)
            next_frame_index <= 8'd0;
          else
            next_frame_index <= next_frame_index + 1'b1;
        end
      end
    end

    hdmi_audio_sample_packet #(.AUDIO_SAMPLE_RATE_HZ(AUDIO_SAMPLE_RATE_HZ),
      .RUNTIME_RATE(MANAGED_AUDIO)) u_sample_packet (
      .rate_id(active_rate),
      .stereo_sample(sample_buffer), .sample_count(packet_sample_count_q),
      .sample_flat(4'b0000),
      .first_frame_index(first_buffer_frame_index), .header(sample_header),
      .subpacket(sample_sub)
    );
    logic [55:0] nominal_acr [0:3];
    hdmi_acr_packet #(
      .AUDIO_SAMPLE_RATE_HZ(AUDIO_SAMPLE_RATE_HZ), .ACR_N(ACR_N),
      .USE_VIDEO_PROFILE_CLOCKS(USE_VIDEO_PROFILE_CLOCKS),
      .VGA_PROFILE_CLOCK_HZ(VGA_PROFILE_CLOCK_HZ),
      .HD_PROFILE_CLOCK_HZ(HD_PROFILE_CLOCK_HZ)
    ) u_acr_packet (.pixel_clock_hz(pixel_clock_hz), .video_vic(video_vic),
                    .header(acr_header), .subpacket(nominal_acr));

    // Advance on accepted ACR packets only. No phase movement while stalled
    // or while a sample packet wins the slot.
    wire [55:0] local_acr [0:3];
    if (USE_VIDEO_PROFILE_CLOCKS && VGA_PROFILE_CLOCK_HZ == 25_169_492 &&
        (128*AUDIO_SAMPLE_RATE_HZ) % ACR_N == 0 &&
        1_485_000_000 % ACR_PACKET_RATE_HZ == 0) begin : g_fractional_vga
      localparam integer NUM = 1_485_000_000 / ACR_PACKET_RATE_HZ;
      wire [19:0] cts;
      hdmi_fractional_cts #(.NUM(NUM),.DEN(59)) u_fraction (
        .clk(pixel_clk), .rst_n(pixel_aresetn),
        .clear(rd_clear || profile_params_changed || !audio_packets_enabled || video_vic != 8'd1),
        .advance(packet_handshake && select_acr_q), .cts(cts));
      for (genvar k=0;k<4;k++) begin : g_replica
        assign local_acr[k] = video_vic == 8'd1 ?
          {nominal_acr[k][55:32],cts[7:0],cts[15:8],4'b0,cts[19:16],8'b0} : nominal_acr[k];
      end
    end else begin : g_nominal
      for (genvar k=0;k<4;k++) assign local_acr[k] = nominal_acr[k];
    end
    wire ref_locked,ref_update;
    if (MANAGED_AUDIO) begin : g_runtime_ref
      wire [19:0] measured_cts;
      wire [19:0] dynamic_n={5'd0,intervals,7'd0};
      wire family44=(active_rate==1 || active_rate==3 || active_rate==5);
      logic [19:0] nominal;
      always_comb case (evip_modes::clock_for(evip_modes::from_vic(video_vic)))
        0: nominal=family44 ? 27966 : 25169;
        1: nominal=family44 ? 82500 : 74250;
        2: nominal=family44 ? 30000 : 27000;
        default: nominal=family44 ? 165000 : 148500;
      endcase
      hdmi_ref_interval #(.DYNAMIC(1)) measure(
        .source_clk(audio_pcm_clk),.source_rst_n(audio_pcm_aresetn),.sample_ce(audio_ref_ce),
        .clk(pixel_clk),.rst_n(pixel_aresetn),.clear(!audio_packets_enabled || profile_params_changed),
        .nominal(nominal),.sample_periods(intervals),
        .measured(measured_cts),.valid(ref_locked),.update(ref_update));
      wire [19:0] chosen=ref_locked ? measured_cts : nominal;
      for(genvar k=0;k<4;k++) assign acr_sub[k]=
        {dynamic_n[7:0],dynamic_n[15:8],4'b0,dynamic_n[19:16],
         chosen[7:0],chosen[15:8],4'b0,chosen[19:16],8'b0};
    end else if (EXTERNAL_AUDIO_REF) begin : g_external_ref
      wire [19:0] ref_cts;
      wire [19:0] nominal = {nominal_acr[0][11:8],nominal_acr[0][23:16],nominal_acr[0][31:24]};
      hdmi_ref_interval #(.N(ACR_N)) measure(
        .source_clk(audio_pcm_clk),.source_rst_n(audio_pcm_aresetn),.sample_ce(audio_ref_ce),
        .clk(pixel_clk),.rst_n(pixel_aresetn),
        .clear(!audio_packets_enabled || profile_params_changed),.nominal(nominal),
        .sample_periods(8'd0),.measured(ref_cts),.valid(ref_locked),.update(ref_update));
      for(genvar k=0;k<4;k++) begin
        assign acr_sub[k]=ref_locked ?
          {local_acr[k][55:32],ref_cts[7:0],ref_cts[15:8],4'b0,ref_cts[19:16],8'b0} : local_acr[k];
      end
    end else begin : g_no_external_ref
      assign ref_locked=0;
      assign ref_update=0;
      for(genvar k=0;k<4;k++) assign acr_sub[k]=local_acr[k];
    end
    hdmi_audio_infoframe #(.AUDIO_SAMPLE_RATE_HZ(AUDIO_SAMPLE_RATE_HZ), .AUDIO_SAMPLE_SIZE_BITS(24))
      u_audio_infoframe (.header(info_header), .subpacket(info_sub));
    hdmi_avi_infoframe #(
      .COLOR_MODE(AVI_COLOR_MODE), .DYNAMIC_COLOR_MODE(DYNAMIC_AVI_COLOR_MODE),
      .COLORIMETRY(AVI_COLORIMETRY), .YCC_RANGE(AVI_YCC_RANGE)
    ) u_avi_infoframe (
      .video_vic(video_vic), .output_color_ycbcr(output_color_ycbcr),
      .header(avi_header), .subpacket(avi_sub)
    );

    assign audio_packets_enabled = pixel_audio_enable && !rd_flush_pending;
    assign acr_due = (acr_pending_count != 2'd0);
    assign acr_request = audio_packets_enabled && acr_due;
    assign avi_request = hdmi_mode_active && avi_due;
    assign infoframe_request = audio_packets_enabled && infoframe_due;
    assign sample_request = audio_packets_enabled && (buffered_sample_count != 3'd0);
    assign extra_sample_credit_mode = (MAX_AUDIO_SAMPLES_PER_PACKET == 2) &&
        (EXTRA_SAMPLE_CREDIT_INCREMENT > 0) &&
        (AUDIO_SAMPLE_RATE_HZ == 192_000) && USE_VIDEO_PROFILE_CLOCKS &&
        (video_vic == 8'd1);
    assign extra_sample_credit_sum =
        {1'b0,extra_sample_credit} + 33'(EXTRA_SAMPLE_CREDIT_INCREMENT);

    always_comb begin
      phase_credit_pixel_clock_hz = USE_VIDEO_PROFILE_CLOCKS ?
                                    profile_clock_from_vic(video_vic) : pixel_clock_hz;
      phase_credit_commit_adjustment = sample_packet_buffer_commit ?
                                       packet_sample_count_q : 3'd0;
      // E_next >= k*P is equivalent to E >= (k+n)*P - Fs when n
      // samples commit. Precompute the seven unique thresholds (k+n=2..8),
      // then select the three required comparisons after they are complete.
      // The 64-bit wrap checks are shared once per candidate delta, instead
      // of being replicated in all fifteen threshold/count combinations.
      phase_credit_threshold_ge[0] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd2, pixel_clock_hz));
      phase_credit_threshold_ge[1] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd3, pixel_clock_hz));
      phase_credit_threshold_ge[2] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd4, pixel_clock_hz));
      phase_credit_threshold_ge[3] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd5, pixel_clock_hz));
      phase_credit_threshold_ge[4] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd6, pixel_clock_hz));
      phase_credit_threshold_ge[5] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd7, pixel_clock_hz));
      phase_credit_threshold_ge[6] = phase_error_ge_positive_threshold(
          packet_sample_phase_error,
          phase_credit_next_threshold(video_vic, 4'd8, pixel_clock_hz));

      phase_credit_positive_overflow_no_commit = phase_error_positive_overflow(
          packet_sample_phase_error, 35'(AUDIO_SAMPLE_RATE_HZ));
      phase_credit_positive_overflow_packet = phase_error_positive_overflow(
          packet_sample_phase_error, packet_sample_phase_delta_q);
      phase_credit_negative_underflow_packet = phase_error_negative_underflow(
          packet_sample_phase_error, packet_sample_phase_delta_q[34],
          packet_sample_phase_delta_magnitude_q);
      phase_credit_positive_overflow_selected = sample_packet_buffer_commit ?
          phase_credit_positive_overflow_packet : phase_credit_positive_overflow_no_commit;
      phase_credit_negative_underflow_selected = sample_packet_buffer_commit &&
          phase_credit_negative_underflow_packet;

      phase_ge_2x_threshold_selected = 1'b0;
      phase_ge_3x_threshold_selected = 1'b0;
      phase_ge_4x_threshold_selected = 1'b0;
      case (phase_credit_commit_adjustment)
        3'd0: begin
          phase_ge_2x_threshold_selected = phase_credit_threshold_ge[0];
          phase_ge_3x_threshold_selected = phase_credit_threshold_ge[1];
          phase_ge_4x_threshold_selected = phase_credit_threshold_ge[2];
        end
        3'd1: begin
          phase_ge_2x_threshold_selected = phase_credit_threshold_ge[1];
          phase_ge_3x_threshold_selected = phase_credit_threshold_ge[2];
          phase_ge_4x_threshold_selected = phase_credit_threshold_ge[3];
        end
        3'd2: begin
          phase_ge_2x_threshold_selected = phase_credit_threshold_ge[2];
          phase_ge_3x_threshold_selected = phase_credit_threshold_ge[3];
          phase_ge_4x_threshold_selected = phase_credit_threshold_ge[4];
        end
        3'd3: begin
          phase_ge_2x_threshold_selected = phase_credit_threshold_ge[3];
          phase_ge_3x_threshold_selected = phase_credit_threshold_ge[4];
          phase_ge_4x_threshold_selected = phase_credit_threshold_ge[5];
        end
        3'd4: begin
          phase_ge_2x_threshold_selected = phase_credit_threshold_ge[4];
          phase_ge_3x_threshold_selected = phase_credit_threshold_ge[5];
          phase_ge_4x_threshold_selected = phase_credit_threshold_ge[6];
        end
        default: begin end
      endcase

      if (phase_credit_positive_overflow_selected) begin
        phase_ge_2x_next = 1'b0;
        phase_ge_3x_next = 1'b0;
        phase_ge_4x_next = 1'b0;
      end else if (phase_credit_negative_underflow_selected) begin
        phase_ge_2x_next = 1'b1;
        phase_ge_3x_next = 1'b1;
        phase_ge_4x_next = 1'b1;
      end else begin
        phase_ge_2x_next = phase_ge_2x_threshold_selected;
        phase_ge_3x_next = phase_ge_3x_threshold_selected;
        phase_ge_4x_next = phase_ge_4x_threshold_selected;
      end
      packet_sample_count_to_send = buffered_sample_count;
      if (MANAGED_AUDIO || EXTERNAL_AUDIO_REF) begin
        // The ingress has already paced the samples using the active reference.
        packet_sample_count_to_send = buffered_sample_count;
      end else if (USE_PACKET_PHASE_CREDIT) begin
        if (buffered_sample_count != 3'd0) begin
          if (phase_credit_pixel_clock_hz == 32'd0)
            packet_sample_count_to_send = 3'd1;
          else if (phase_ge_4x_q)
            packet_sample_count_to_send = 3'd4;
          else if (phase_ge_3x_q)
            packet_sample_count_to_send = 3'd3;
          else if (phase_ge_2x_q)
            packet_sample_count_to_send = 3'd2;
          else
            packet_sample_count_to_send = 3'd1;
          if (packet_sample_count_to_send > buffered_sample_count)
            packet_sample_count_to_send = buffered_sample_count;
        end else begin
          packet_sample_count_to_send = 3'd0;
        end
      end else begin
        if (buffered_sample_count > 3'(MAX_AUDIO_SAMPLES_PER_PACKET))
          packet_sample_count_to_send = 3'(MAX_AUDIO_SAMPLES_PER_PACKET);
        if (extra_sample_credit_mode &&
            (extra_sample_credit_sum >= 33'd65_536) &&
            (buffered_sample_count >= 3'd3))
          packet_sample_count_to_send = 3'd3;
      end
    end

    // Select one packet when the line token arrives, then hold a complete
    // snapshot for the assembler. This breaks the horizontal-coordinate and
    // ACR priority cone away from the assembler's 248 payload-register enables.
    // CTS 1.4b §7.8.2 gives Audio Sample Packets priority, while ACR values
    // must still meet their exact average update rate. Keep samples in the
    // primary line slot; use a due secondary slot for ACR and per-frame AVI/
    // Audio InfoFrame deadlines before spending that slot on another sample.
    // Two SD slots carry just over six samples per line at 192 kHz.
    // After a metadata packet let the queue recover for two lines before
    // using another slot for metadata. Keep requests pending until accepted.
    logic [1:0] sd_recovery;
    wire sd_high_rate = USE_PACKET_PHASE_CREDIT && (MANAGED_AUDIO ? active_rate>=5 : AUDIO_SAMPLE_RATE_HZ >= 176_400) &&
                        (video_vic == 2 || video_vic == 3 || video_vic == 17 || video_vic == 18);
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn)
        sd_recovery <= 0;
      else if (!hdmi_mode_active || !sd_high_rate || !audio_packets_enabled)
        sd_recovery <= 0;
      else if (packet_handshake && !select_sample_q)
        sd_recovery <= 3;
      else if (line_prepare && sd_recovery != 0)
        sd_recovery <= sd_recovery - 1'b1;
    end
    wire metadata_slot = (second_slot_window || !sample_request) && sd_recovery == 0;
    assign select_acr = acr_request && metadata_slot;
    assign select_avi = avi_request && !select_acr &&
                        metadata_slot;
    assign select_infoframe = infoframe_request && !select_acr && !select_avi &&
                              metadata_slot;
    assign select_sample = sample_request && !select_acr && !select_avi &&
                           !select_infoframe;

    assign candidate_packet_header = ({24{select_sample_q}} & sample_header) |
                                     ({24{select_acr_q}} & acr_header) |
                                     ({24{select_infoframe_q}} & info_header) |
                                     ({24{select_avi_q}} & avi_header);
    assign candidate_packet_sub0 = ({56{select_sample_q}} & sample_sub[0]) |
                                   ({56{select_acr_q}} & acr_sub[0]) |
                                   ({56{select_infoframe_q}} & info_sub[0]) |
                                   ({56{select_avi_q}} & avi_sub[0]);
    assign candidate_packet_sub1 = ({56{select_sample_q}} & sample_sub[1]) |
                                   ({56{select_acr_q}} & acr_sub[1]) |
                                   ({56{select_infoframe_q}} & info_sub[1]) |
                                   ({56{select_avi_q}} & avi_sub[1]);
    assign candidate_packet_sub2 = ({56{select_sample_q}} & sample_sub[2]) |
                                   ({56{select_acr_q}} & acr_sub[2]) |
                                   ({56{select_infoframe_q}} & info_sub[2]) |
                                   ({56{select_avi_q}} & avi_sub[2]);
    assign candidate_packet_sub3 = ({56{select_sample_q}} & sample_sub[3]) |
                                   ({56{select_acr_q}} & acr_sub[3]) |
                                   ({56{select_infoframe_q}} & info_sub[3]) |
                                   ({56{select_avi_q}} & avi_sub[3]);

    // A gain result arriving on the single primary token blocks the
    // snapshot. Retry one pixel later, still before the first preamble.
    // Keep ACR/InfoFrame line accounting on the original token only.
    logic retry_primary;
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn)
        retry_primary <= 1'b0;
      else
        retry_primary <= ((USE_PACKET_PHASE_CREDIT &&
                           (AUDIO_SAMPLE_RATE_HZ == 88_200 || AUDIO_SAMPLE_RATE_HZ == 96_000)) || sd_high_rate) &&
                         line_prepare && gain_output_valid && pixel_audio_enable;
    end
    assign packet_prepare_window = line_prepare || retry_primary ||
                                   (second_slot_window && !second_slot_used);
    assign packet_launch = !packet_offer_q && packet_prepare_window && hdmi_mode_active &&
                           packet_ready &&
                           (select_acr || select_avi || select_infoframe || select_sample) &&
                           !packet_cancel_link &&
                           !(select_sample && gain_output_valid) &&
                           (!packet_cancel || select_avi);
    assign packet_valid = packet_offer_q && packet_payload_ready_q && !packet_cancel_link &&
                          (!packet_cancel || select_avi_q);
    assign packet_is_avi_offer = packet_offer_q && select_avi_q;
    assign packet_header = packet_header_q;
    assign packet_sub0 = packet_sub0_q;
    assign packet_sub1 = packet_sub1_q;
    assign packet_sub2 = packet_sub2_q;
    assign packet_sub3 = packet_sub3_q;
    assign packet_handshake = packet_valid && packet_ready;
    assign sample_packet_commit_now = packet_island_committed && !packet_island_committed_q &&
                                      pending_sample_commit;
    assign packet_sample_fire = sample_packet_commit_now;
    assign packet_samples_remaining = buffered_sample_count -
        (sample_packet_buffer_commit ? packet_sample_count_q : 3'd0);

    // Freeze the sample count while the assembler owns a packet. It is a
    // compact control register, so capture the exact phase-selected count at
    // launch without putting that late launch pulse on the wide payload bus.
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        packet_sample_count_q <= 3'd0;
      end else if (!packet_offer_q && packet_ready) begin
        packet_sample_count_q <= packet_sample_count_to_send;
      end
    end

    // Selection is registered at launch. Capture the selected payload on the
    // following pixel so scheduler-window/priority decode only drives a few
    // selection flops, never the 248-bit payload register enable or data mux.
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        packet_header_q <= '0;
        packet_sub0_q <= '0;
        packet_sub1_q <= '0;
        packet_sub2_q <= '0;
        packet_sub3_q <= '0;
      end else if (packet_offer_q && !packet_payload_ready_q) begin
        packet_header_q <= candidate_packet_header;
        packet_sub0_q <= candidate_packet_sub0;
        packet_sub1_q <= candidate_packet_sub1;
        packet_sub2_q <= candidate_packet_sub2;
        packet_sub3_q <= candidate_packet_sub3;
      end
    end

    // Track the registered packet-count snapshot continuously. Packet launch
    // and the eventual island commit are separated by the serializer's line
    // preparation window, so the delta is ready before either commit pulse.
    // Removing packet_launch from this register's enable path also keeps the
    // scheduler's wide phase counter out of the phase-credit arithmetic cone.
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        packet_sample_phase_delta_q <= 35'sd0;
        packet_sample_phase_delta_magnitude_q <= 35'd0;
      end else if (!USE_PACKET_PHASE_CREDIT || !pixel_audio_enable ||
                   profile_params_changed || (pixel_clock_hz == 32'd0)) begin
        packet_sample_phase_delta_q <= 35'sd0;
        packet_sample_phase_delta_magnitude_q <= 35'd0;
      end else begin
        packet_sample_phase_delta_q <= sample_phase_delta_for_packet(
            video_vic, packet_sample_count_q, pixel_clock_hz);
        packet_sample_phase_delta_magnitude_q <= sample_phase_delta_magnitude_for_packet(
            video_vic, packet_sample_count_q, pixel_clock_hz);
      end
    end

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        second_slot_used <= 1'b0;
      end else if (rd_clear || profile_params_changed || line_prepare ||
                   !second_slot_window) begin
        second_slot_used <= 1'b0;
      end else if (packet_launch && second_slot_window) begin
        second_slot_used <= 1'b1;
      end
    end

    // Reserve sample frames when a packet is offered. Dequeue them only when
    // the assembler actually starts the packet; a cancelled unstarted packet
    // leaves the samples in the FIFO-side buffer.
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        packet_active_q <= 1'b0;
        packet_island_committed_q <= 1'b0;
        pending_sample_commit <= 1'b0;
        extra_sample_credit <= 32'd0;
        packet_sample_phase_error <= 64'sd0;
        phase_error_reset_pending_q <= 1'b0;
        sample_packet_buffer_commit <= 1'b0;
        phase_ge_2x_q <= 1'b0;
        phase_ge_3x_q <= 1'b0;
        phase_ge_4x_q <= 1'b0;
      end else begin
        packet_active_q <= packet_active;
        packet_island_committed_q <= packet_island_committed;
        // Register the commit pulse before it fans out to the sample-buffer
        // shift/enable network. The reserved packet is already snapshotted in
        // the assembler, so the buffer may retire its frames one pixel later.
        sample_packet_buffer_commit <= !rd_clear && sample_packet_commit_now;
        phase_error_reset_pending_q <= profile_params_changed;
        if (rd_clear || !pixel_audio_enable || phase_error_reset_pending_q ||
            !USE_PACKET_PHASE_CREDIT || (pixel_clock_hz == 32'd0))
          packet_sample_phase_error <= 64'sd0;
        else if (sample_packet_buffer_commit)
          packet_sample_phase_error <= packet_sample_phase_error +
              $signed({{29{packet_sample_phase_delta_q[34]}}, packet_sample_phase_delta_q});
        else
          packet_sample_phase_error <= packet_sample_phase_error +
                                       $signed(64'(AUDIO_SAMPLE_RATE_HZ));

        if (rd_clear || !pixel_audio_enable || profile_params_changed ||
            phase_error_reset_pending_q || !USE_PACKET_PHASE_CREDIT ||
            (pixel_clock_hz == 32'd0)) begin
          phase_ge_2x_q <= 1'b0;
          phase_ge_3x_q <= 1'b0;
          phase_ge_4x_q <= 1'b0;
        end else begin
          phase_ge_2x_q <= phase_ge_2x_next;
          phase_ge_3x_q <= phase_ge_3x_next;
          phase_ge_4x_q <= phase_ge_4x_next;
        end
        if (rd_clear || !pixel_audio_enable || profile_params_changed) begin
          pending_sample_commit <= 1'b0;
          extra_sample_credit <= 32'd0;
        end else if (sample_packet_commit_now) begin
          pending_sample_commit <= 1'b0;
          if (extra_sample_credit_mode) begin
            if (packet_sample_count_q == 3'd3 &&
                extra_sample_credit_sum >= 33'd65_536)
              extra_sample_credit <= 32'(extra_sample_credit_sum - 33'd65_536);
            else if (extra_sample_credit_sum > 33'd131_071)
              extra_sample_credit <= 32'd131_071;
            else
              extra_sample_credit <= 32'(extra_sample_credit_sum);
          end else begin
            extra_sample_credit <= 32'd0;
          end
        end else if (pending_sample_commit && !packet_active &&
                     (packet_cancel_link ||
                      (packet_cancel && !packet_island_committed))) begin
          pending_sample_commit <= 1'b0;
        end else if (packet_launch && select_sample) begin
          pending_sample_commit <= 1'b1;
        end
      end
    end

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        packet_offer_q <= 1'b0;
        packet_payload_ready_q <= 1'b0;
        select_acr_q <= 1'b0;
        select_avi_q <= 1'b0;
        select_infoframe_q <= 1'b0;
        select_sample_q <= 1'b0;
      end else begin
        // Keep the selector metadata current while idle. At launch it is
        // already one small registered vector, so the scheduler/audio-enable
        // controls do not fan out to the payload snapshot registers.
        if (!packet_offer_q && packet_ready) begin
          select_acr_q <= select_acr;
          select_avi_q <= select_avi;
          select_infoframe_q <= select_infoframe;
          select_sample_q <= select_sample;
        end
        if (packet_handshake) begin
          packet_offer_q <= 1'b0;
          packet_payload_ready_q <= 1'b0;
        end else if (packet_offer_q &&
                     (packet_cancel_link || (packet_cancel && !select_avi_q))) begin
          packet_offer_q <= 1'b0;
          packet_payload_ready_q <= 1'b0;
        end else if (packet_launch) begin
          packet_offer_q <= 1'b1;
          packet_payload_ready_q <= 1'b0;
        end else if (packet_offer_q && !packet_payload_ready_q) begin
          packet_payload_ready_q <= 1'b1;
        end
      end
    end

    // CTS 7-29 requires the long-term ACR update average to remain exact.
    // Advance phase once per video line even while a due packet waits for a
    // sample-priority slot, and retain every accumulated due update.
    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        acr_pending_count <= 2'd1;
        acr_line_phase <= '0;
        infoframe_due <= 1'b1;
        avi_due <= 1'b1;
        vsync_q <= 1'b0;
      end else if (rd_clear) begin
        acr_pending_count <= 2'd1;
        acr_line_phase <= '0;
        infoframe_due <= 1'b1;
        avi_due <= 1'b1;
        vsync_q <= vsync;
      end else if (profile_params_changed) begin
        acr_pending_count <= 2'd1;
        acr_line_phase <= '0;
        infoframe_due <= 1'b1;
        avi_due <= 1'b1;
        vsync_q <= vsync;
      end else begin
        vsync_q <= vsync;

        if (!hdmi_mode_active) begin
          infoframe_due <= 1'b1;
          avi_due <= 1'b1;
        end

        if (!pixel_audio_enable || rd_flush_pending) begin
          acr_pending_count <= 2'd1;
          acr_line_phase <= '0;
          infoframe_due <= 1'b1;
        end else begin
          if (line_prepare) begin
            if (USE_VIDEO_PROFILE_CLOCKS ||
                (acr_line_phase_increment < 64'(scheduler_pixel_clock_hz))) begin
              if (acr_line_tick)
                acr_line_phase <= acr_line_phase - acr_line_phase_threshold;
              else
                acr_line_phase <= acr_line_phase + ACR_PHASE_WIDTH'(acr_line_phase_increment);
            end else if (acr_line_tick) begin
              acr_line_phase <= 32'(acr_line_phase_sum - 64'(scheduler_pixel_clock_hz));
            end else begin
              acr_line_phase <= acr_line_phase_sum[ACR_PHASE_WIDTH-1:0];
            end
          end

          case ({ref_locked ? ref_update : (line_prepare && acr_line_tick),
                 packet_handshake && select_acr_q})
            2'b10: if (acr_pending_count != 2'd3)
                     acr_pending_count <= acr_pending_count + 1'b1;
            2'b01: if (acr_pending_count != 2'd0)
                     acr_pending_count <= acr_pending_count - 1'b1;
            default: begin end
          endcase
        end

        if (packet_handshake && select_infoframe_q)
          infoframe_due <= 1'b0;
        if (packet_handshake && select_avi_q)
          avi_due <= 1'b0;

        if (vsync_rise) begin
          infoframe_due <= 1'b1;
          avi_due <= 1'b1;
        end
      end
    end

    initial begin
      if (ACR_N <= 0 || ACR_PACKET_RATE_HZ <= 0)
        $error("ACR_N must produce a positive HDMI 1.4b CTS update rate");
      if (MAX_AUDIO_SAMPLES_PER_PACKET < 1 || MAX_AUDIO_SAMPLES_PER_PACKET > 4)
        $error("MAX_AUDIO_SAMPLES_PER_PACKET must be in the range 1..4");
      if (EXTRA_SAMPLE_CREDIT_INCREMENT < 1 || EXTRA_SAMPLE_CREDIT_INCREMENT > 65_535)
        $error("EXTRA_SAMPLE_CREDIT_INCREMENT must be in the range 1..65535");
    end
  end else begin : g_hdmi_audio_disabled
    assign audio_accept = 0;
    logic vsync_q;
    logic vsync_rise;
    logic avi_due;
    logic [23:0] avi_header;
    logic [55:0] avi_sub [0:3];
    hdmi_avi_infoframe #(
      .COLOR_MODE(AVI_COLOR_MODE), .DYNAMIC_COLOR_MODE(DYNAMIC_AVI_COLOR_MODE),
      .COLORIMETRY(AVI_COLORIMETRY), .YCC_RANGE(AVI_YCC_RANGE)
    ) u_avi_infoframe (
      .video_vic(video_vic), .output_color_ycbcr(output_color_ycbcr),
      .header(avi_header), .subpacket(avi_sub)
    );
    assign vsync_rise = vsync && !vsync_q;
    assign audio_pcm_tready = 1'b1;
    assign packet_valid = hdmi_mode_active && line_prepare && packet_ready && avi_due;
    assign packet_cancel = 1'b0;
    assign packet_cancel_link = !hdmi_mode_active && !packet_active;
    always_comb begin
      // The STATIC_AVI_ONLY assembler consumes this constant payload directly.
      packet_header = avi_header;
      packet_sub0 = avi_sub[0];
      packet_sub1 = avi_sub[1];
      packet_sub2 = avi_sub[2];
      packet_sub3 = avi_sub[3];
    end
    assign audio_underflow_event = 1'b0;
    assign audio_overflow_event = 1'b0;

    always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
      if (!pixel_aresetn) begin
        vsync_q <= 1'b0;
        avi_due <= 1'b1;
      end else begin
        vsync_q <= vsync;
        if (!hdmi_mode_active) begin
          avi_due <= 1'b1;
        end else if (line_prepare) begin
          if (packet_valid && packet_ready && avi_due)
            avi_due <= 1'b0;
        end
        if (vsync_rise) begin
          avi_due <= 1'b1;
        end
      end
    end
  end endgenerate
endmodule
