`timescale 1ns/1ps
module tb_gba_hdmi_video_timing_profiles;
  logic pixel_clk = 1'b0;
  logic resetn = 1'b0;
  logic timing_enable = 1'b1;
  logic [3:0] timing_profile = 4'd0;
  logic [11:0] held_h_count, held_v_count;

  logic ACTIVE_VIDEO;
  logic HBLANK;
  logic VBLANK;
  logic HSYNC;
  logic VSYNC;
  logic FIELD;

  integer checks = 0;
  integer h;
  integer v;
  logic expected_active;
  logic expected_hblank;
  logic expected_vblank;
  logic expected_hsync;
  logic expected_vsync;
  logic h_pulse;
  logic v_pulse;

  always #5 pixel_clk = ~pixel_clk;

  hdmi_video_timing_gen dut (
    .pixel_clk(pixel_clk), .resetn(resetn), .enable(timing_enable), .timing_profile(timing_profile),
    .ACTIVE_VIDEO(ACTIVE_VIDEO), .HBLANK(HBLANK), .VBLANK(VBLANK),
    .HSYNC(HSYNC), .VSYNC(VSYNC), .FIELD(FIELD)
  );

  task automatic check(input logic condition, input string message);
    begin
      checks = checks + 1;
      if (condition !== 1'b1)
        $fatal(1, "CHECK FAILED: %s at %0t", message, $time);
    end
  endtask

  task automatic tick(input integer count);
    integer i;
    begin
      for (i = 0; i < count; i = i + 1) begin
        @(posedge pixel_clk);
        #1;
      end
    end
  endtask

  task automatic select_profile(input logic [3:0] requested_profile);
    integer i;
    begin
      @(negedge pixel_clk);
      timing_profile = requested_profile;
      if (dut.profile_active != requested_profile) begin
        for (i = 0; i < 3; i = i + 1) begin
          @(posedge pixel_clk);
          #1;
        end
        check(dut.profile_active === requested_profile,
              "profile crosses into pixel domain after synchronizer latency");
        check(dut.h_count === 14'd0 && dut.v_count === 14'd0,
              "profile change restarts raster counters");
      end
    end
  endtask

  task automatic check_profile_frame(
    input logic [3:0] profile,
    input integer h_total,
    input integer h_active,
    input integer h_front,
    input integer h_sync_width,
    input integer v_total,
    input integer v_active,
    input integer v_front,
    input integer v_sync_width,
    input logic hsync_positive,
    input logic vsync_positive,
    input string profile_name
  );
    begin
      select_profile(profile);
      for (v = 0; v < v_total; v = v + 1) begin
        for (h = 0; h < h_total; h = h + 1) begin
          #1;
          expected_active = (h < h_active) && (v < v_active);
          expected_hblank = (h >= h_active);
          expected_vblank = (v >= v_active);
          h_pulse = (h >= (h_active + h_front)) &&
                    (h < (h_active + h_front + h_sync_width));
          v_pulse = (v >= (v_active + v_front)) &&
                    (v < (v_active + v_front + v_sync_width));
          expected_hsync = h_pulse ? hsync_positive : !hsync_positive;
          expected_vsync = v_pulse ? vsync_positive : !vsync_positive;

          if (ACTIVE_VIDEO !== expected_active)
            $fatal(1, "%s active-video mismatch at x=%0d y=%0d", profile_name, h, v);
          if (HBLANK !== expected_hblank)
            $fatal(1, "%s HBLANK mismatch at x=%0d y=%0d", profile_name, h, v);
          if (VBLANK !== expected_vblank)
            $fatal(1, "%s VBLANK mismatch at x=%0d y=%0d", profile_name, h, v);
          if (HSYNC !== expected_hsync)
            $fatal(1, "%s HSYNC mismatch at x=%0d y=%0d", profile_name, h, v);
          if (VSYNC !== expected_vsync)
            $fatal(1, "%s VSYNC mismatch at x=%0d y=%0d", profile_name, h, v);
          if (FIELD !== 1'b0)
            $fatal(1, "%s progressive FIELD is not low at x=%0d y=%0d", profile_name, h, v);
          checks = checks + 6;

          @(posedge pixel_clk);
          #1;
        end
      end
      check(dut.h_count === 14'd0 && dut.v_count === 14'd0,
            {profile_name, " frame wraps at exact H/V totals"});
    end
  endtask

  initial begin
    // Exercise production rasters against independently specified timings.
    repeat (3) @(posedge pixel_clk);
    #1;
    check(ACTIVE_VIDEO === 1'b0 && HBLANK === 1'b1 && VBLANK === 1'b1 &&
          HSYNC === 1'b1 && VSYNC === 1'b1 && FIELD === 1'b0,
          "reset drives blank safe timing outputs");
    @(negedge pixel_clk);
    resetn = 1'b1;
    select_profile(4'd3); // GBA profile 3 is 1080p60 and resets the first raster to (0,0).

    check_profile_frame(4'd0, 800, 640, 16, 96, 525, 480, 10, 2, 1'b0, 1'b0, "VGA480");

    // The upstream video-out timing enable must pause both raster counters.
    @(negedge pixel_clk);
    timing_enable = 1'b0;
    held_h_count = dut.h_count;
    held_v_count = dut.v_count;
    tick(5);
    check(dut.h_count === held_h_count && dut.v_count === held_v_count,
          "video-out timing enable pauses raster position");
    @(negedge pixel_clk);
    timing_enable = 1'b1;
    tick(1);

    // Switch mid-line. After profile synchronization, both raster counters restart at zero.
    tick(4);
    check(dut.h_count != 14'd0, "VGA raster advanced before profile switch");
    check_profile_frame(4'd1, 1650, 1280, 110, 40, 750, 720, 5, 5, 1'b1, 1'b1, "720p60");
    check_profile_frame(4'd2, 2200, 1920, 88, 44, 1125, 1080, 4, 5, 1'b1, 1'b1, "1080p30 VIC34");
    check_profile_frame(4'd3, 2200, 1920, 88, 44, 1125, 1080, 4, 5, 1'b1, 1'b1, "1080p60 VIC16");

    // Return from the 1080p60 profile to VGA and verify the raster restarts cleanly.
    check_profile_frame(4'd0, 800, 640, 16, 96, 525, 480, 10, 2, 1'b0, 1'b0,
                        "VGA recovery after 1080p60");

    $display("TEST_PASS: tb_gba_hdmi_video_timing_profiles checks=%0d", checks);
    $display("Coverage: VIC1/VIC4/VIC34/VIC16 totals, porches, active areas, sync widths/polarities,");
    $display("          exact frame wrap, reset, profile-domain synchronization, mid-frame reset,");
    $display("          VGA-to-HD/HD-to-HD transitions and VGA recovery after 1080p60.");
    $finish;
  end
endmodule
