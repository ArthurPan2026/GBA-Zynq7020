`timescale 1ns/1ps
// 固定640x480时序的水平消隐调度器，活动区和垂直消隐区逐行执行。
module hdmi_line_slot_scheduler #(
  parameter integer VIDEO_LOOKAHEAD_CYCLES = 10,
  parameter integer H_COUNT_WIDTH = 32
) (
  input  logic        pixel_clk,
  input  logic        aresetn,
  input  logic [H_COUNT_WIDTH-1:0] h_total,
  input  logic [H_COUNT_WIDTH-1:0] h_active_size,
  input  logic [H_COUNT_WIDTH-1:0] h_sync_start,
  input  logic        hsync_active_level,
  input  logic       hdmi_mode_request,
  input  logic       video_profile_valid,
  output logic       hdmi_mode_active,
  input  logic       packet_active,
  input  logic       video_de_lookahead,
  input  logic       video_de_delayed,
  input  logic       hsync_delayed,
  input  logic       packet_loaded,
  input  logic       packet_offer,
  input  logic       packet_cancel,
  output logic       line_prepare,
  output logic       packet_prepare_second_window,
  output logic       packet_island_committed,
  output logic [2:0] symbol_mode,
  output logic       packet_start
);
  localparam logic [2:0] MODE_CONTROL         = 3'd0;
  localparam logic [2:0] MODE_VIDEO           = 3'd1;
  localparam logic [2:0] MODE_VIDEO_PREAMBLE  = 3'd2;
  localparam logic [2:0] MODE_DATA_PREAMBLE   = 3'd3;
  localparam logic [2:0] MODE_VIDEO_GUARD     = 3'd4;
  localparam logic [2:0] MODE_DATA_GUARD      = 3'd5;
  localparam logic [2:0] MODE_DATA_PAYLOAD    = 3'd6;
  localparam integer PREAMBLE_CYCLES = 8;
  localparam integer GUARD_CYCLES = 2;
  localparam integer PACKET_CYCLES = 32;
  localparam integer DATA_ISLAND_CYCLES = PREAMBLE_CYCLES + GUARD_CYCLES +
                                           PACKET_CYCLES + GUARD_CYCLES;
  // This VIC 1 profile leaves control symbols between islands and video periods;
  // the line-slot bench checks the HDMI 1.4b 32-character extended-control minimum.
  localparam integer CONTROL_BEFORE_ISLAND = 12;
  localparam logic [H_COUNT_WIDTH-1:0] H_COUNT_ONE = H_COUNT_WIDTH'(1);
  localparam logic [H_COUNT_WIDTH-1:0] H_COUNT_TWENTY = H_COUNT_WIDTH'(20);
  localparam logic [H_COUNT_WIDTH-1:0] H_COUNT_TWENTY_ONE = H_COUNT_WIDTH'(21);
  localparam logic [H_COUNT_WIDTH-1:0] H_COUNT_PHASE_START_OFFSET =
      H_COUNT_WIDTH'(CONTROL_BEFORE_ISLAND - 1);
  localparam logic [6:0] PHASE_LAST = 7'd99;
  localparam logic [6:0] FIRST_ISLAND_LAST = 7'd43;
  localparam logic [6:0] SECOND_ISLAND_START = 7'd56;
  localparam logic [6:0] SECOND_PREPARE_START = 7'd44;
  localparam logic [6:0] SECOND_PREPARE_LAST = 7'd54;
  logic [H_COUNT_WIDTH-1:0] prepare_x;
  logic [H_COUNT_WIDTH-1:0] prepare_x_previous;
  logic line_prepare_q;
  logic timing_locked;
  logic [H_COUNT_WIDTH-1:0] x_count;
  logic [H_COUNT_WIDTH-1:0] phase_start_x;
  logic [H_COUNT_WIDTH-1:0] profile_h_total_q;
  logic [H_COUNT_WIDTH-1:0] profile_h_total_last_q;
  logic [H_COUNT_WIDTH-1:0] profile_h_active_size_q;
  logic [H_COUNT_WIDTH-1:0] profile_h_sync_start_q;
  logic profile_hsync_active_level_q;
  logic profile_geometry_changed;
  logic line_wrap;
  logic phase_active;
  logic [6:0] phase_count;
  logic lookahead_de_q;
  logic [3:0] video_preamble_count;
  logic island_available;
  logic first_island_committed;
  logic second_island_committed;
  logic first_island_active;
  logic second_island_active;
  logic hsync_active;
  logic hsync_active_q;
  logic hsync_active_rise;
  logic lookahead_de_rise;
  (* ASYNC_REG = "TRUE" *) logic hdmi_mode_meta, hdmi_mode_sync;

  always_comb begin
    profile_geometry_changed =
        (h_total != profile_h_total_q) ||
        (h_active_size != profile_h_active_size_q) ||
        (h_sync_start != profile_h_sync_start_q) ||
        (hsync_active_level != profile_hsync_active_level_q);
    line_wrap = (h_total == '0) || (x_count >= profile_h_total_last_q);
  end

  // Cache profile geometry and predecode h_sync_start + 11 outside the
  // per-pixel symbol-selection cone.
  always_ff @(posedge pixel_clk or negedge aresetn) begin
    if (!aresetn) begin
      profile_h_total_q <= '0;
      profile_h_total_last_q <= '0;
      profile_h_active_size_q <= '0;
      profile_h_sync_start_q <= '0;
      profile_hsync_active_level_q <= 1'b0;
      phase_start_x <= '0;
    end else begin
      profile_h_total_q <= h_total;
      profile_h_active_size_q <= h_active_size;
      profile_h_sync_start_q <= h_sync_start;
      profile_hsync_active_level_q <= hsync_active_level;
      if (profile_geometry_changed) begin
        profile_h_total_last_q <= (h_total == '0) ? '0 : h_total - H_COUNT_ONE;
        phase_start_x <= h_sync_start + H_COUNT_PHASE_START_OFFSET;
      end
    end
  end

  // The profile width is stable while video reset is held. Register its
  // horizontal prepare coordinate so the live line-slot path avoids a
  // profile-width subtract before the packet scheduler.
  always_ff @(posedge pixel_clk or negedge aresetn) begin
    if (!aresetn) begin
      prepare_x <= '0;
      prepare_x_previous <= '0;
    end else begin
      if (h_active_size >= H_COUNT_TWENTY)
        prepare_x <= h_active_size - H_COUNT_TWENTY;
      else
        prepare_x <= '0;
      if (h_active_size >= H_COUNT_TWENTY_ONE)
        prepare_x_previous <= h_active_size - H_COUNT_TWENTY_ONE;
      else
        prepare_x_previous <= '0;
    end
  end

  assign hsync_active = (hsync_delayed == hsync_active_level);
  assign hsync_active_rise = hsync_active && !hsync_active_q;
  assign lookahead_de_rise = video_de_lookahead && !lookahead_de_q;
  assign island_available = hdmi_mode_active && !packet_cancel &&
                            (packet_loaded || packet_offer);
  // Compare one pixel ahead and register the line token at its original
  // coordinate. Packet preparation starts from a local FF instead of
  // traversing the live counter equality into ACR and payload selection.
  always_ff @(posedge pixel_clk or negedge aresetn) begin
    if (!aresetn) begin
      line_prepare_q <= 1'b0;
    end else if ((h_total == '0) || profile_geometry_changed) begin
      line_prepare_q <= 1'b0;
    end else if (prepare_x == '0) begin
      line_prepare_q <= (timing_locked && line_wrap) ||
                        (hsync_active_rise && (h_sync_start == '0));
    end else begin
      line_prepare_q <= timing_locked && !hsync_active_rise &&
                        (x_count == prepare_x_previous);
    end
  end
  assign line_prepare = line_prepare_q;
  assign packet_prepare_second_window = phase_active &&
      (phase_count >= SECOND_PREPARE_START) &&
      (phase_count <= SECOND_PREPARE_LAST);
  assign packet_island_committed = first_island_committed ||
      second_island_committed ||
      (phase_active && ((phase_count == 7'd0) ||
                        (phase_count == SECOND_ISLAND_START)) &&
       hdmi_mode_active && !packet_cancel && (packet_loaded || packet_offer));
  assign first_island_active = first_island_committed ||
      (phase_active && (phase_count == 7'd0) && island_available);
  assign second_island_active = second_island_committed ||
      (phase_active && (phase_count == SECOND_ISLAND_START) && island_available);

  // HSync每行同步一次计数器；同一行既能处理活动区，也能处理VBlank。
  always_ff @(posedge pixel_clk or negedge aresetn) begin
    if (!aresetn) begin
      hsync_active_q <= 1'b0;
      hdmi_mode_meta <= 1'b0;
      hdmi_mode_sync <= 1'b0;
      hdmi_mode_active <= 1'b0; // DVI-safe until the consumer confirms an HDMI VSDB.
      timing_locked <= 1'b0;
      x_count <= '0;
      lookahead_de_q <= 1'b0;
      video_preamble_count <= 4'd0;
    end else begin
      hsync_active_q <= hsync_active;
      hdmi_mode_meta <= hdmi_mode_request;
      hdmi_mode_sync <= hdmi_mode_meta;
      lookahead_de_q <= video_de_lookahead;

      // DVI-safe reset mode persists through the first active line. The delayed
      // HSync edge is inside horizontal blanking; switch there only with no packet
      // in flight so the next active line uses one complete framing mode.
      if (hsync_active_rise && !packet_active && !packet_loaded)
        hdmi_mode_active <= hdmi_mode_sync && video_profile_valid;

      if (hsync_active_rise) begin
        x_count <= h_sync_start;
        timing_locked <= 1'b1;
      end else if (line_wrap) begin
        x_count <= '0;
      end else begin
        x_count <= x_count + 1'b1;
      end

      if (lookahead_de_rise)
        video_preamble_count <= 4'd1;
      else if (video_preamble_count != 4'd0 &&
               video_preamble_count < VIDEO_LOOKAHEAD_CYCLES)
        video_preamble_count <= video_preamble_count + 1'b1;
      else
        video_preamble_count <= 4'd0;
    end
  end

  // The 44-cycle phase window runs from the line coordinate alone. Packet
  // availability and cancellation gate symbol emission, never phase timing.
  always_ff @(posedge pixel_clk or negedge aresetn) begin
    if (!aresetn) begin
      phase_active <= 1'b0;
      phase_count <= 7'd0;
    end else if (profile_geometry_changed || line_wrap ||
                 hsync_active_rise || (h_total == '0)) begin
      phase_active <= 1'b0;
      phase_count <= 7'd0;
    end else if (!phase_active) begin
      if (timing_locked && (x_count == phase_start_x)) begin
        phase_active <= 1'b1;
        phase_count <= 7'd0;
      end
    end else if (phase_count == PHASE_LAST) begin
      phase_active <= 1'b0;
      phase_count <= 7'd0;
    end else begin
      phase_count <= phase_count + 1'b1;
    end
  end

  // Once a packet has entered its preamble, preserve the full 44-character
  // island even when packet storage is released after payload character 31.
  always_ff @(posedge pixel_clk or negedge aresetn) begin
    if (!aresetn) begin
      first_island_committed <= 1'b0;
      second_island_committed <= 1'b0;
    end else if (profile_geometry_changed || line_wrap ||
                 hsync_active_rise || (h_total == '0)) begin
      first_island_committed <= 1'b0;
      second_island_committed <= 1'b0;
    end else begin
      if (phase_active && (phase_count == 7'd0))
        first_island_committed <= hdmi_mode_active && !packet_cancel &&
                                  (packet_loaded || packet_offer);
      else if (phase_active && (phase_count == FIRST_ISLAND_LAST))
        first_island_committed <= 1'b0;

      if (phase_active && (phase_count == SECOND_ISLAND_START))
        second_island_committed <= hdmi_mode_active && !packet_cancel &&
                                   (packet_loaded || packet_offer);
      else if (phase_active && (phase_count == PHASE_LAST))
        second_island_committed <= 1'b0;
    end
  end

  always_comb begin
    symbol_mode = MODE_CONTROL;
    packet_start = 1'b0;

    if (!hdmi_mode_active) begin
      // DVI 1.0 compatibility: active video and control periods only.
      if (video_de_delayed)
        symbol_mode = MODE_VIDEO;
    end else begin
      // Preserve video preamble, guard, and DE priority over data islands.
      if (video_preamble_count >= 4'd1 &&
          video_preamble_count <= PREAMBLE_CYCLES) begin
        symbol_mode = MODE_VIDEO_PREAMBLE;
      end else if (video_preamble_count > PREAMBLE_CYCLES &&
                   video_preamble_count <= VIDEO_LOOKAHEAD_CYCLES) begin
        symbol_mode = MODE_VIDEO_GUARD;
      end else if (video_de_delayed) begin
        symbol_mode = MODE_VIDEO;
      end else if (timing_locked && phase_active) begin
        if ((phase_count <= FIRST_ISLAND_LAST) && first_island_active) begin
          if (phase_count < PREAMBLE_CYCLES)
            symbol_mode = MODE_DATA_PREAMBLE;
          else if (phase_count < PREAMBLE_CYCLES + GUARD_CYCLES ||
                   phase_count >= PREAMBLE_CYCLES + GUARD_CYCLES + PACKET_CYCLES)
            symbol_mode = MODE_DATA_GUARD;
          else
            symbol_mode = MODE_DATA_PAYLOAD;

          if ((phase_count == 7'd9) && packet_loaded &&
              (!packet_cancel || first_island_committed))
            packet_start = 1'b1;
        end else if ((phase_count >= SECOND_ISLAND_START) &&
                     second_island_active) begin
          if (phase_count < SECOND_ISLAND_START + PREAMBLE_CYCLES)
            symbol_mode = MODE_DATA_PREAMBLE;
          else if (phase_count < SECOND_ISLAND_START + PREAMBLE_CYCLES + GUARD_CYCLES ||
                   phase_count >= SECOND_ISLAND_START + PREAMBLE_CYCLES +
                                  GUARD_CYCLES + PACKET_CYCLES)
            symbol_mode = MODE_DATA_GUARD;
          else
            symbol_mode = MODE_DATA_PAYLOAD;

          if ((phase_count == SECOND_ISLAND_START + 7'd9) &&
              packet_loaded && (!packet_cancel || second_island_committed))
            packet_start = 1'b1;
        end
      end
    end
  end

  initial begin
    if (VIDEO_LOOKAHEAD_CYCLES != PREAMBLE_CYCLES + GUARD_CYCLES)
      $error("VIDEO_LOOKAHEAD_CYCLES must equal the 8-cycle preamble plus 2-cycle guard");
  end
endmodule
