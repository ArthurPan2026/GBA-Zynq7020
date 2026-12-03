// Dual-line-prefetch nearest-neighbor scaler for BRAM-backed video paths.
// The input side captures the next source row into the free bank while the
// output side emits repeated rows from the current bank.
module axis_video_nn_scaler_prefetch #(
  parameter integer MAX_INPUT_WIDTH = 1920,
  parameter integer MAX_INPUT_HEIGHT = 1080,
  parameter integer OUTPUT_WIDTH = 1920,
  parameter integer OUTPUT_HEIGHT = 1080,
  parameter integer MAX_BUFFER_WIDTH = 240,
  parameter integer MAX_BUFFER_HEIGHT = 160
) (
  input logic aclk, input logic aresetn,
  input logic [15:0] cfg_width, input logic [15:0] cfg_height,
  input logic [10:0] cfg_output_width, input logic [10:0] cfg_output_height,
  input logic [10:0] cfg_active_width, input logic [10:0] cfg_active_height,
  input logic [10:0] cfg_x_offset, input logic [10:0] cfg_y_offset,
  input logic [10:0] cfg_source_x_origin, input logic [10:0] cfg_source_y_origin,
  input logic [10:0] cfg_x_step, input logic [10:0] cfg_x_rem,
  input logic [10:0] cfg_y_step, input logic [10:0] cfg_y_rem,
  input logic clear_errors,
  input logic [23:0] s_axis_tdata, input logic s_axis_tvalid,
  output logic s_axis_tready, input logic s_axis_tuser, input logic s_axis_tlast,
  output logic [23:0] m_axis_tdata, output logic m_axis_tvalid,
  input logic m_axis_tready, output logic m_axis_tuser, output logic m_axis_tlast,
  output logic busy, output logic [31:0] frame_count,
  output logic [31:0] error_flags,
  output logic [10:0] active_width, output logic [10:0] active_height
);
  typedef enum logic [2:0] {
    ST_WAIT_SOF, ST_DROP, ST_WAIT_LINE, ST_PAD_TOP,
    ST_EMIT_ROW, ST_PAD_BOTTOM, ST_BYPASS
  } state_t;
  state_t state;

  logic cfg_invalid_geometry, cfg_bypass_1to1;
  logic cfg_invalid_geometry_comb, cfg_bypass_1to1_comb;
  logic [10:0] in_width, cfg_input_last_y, input_last_y, bypass_x_left, bypass_y_left;
  logic cfg_input_single_column, cfg_input_single_pixel, input_single_column;
  logic input_is_last_line, input_frame_finished, input_abort;
  logic [10:0] input_x, input_y, input_pixels_left, input_reuse_source_y;
  logic [10:0] input_y_crop_last;
  logic input_row_in_crop;
  logic input_frame_active, input_frame_done, capture_active;
  logic capture_bank, next_write_bank, output_read_bank;
  logic [1:0] line_valid;
  logic [10:0] line_y0, line_y1;
  logic output_frame_completed, stream_synchronized;
  logic output_sof_pending;
  logic frame_count_pending;

  logic [10:0] x_offset, y_offset, emit_x, output_x_last, out_y_total, active_y_remaining;
  logic [10:0] active_x_start_last, active_x_remaining;
  logic active_x_window;
  logic [10:0] pad_top_left, pad_bottom_left;

  logic top_emitted;
  localparam integer SOURCE_X_WIDTH =
      (MAX_BUFFER_WIDTH > 1) ? $clog2(2 * MAX_BUFFER_WIDTH + 1) : 2;
  logic [SOURCE_X_WIDTH-1:0] line_read_source_x, line_read_next_x;
  logic [SOURCE_X_WIDTH-1:0] line_read_step_plus_one;
  logic [SOURCE_X_WIDTH-1:0] line_buf_read_current_x, line_buf_read_addr;
  logic [10:0] line_read_x_error, line_read_next_error;
  logic [10:0] line_read_error_threshold;
  logic line_read_carry, line_read_next_carry;
  logic line_read_carry_low_always, line_read_carry_high_possible;
  logic [11:0] line_read_carry_low_threshold, line_read_carry_high_threshold;
  logic [11:0] cfg_x_rem_twice, cfg_x_error_threshold_twice;
  logic [11:0] line_read_error_extended;
  logic [10:0] source_y, source_x_origin, source_y_origin;
  logic [10:0] x_step, x_rem, y_step, y_rem, y_error;
  logic [11:0] y_error_sum;
  logic [10:0] y_error_next_calc, y_increment_calc;
  logic [10:0] y_step_plus_one, y_error_next_pending, y_increment_pending;
  logic y_carry;

  logic bank0_free, bank1_free, any_bank_free, selected_write_bank;
  logic [1:0] line_bank_reusable;
  logic line_bank_release_pending;
  logic selected_line0_match, selected_line1_match;
  logic selected_line_valid, selected_line_bank;
  logic input_sof_allowed, input_sof_abort, input_line_error;
  logic input_first_pixel, input_new_line_pixel, input_capture_pixel;
  logic scaled_ready, bypass_ready, input_scaled_handshake;
  logic bypass_handshake, input_sof_handshake, input_stream_handshake;
  logic abort_pending, abort_pending_to_wait;
  logic input_pixel_accept, input_line_complete;
  logic [10:0] input_pixel_y, input_pixel_x;
  logic line_buf_wr_en, line_buf_wr_bank;
  logic [10:0] line_buf_wr_addr;
  logic line_buf_read_issue, line_buf_read_valid, line_buf_read_pop;
  logic [23:0] line_buf_read_data;
  logic line_buf_pixel_needed;
  logic bypass_start, bypass_active_beat, bypass_beat;
  logic output_row_end, output_frame_finish;

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      cfg_invalid_geometry <= 1'b1;
      cfg_bypass_1to1 <= 1'b0;
      cfg_input_last_y <= '0;
      cfg_input_single_column <= 1'b0;
      cfg_input_single_pixel <= 1'b0;
    end else begin
      cfg_invalid_geometry <= cfg_invalid_geometry_comb;
      cfg_bypass_1to1 <= cfg_bypass_1to1_comb;
      cfg_input_last_y <= cfg_height[10:0] - 11'd1;
      cfg_input_single_column <= (cfg_width == 1);
      cfg_input_single_pixel <= (cfg_width == 1) && (cfg_height == 1);
    end
  end

  always_comb begin
    cfg_x_rem_twice = {1'b0, cfg_x_rem} << 1;
    cfg_x_error_threshold_twice =
        (({1'b0, cfg_active_width} - {1'b0, cfg_x_rem}) << 1);
    line_read_error_extended = {1'b0, line_read_x_error};

    cfg_bypass_1to1_comb = (cfg_width == cfg_output_width) &&
                           (cfg_height == cfg_output_height) &&
                           (cfg_active_width == cfg_width) &&
                           (cfg_active_height == cfg_height) &&
                           (cfg_x_offset == 0) && (cfg_y_offset == 0) &&
                           (cfg_source_x_origin == 0) && (cfg_source_y_origin == 0) &&
                           (cfg_x_step == 11'd1) && (cfg_x_rem == 0) &&
                           (cfg_y_step == 11'd1) && (cfg_y_rem == 0);
    cfg_invalid_geometry_comb = (cfg_width == 0) || (cfg_height == 0) ||
                          (cfg_output_width == 0) || (cfg_output_height == 0) ||
                          (cfg_output_width > OUTPUT_WIDTH) ||
                          (cfg_output_height > OUTPUT_HEIGHT) ||
                          (cfg_width > MAX_INPUT_WIDTH) ||
                          (cfg_height > MAX_INPUT_HEIGHT) ||
                          (!cfg_bypass_1to1_comb &&
                           ((cfg_width > MAX_BUFFER_WIDTH) ||
                            (cfg_height > MAX_BUFFER_HEIGHT))) ||
                          (cfg_active_width == 0) || (cfg_active_height == 0) ||
                          (cfg_active_width > cfg_output_width) ||
                          (cfg_active_height > cfg_output_height) ||
                          (({1'b0, cfg_x_offset} + {1'b0, cfg_active_width}) >
                           {1'b0, cfg_output_width}) ||
                          (({1'b0, cfg_y_offset} + {1'b0, cfg_active_height}) >
                           {1'b0, cfg_output_height}) ||
                          (cfg_source_x_origin >= cfg_width) ||
                          (cfg_source_y_origin >= cfg_height) ||
                          (cfg_x_rem >= cfg_active_width) ||
                          (cfg_y_rem >= cfg_active_height) ||
                          (cfg_x_step > MAX_INPUT_WIDTH) ||
                          (cfg_y_step > MAX_INPUT_HEIGHT);

    bank0_free = (line_bank_reusable[0] || output_frame_completed) &&
                 !(capture_active && !capture_bank);
    bank1_free = (line_bank_reusable[1] || output_frame_completed) &&
                 !(capture_active && capture_bank);
    any_bank_free = bank0_free || bank1_free;
    if (!next_write_bank)
      selected_write_bank = bank0_free ? 1'b0 : 1'b1;
    else
      selected_write_bank = bank1_free ? 1'b1 : 1'b0;

    selected_line_valid = 1'b0;
    selected_line_bank = 1'b0;
    if (line_valid[0] && (line_y0 == source_y)) begin
      selected_line_valid = 1'b1;
      selected_line_bank = 1'b0;
    end else if (line_valid[1] && (line_y1 == source_y)) begin
      selected_line_valid = 1'b1;
      selected_line_bank = 1'b1;
    end

    input_sof_allowed = ((state == ST_WAIT_SOF) || (state == ST_DROP)) &&
                        input_frame_done && !input_frame_active &&
                        !capture_active && any_bank_free;
    input_sof_abort = !cfg_bypass_1to1 && s_axis_tvalid && s_axis_tuser &&
                      input_frame_active;

    // Keep the scaled capture handshake independent of the downstream video
    // READY path. The 1:1 bypass has its own transparent backpressure path.
    scaled_ready = 1'b0;
    if (cfg_invalid_geometry) begin
      scaled_ready = ((state == ST_WAIT_SOF) || (state == ST_DROP));
    end else if (input_sof_abort) begin
      scaled_ready = 1'b0;
    end else if (s_axis_tuser) begin
      scaled_ready = input_sof_allowed;
    end else if ((state == ST_WAIT_SOF) || (state == ST_DROP)) begin
      scaled_ready = 1'b1;
    end else if (capture_active) begin
      scaled_ready = 1'b1;
    end else begin
      scaled_ready = input_frame_active && any_bank_free;
    end

    bypass_ready = 1'b0;
    if (cfg_invalid_geometry) begin
      bypass_ready = ((state == ST_WAIT_SOF) || (state == ST_DROP));
    end else if ((state == ST_WAIT_SOF) || (state == ST_DROP)) begin
      bypass_ready = m_axis_tready;
    end else if (state == ST_BYPASS) begin
      bypass_ready = !s_axis_tuser && m_axis_tready;
    end

    if (abort_pending)
      s_axis_tready = 1'b0;
    else if (cfg_bypass_1to1)
      s_axis_tready = bypass_ready;
    else
      s_axis_tready = scaled_ready;

    input_scaled_handshake = s_axis_tvalid && scaled_ready &&
                             !abort_pending && !cfg_bypass_1to1;
    bypass_handshake = s_axis_tvalid && bypass_ready &&
                       !abort_pending && cfg_bypass_1to1;
    input_sof_handshake = s_axis_tvalid && s_axis_tuser &&
        !abort_pending && ((cfg_bypass_1to1 && bypass_ready) ||
                           (!cfg_bypass_1to1 && scaled_ready));
    input_stream_handshake = cfg_bypass_1to1 ? bypass_handshake :
                                               input_scaled_handshake;

    input_first_pixel = input_scaled_handshake && s_axis_tuser &&
                        !cfg_invalid_geometry;
    input_new_line_pixel = input_scaled_handshake && !s_axis_tuser &&
                           input_frame_active && !capture_active &&
                           (state != ST_DROP);
    input_capture_pixel = input_scaled_handshake && !s_axis_tuser &&
                          capture_active && (state != ST_DROP);
    input_pixel_accept = input_first_pixel || input_new_line_pixel ||
                         input_capture_pixel;
    input_pixel_y = input_first_pixel ? 11'd0 : input_y;
    input_pixel_x = (input_first_pixel || input_new_line_pixel) ? 11'd0 : input_x;
    input_reuse_source_y = input_first_pixel ? cfg_source_y_origin : source_y;
    input_line_error = 1'b0;
    if (input_first_pixel)
      input_line_error = (s_axis_tlast != cfg_input_single_column);
    else if (input_new_line_pixel)
      input_line_error = (s_axis_tlast != input_single_column);
    else if (input_capture_pixel)
      input_line_error = (s_axis_tlast != (input_pixels_left == 11'd1));
    input_line_complete = input_pixel_accept && s_axis_tlast && !input_line_error;

    // A malformed line may write into its reserved free bank; line_valid is
    // asserted only after a complete, correctly framed line, so partial data
    // is never exposed to the output side.
    line_buf_wr_en = input_pixel_accept;
    line_buf_wr_bank = (input_first_pixel || input_new_line_pixel) ?
                       selected_write_bank : capture_bank;
    line_buf_wr_addr = input_pixel_x;

    bypass_start = ((state == ST_WAIT_SOF) || (state == ST_DROP)) &&
                   cfg_bypass_1to1 && !cfg_invalid_geometry &&
                   s_axis_tvalid && s_axis_tuser;
    bypass_active_beat = (state == ST_BYPASS) && !s_axis_tuser;
    bypass_beat = bypass_start || bypass_active_beat;

    // The registered carry selects the current source step. A second set of
    // precomputed thresholds predicts the following carry without placing the
    // error comparator and source-address adder in one timing path.
    line_read_next_carry = line_read_carry ?
        (line_read_carry_high_possible &&
         (line_read_error_extended >= line_read_carry_high_threshold)) :
        (line_read_carry_low_always ||
         (line_read_error_extended >= line_read_carry_low_threshold));
    if (line_read_carry) begin
      line_read_next_x = line_read_source_x + line_read_step_plus_one;
      line_read_next_error = line_read_x_error - line_read_error_threshold;
    end else begin
      line_read_next_x = line_read_source_x + x_step;
      line_read_next_error = line_read_x_error + x_rem;
    end
    y_error_sum = {1'b0, y_error} + {1'b0, y_rem};
    y_carry = (y_error_sum >= {1'b0, active_height});
    if (y_carry) begin
      y_error_next_calc = y_error_sum - {1'b0, active_height};
      y_increment_calc = y_step_plus_one;
    end else begin
      y_error_next_calc = y_error_sum[10:0];
      y_increment_calc = y_step;
    end

    line_buf_pixel_needed = (state == ST_EMIT_ROW) &&
                            active_x_window &&
                            ((line_buf_read_valid &&
                              (line_buf_read_current_x < in_width)) ||
                             (!line_buf_read_valid &&
                              (line_read_source_x < in_width)));

    m_axis_tvalid = (state == ST_PAD_TOP) ||
                    (state == ST_EMIT_ROW) ||
                    (state == ST_PAD_BOTTOM) ||
                    (bypass_beat && s_axis_tvalid);
    if (line_buf_pixel_needed)
      m_axis_tvalid = line_buf_read_valid;
    m_axis_tuser = m_axis_tvalid && (emit_x == 0) &&
                   (output_sof_pending || (out_y_total == 0));
    m_axis_tlast = m_axis_tvalid && (emit_x == output_x_last);
    m_axis_tdata = 24'd0;
    if (bypass_beat) begin
      m_axis_tdata = s_axis_tdata;
      m_axis_tuser = s_axis_tuser;
      m_axis_tlast = s_axis_tlast;
    end else if ((state == ST_EMIT_ROW) &&
                 active_x_window &&
                 line_buf_read_valid &&
                 (line_buf_read_current_x < in_width)) begin
      m_axis_tdata = line_buf_read_data;
    end

    line_buf_read_pop = line_buf_read_valid && m_axis_tvalid && m_axis_tready;
    line_buf_read_issue = 1'b0;
    line_buf_read_addr = line_read_source_x;
    if ((state == ST_EMIT_ROW) && active_x_window) begin
      if (!line_buf_read_valid && (line_read_source_x < in_width))
        line_buf_read_issue = 1'b1;
      else if (line_buf_read_pop && (line_read_source_x < in_width))
        line_buf_read_issue = 1'b1;
    end

    output_row_end = m_axis_tvalid && m_axis_tready &&
                     (emit_x == output_x_last) &&
                     ((state == ST_EMIT_ROW) || (state == ST_PAD_TOP) ||
                      (state == ST_PAD_BOTTOM));
    output_frame_finish =
      (output_row_end && (state == ST_EMIT_ROW) &&
       (active_y_remaining <= 11'd1) && (pad_bottom_left == 0)) ||
      (output_row_end && (state == ST_PAD_BOTTOM) && (pad_bottom_left <= 1));

    busy = ((state != ST_WAIT_SOF) && (state != ST_DROP)) ||
           !input_frame_done;

  end

  (* ram_style = "block" *) logic [23:0] line_buf0 [0:MAX_BUFFER_WIDTH-1];
  (* ram_style = "block" *) logic [23:0] line_buf1 [0:MAX_BUFFER_WIDTH-1];
  logic [23:0] line_buf_read_data0, line_buf_read_data1;
  logic line_buf_read_valid0, line_buf_read_valid1;
  assign line_buf_read_data = output_read_bank ? line_buf_read_data1 :
                                                line_buf_read_data0;
  assign line_buf_read_valid = output_read_bank ? line_buf_read_valid1 :
                                                 line_buf_read_valid0;

  always_ff @(posedge aclk) begin
    if (line_buf_wr_en && !line_buf_wr_bank)
      line_buf0[line_buf_wr_addr] <= s_axis_tdata;
    if (!aresetn) begin
      line_buf_read_valid0 <= 1'b0;
    end else if (line_buf_read_issue && !output_read_bank) begin
      line_buf_read_data0 <= line_buf0[line_buf_read_addr];
      line_buf_read_valid0 <= 1'b1;
    end else if (line_buf_read_pop || (state != ST_EMIT_ROW) ||
                 output_read_bank) begin
      line_buf_read_valid0 <= 1'b0;
    end
  end

  always_ff @(posedge aclk) begin
    if (line_buf_wr_en && line_buf_wr_bank)
      line_buf1[line_buf_wr_addr] <= s_axis_tdata;
    if (!aresetn) begin
      line_buf_read_valid1 <= 1'b0;
    end else if (line_buf_read_issue && output_read_bank) begin
      line_buf_read_data1 <= line_buf1[line_buf_read_addr];
      line_buf_read_valid1 <= 1'b1;
    end else if (line_buf_read_pop || (state != ST_EMIT_ROW) ||
                 !output_read_bank) begin
      line_buf_read_valid1 <= 1'b0;
    end
  end

  assign input_is_last_line = (input_y == input_last_y);
  assign input_frame_finished = input_line_complete &&
      (input_first_pixel ? cfg_input_single_pixel : input_is_last_line);
  assign input_abort = input_sof_abort || input_line_error ||
                       (input_scaled_handshake && s_axis_tuser &&
                        cfg_invalid_geometry);
  assign input_frame_done = !input_frame_active;

  always_ff @(posedge aclk) begin
    if (!aresetn || cfg_bypass_1to1 || input_abort || input_frame_finished)
      input_frame_active <= 1'b0;
    else if (input_first_pixel)
      input_frame_active <= 1'b1;
  end

  // Preload x=1 at EOL so a new row's first beat does not gate this cursor
  // through the input-bank READY path.
  always_ff @(posedge aclk) begin
    if (!aresetn || cfg_bypass_1to1)
      input_x <= '0;
    else if (input_first_pixel)
      input_x <= cfg_input_single_column ? 11'd0 : 11'd1;
    else if (input_capture_pixel)
      input_x <= s_axis_tlast ? 11'd1 : input_x + 1'b1;
  end

  // Advance source-row/crop state only on accepted input line boundaries.
  // An aborted frame leaves these counters stale until the next valid SOF.
  always_ff @(posedge aclk) begin
    if (!aresetn || cfg_bypass_1to1) begin
      input_y <= '0;
      input_y_crop_last <= '0;
      input_row_in_crop <= 1'b0;
    end else if (input_first_pixel && !input_line_error) begin
      input_y <= (cfg_input_single_column && !cfg_input_single_pixel) ?
                 11'd1 : 11'd0;
      input_y_crop_last <= (cfg_source_y_origin == 0) ?
                           11'd0 : cfg_source_y_origin - 11'd1;
      input_row_in_crop <= (cfg_source_y_origin == 0) ||
                           (cfg_input_single_column &&
                            !cfg_input_single_pixel &&
                            (cfg_source_y_origin == 11'd1));
    end else if (!input_abort && input_line_complete &&
                 !input_is_last_line) begin
      if (!input_row_in_crop && (input_y == input_y_crop_last))
        input_row_in_crop <= 1'b1;
      input_y <= input_y + 1'b1;
    end
  end

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      capture_active <= 1'b0;
      capture_bank <= 1'b0;
      next_write_bank <= 1'b0;
      input_pixels_left <= '0;
      line_valid <= 2'b00;
    end else if (cfg_bypass_1to1) begin
      capture_active <= 1'b0;
      input_pixels_left <= '0;
      line_valid <= 2'b00;
    end else if (input_abort) begin
      capture_active <= 1'b0;
      input_pixels_left <= '0;
      line_valid <= 2'b00;
    end else begin
      if (input_first_pixel) begin
        if (input_line_complete && (cfg_source_y_origin == 0)) begin
          if (line_buf_wr_bank) line_valid <= 2'b10;
          else line_valid <= 2'b01;
        end else begin
          line_valid <= 2'b00;
        end
      end else if (input_new_line_pixel && !input_line_complete) begin
        // A recycled bank becomes invalid at its first new-row beat.
        if (line_buf_wr_bank) line_valid[1] <= 1'b0;
        else line_valid[0] <= 1'b0;
      end else if (input_line_complete) begin
        if (input_row_in_crop) begin
          if (line_buf_wr_bank) line_valid[1] <= 1'b1;
          else line_valid[0] <= 1'b1;
        end else begin
          if (line_buf_wr_bank) line_valid[1] <= 1'b0;
          else line_valid[0] <= 1'b0;
        end
      end

      if (input_first_pixel) begin
        capture_bank <= selected_write_bank;
        next_write_bank <= ~selected_write_bank;
        if (cfg_input_single_column) begin
          capture_active <= 1'b0;
          input_pixels_left <= '0;
        end else begin
          capture_active <= 1'b1;
          input_pixels_left <= cfg_width[10:0] - 11'd1;
        end
      end else if (input_new_line_pixel) begin
        capture_bank <= selected_write_bank;
        next_write_bank <= ~selected_write_bank;
        if (input_single_column) begin
          capture_active <= 1'b0;
          input_pixels_left <= '0;
        end else begin
          capture_active <= 1'b1;
          // The previous row EOL has already primed width-1.
        end
      end else if (input_capture_pixel) begin
        if (s_axis_tlast) begin
          capture_active <= 1'b0;
          input_pixels_left <= in_width - 11'd1;
        end else begin
          input_pixels_left <= input_pixels_left - 11'd1;
        end
      end
    end
  end

  // Store the row tag on its first accepted pixel. The bank's valid bit stays
  // clear until EOL is checked, so the tag cannot expose a partial line.
  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      line_y0 <= '0;
      line_y1 <= '0;
    end else if (input_first_pixel || input_new_line_pixel) begin
      if (line_buf_wr_bank)
        line_y1 <= input_pixel_y;
      else
        line_y0 <= input_pixel_y;
    end
  end

  // Track reusable banks one cycle after source_y advances. The ready path
  // then consumes a registered flag instead of a wide source_y comparison.
  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      line_bank_reusable <= 2'b11;
      line_bank_release_pending <= 1'b0;
    end else begin
      line_bank_release_pending <= output_row_end && (state == ST_EMIT_ROW);
      if (cfg_bypass_1to1 || input_sof_abort || input_line_error ||
          (input_scaled_handshake && s_axis_tuser && cfg_invalid_geometry) ||
          input_first_pixel)
        line_bank_reusable <= 2'b11;
      if (line_bank_release_pending) begin
        if (line_valid[0] && (line_y0 < source_y))
          line_bank_reusable[0] <= 1'b1;
        if (line_valid[1] && (line_y1 < source_y))
          line_bank_reusable[1] <= 1'b1;
      end
      if (input_line_complete) begin
        if (line_buf_wr_bank)
          line_bank_reusable[1] <=
              (input_first_pixel ? (cfg_source_y_origin != 0) :
                                   !input_row_in_crop) ||
              (input_pixel_y < input_reuse_source_y);
        else
          line_bank_reusable[0] <=
              (input_first_pixel ? (cfg_source_y_origin != 0) :
                                   !input_row_in_crop) ||
              (input_pixel_y < input_reuse_source_y);
      end
    end
  end

  // Separate the frame completion decision from the wide diagnostic counter.
  always_ff @(posedge aclk) begin
    if (!aresetn)
      frame_count <= '0;
    else if (frame_count_pending)
      frame_count <= frame_count + 1'b1;
  end

  // Track the active horizontal window per row. The counter advances only
  // when an output beat is accepted, so backpressure freezes the window.
  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      active_x_window <= 1'b0;
      active_x_remaining <= '0;
    end else if ((state == ST_WAIT_LINE) && selected_line_valid) begin
      active_x_window <= (x_offset == 0);
      active_x_remaining <= active_width;
    end else if ((state == ST_EMIT_ROW) && m_axis_tvalid && m_axis_tready) begin
      if (active_x_window) begin
        if (active_x_remaining == 11'd1) begin
          active_x_window <= 1'b0;
          active_x_remaining <= '0;
        end else begin
          active_x_remaining <= active_x_remaining - 11'd1;
        end
      end else if ((x_offset != 0) && (emit_x == active_x_start_last)) begin
        active_x_window <= 1'b1;
        active_x_remaining <= active_width;
      end
    end
  end

  // Keep horizontal read state, vertical DDA state, and the input/state
  // machine in separate register groups. Input framing errors are local to
  // the capture path and do not gate output-coordinate registers.
  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      line_read_source_x <= '0;
      line_read_x_error <= '0;
      line_read_carry <= 1'b0;
      line_buf_read_current_x <= '0;
    end else if (state == ST_WAIT_LINE) begin
      // Clear the horizontal DDA while waiting; do not route the row-tag hit
      // comparator into the error-register reset cone.
      line_read_x_error <= '0;
      line_read_carry <= 1'b0;
      if (selected_line_valid)
        line_read_source_x <= source_x_origin;
    end else if (line_buf_read_issue) begin
      line_read_source_x <= line_read_next_x;
      line_read_x_error <= line_read_next_error;
      line_read_carry <= line_read_next_carry;
      line_buf_read_current_x <= line_buf_read_addr;
    end
  end

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      y_error_next_pending <= '0;
      y_increment_pending <= '0;
    end else if (state == ST_WAIT_LINE) begin
      y_error_next_pending <= y_error_next_calc;
      y_increment_pending <= y_increment_calc;
    end
  end

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      source_y <= '0;
      y_error <= '0;
    end else if (input_first_pixel) begin
      source_y <= cfg_source_y_origin;
      y_error <= '0;
    end else if (output_row_end && (state == ST_EMIT_ROW)) begin
      source_y <= source_y + y_increment_pending;
      y_error <= y_error_next_pending;
    end
  end

  // Output row numbering advances only on completed output-row handshakes.
  // The SOF pending bit preserves the first visible row marker without placing
  // an input READY/error condition on the output-coordinate update path.
  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      out_y_total <= '0;
      output_sof_pending <= 1'b0;
    end else begin
      if (input_first_pixel && !input_line_error)
        output_sof_pending <= 1'b1;
      if (output_row_end) begin
        if (output_sof_pending) begin
          out_y_total <= 11'd1;
          output_sof_pending <= 1'b0;
        end else begin
          out_y_total <= out_y_total + 1'b1;
        end
      end
    end
  end

  // Output counters are loaded while the stream waits for SOF. Accepted SOF
  // no longer places READY/bank allocation on their configuration enables.
  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      emit_x <= '0;
      output_x_last <= '0;
      active_y_remaining <= '0;
      pad_top_left <= '0;
      pad_bottom_left <= '0;
    end else if ((state == ST_WAIT_SOF) || (state == ST_DROP)) begin
      emit_x <= '0;
      output_x_last <= cfg_output_width - 11'd1;
      active_y_remaining <= cfg_active_height;
      pad_top_left <= cfg_y_offset;
      pad_bottom_left <= cfg_output_height - cfg_y_offset - cfg_active_height;
    end else begin
      if (output_row_end)
        emit_x <= '0;
      else if (m_axis_tvalid && m_axis_tready &&
               ((state == ST_PAD_TOP) || (state == ST_EMIT_ROW) ||
                (state == ST_PAD_BOTTOM)))
        emit_x <= emit_x + 1'b1;

      if (output_row_end && (state == ST_EMIT_ROW)) begin
        if (active_y_remaining <= 11'd1)
          active_y_remaining <= '0;
        else
          active_y_remaining <= active_y_remaining - 1'b1;
      end
      if (output_row_end && (state == ST_PAD_TOP)) begin
        if (pad_top_left <= 11'd1)
          pad_top_left <= '0;
        else
          pad_top_left <= pad_top_left - 1'b1;
      end
      if (output_row_end && (state == ST_PAD_BOTTOM)) begin
        if (pad_bottom_left <= 11'd1)
          pad_bottom_left <= '0;
        else
          pad_bottom_left <= pad_bottom_left - 1'b1;
      end
    end
  end

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      state <= ST_WAIT_SOF;
      in_width <= '0; input_last_y <= '0; input_single_column <= 1'b0;
      active_width <= '0; active_height <= '0;
      x_offset <= '0; y_offset <= '0;
      active_x_start_last <= '0;
      top_emitted <= 1'b0;
      source_x_origin <= '0; source_y_origin <= '0;
      bypass_x_left <= '0; bypass_y_left <= '0;
      x_step <= '0; x_rem <= '0; y_step <= '0; y_rem <= '0;
      line_read_error_threshold <= '0;
      line_read_carry_low_always <= 1'b0;
      line_read_carry_high_possible <= 1'b0;
      line_read_carry_low_threshold <= '0;
      line_read_carry_high_threshold <= '0;
      line_read_step_plus_one <= '0;
      y_step_plus_one <= '0;
      output_read_bank <= 1'b0;
      output_frame_completed <= 1'b0;
      stream_synchronized <= 1'b0;
      frame_count_pending <= 1'b0;
      error_flags <= '0;
      abort_pending <= 1'b0;
      abort_pending_to_wait <= 1'b0;
    end else begin
      frame_count_pending <= 1'b0;
      if (clear_errors) error_flags <= '0;

      if (abort_pending) begin
        // Finish the already-presented AXI beat before suppressing the
        // damaged frame. This preserves TVALID and its payload under stall.
        if (m_axis_tvalid && m_axis_tready) begin
          abort_pending <= 1'b0;
          state <= abort_pending_to_wait ? ST_WAIT_SOF : ST_DROP;
        end
      end else if (input_sof_abort) begin
        error_flags[2] <= 1'b1;
        output_frame_completed <= 1'b0;
        if (m_axis_tvalid && !m_axis_tready) begin
          abort_pending <= 1'b1;
          abort_pending_to_wait <= 1'b1;
        end else begin
          state <= ST_WAIT_SOF;
          abort_pending <= 1'b0;
        end
      end else if (input_line_error) begin
        error_flags[1] <= 1'b1;
        output_frame_completed <= 1'b0;
        if (m_axis_tvalid && !m_axis_tready) begin
          abort_pending <= 1'b1;
          abort_pending_to_wait <= 1'b0;
        end else begin
          state <= ST_DROP;
          abort_pending <= 1'b0;
        end
      end else begin
        case (state)
          ST_WAIT_SOF, ST_DROP: begin
            if ((state == ST_WAIT_SOF) && stream_synchronized &&
                input_stream_handshake && !s_axis_tuser) begin
              error_flags[3] <= 1'b1;
            end
            if (input_sof_handshake) begin
              if (cfg_invalid_geometry) begin
                error_flags[0] <= 1'b1;
                state <= ST_DROP;
              end else begin
                stream_synchronized <= 1'b1;
                in_width <= cfg_width[10:0];
                input_last_y <= cfg_input_last_y;
                input_single_column <= cfg_input_single_column;
                active_width <= cfg_active_width;
                active_height <= cfg_active_height;
                x_offset <= cfg_x_offset;
                active_x_start_last <= (cfg_x_offset == 0) ?
                                        11'd0 : cfg_x_offset - 11'd1;
                y_offset <= cfg_y_offset;
                top_emitted <= 1'b0;
                source_x_origin <= cfg_source_x_origin;
                source_y_origin <= cfg_source_y_origin;
                x_step <= cfg_x_step; x_rem <= cfg_x_rem;
                line_read_error_threshold <= cfg_active_width - cfg_x_rem;
                line_read_carry_low_always <=
                    (cfg_x_rem_twice >= {1'b0, cfg_active_width});
                line_read_carry_low_threshold <=
                    (cfg_x_rem_twice >= {1'b0, cfg_active_width}) ? 12'd0 :
                    ({1'b0, cfg_active_width} - cfg_x_rem_twice);
                line_read_carry_high_possible <=
                    (cfg_x_error_threshold_twice < {1'b0, cfg_active_width});
                line_read_carry_high_threshold <= cfg_x_error_threshold_twice;
                line_read_step_plus_one <= SOURCE_X_WIDTH'(cfg_x_step) +
                                           SOURCE_X_WIDTH'(1);
                y_step <= cfg_y_step; y_rem <= cfg_y_rem;
                y_step_plus_one <= cfg_y_step + 11'd1;
                output_frame_completed <= 1'b0;
                if (cfg_bypass_1to1) begin
                  if ((cfg_width == 1) && s_axis_tlast) begin
                    if (cfg_height == 1) begin
                      state <= ST_WAIT_SOF;
                      output_frame_completed <= 1'b1;
                      frame_count_pending <= 1'b1;
                    end else begin
                      bypass_x_left <= 11'd1;
                      bypass_y_left <= cfg_height - 1'b1;
                      state <= ST_BYPASS;
                    end
                  end else if (s_axis_tlast || (cfg_width == 1)) begin
                    error_flags[1] <= 1'b1;
                    state <= ST_DROP;
                  end else begin
                    bypass_x_left <= cfg_width - 1'b1;
                    bypass_y_left <= cfg_height;
                    state <= ST_BYPASS;
                  end
                end else begin
                  state <= ST_WAIT_LINE;
                end
              end
            end
          end

          ST_BYPASS: begin
            if (s_axis_tvalid && s_axis_tuser) begin
              error_flags[2] <= 1'b1;
              state <= ST_WAIT_SOF;
              output_frame_completed <= 1'b0;
              bypass_x_left <= '0;
              bypass_y_left <= '0;
            end else if (bypass_handshake) begin
              if (s_axis_tlast != (bypass_x_left == 11'd1)) begin
                error_flags[1] <= 1'b1;
                state <= ST_DROP;
              end else if (s_axis_tlast) begin
                if (bypass_y_left == 11'd1) begin
                  state <= ST_WAIT_SOF;
                  output_frame_completed <= 1'b1;
                  frame_count_pending <= 1'b1;
                  bypass_x_left <= '0;
                  bypass_y_left <= '0;
                end else begin
                  bypass_y_left <= bypass_y_left - 1'b1;
                  bypass_x_left <= in_width;
                end
              end else begin
                bypass_x_left <= bypass_x_left - 1'b1;
              end
            end
          end

          ST_WAIT_LINE: begin
            if (!top_emitted && (pad_top_left != 0)) begin
              state <= ST_PAD_TOP;
              top_emitted <= 1'b1;
            end else if (selected_line_valid) begin
              output_read_bank <= selected_line_bank;
              state <= ST_EMIT_ROW;
            end else if (input_frame_done && !input_frame_active) begin
              error_flags[3] <= 1'b1;
              if (pad_bottom_left == 0) begin
                state <= ST_WAIT_SOF;
                output_frame_completed <= 1'b1;
                frame_count_pending <= 1'b1;
              end else begin
                state <= ST_PAD_BOTTOM;
              end
            end
          end

          ST_PAD_TOP: begin
            if (output_row_end && (pad_top_left <= 1))
              state <= ST_WAIT_LINE;
          end

          ST_EMIT_ROW: begin
            if (m_axis_tvalid && m_axis_tready) begin
              if (emit_x == output_x_last) begin
                if (active_y_remaining <= 11'd1) begin
                  if (pad_bottom_left == 0) begin
                    state <= ST_WAIT_SOF;
                    output_frame_completed <= 1'b1;
                    frame_count_pending <= 1'b1;
                  end else begin
                    state <= ST_PAD_BOTTOM;
                  end
                end else begin
                  state <= ST_WAIT_LINE;
                end
              end
            end
          end

          ST_PAD_BOTTOM: begin
            if (output_row_end && (pad_bottom_left <= 1)) begin
              state <= ST_WAIT_SOF;
              output_frame_completed <= 1'b1;
              frame_count_pending <= 1'b1;
            end
          end

          default: state <= ST_WAIT_SOF;
        endcase
      end
    end
  end
endmodule

