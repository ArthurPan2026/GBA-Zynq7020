`timescale 1ns/1ps
// One-pixel-per-clock progressive timing source for CTA/VESA modes 0..3.
// timing_profile is synchronized into pixel_clk; each accepted change restarts
// the raster at coordinate (0,0) while resetn is expected to be held by the caller.
module hdmi_video_timing_gen (
  input  logic       pixel_clk,
  input  logic       resetn,
  input  logic       enable,
  input  logic [3:0] timing_profile,

  (* X_INTERFACE_INFO = "xilinx.com:interface:video_timing:2.0 video_timing ACTIVE_VIDEO" *)
  (* X_INTERFACE_MODE = "Master" *)
  output logic ACTIVE_VIDEO,
  (* X_INTERFACE_INFO = "xilinx.com:interface:video_timing:2.0 video_timing HBLANK" *)
  output logic HBLANK,
  (* X_INTERFACE_INFO = "xilinx.com:interface:video_timing:2.0 video_timing VBLANK" *)
  output logic VBLANK,
  (* X_INTERFACE_INFO = "xilinx.com:interface:video_timing:2.0 video_timing HSYNC" *)
  output logic HSYNC,
  (* X_INTERFACE_INFO = "xilinx.com:interface:video_timing:2.0 video_timing VSYNC" *)
  output logic VSYNC,
  (* X_INTERFACE_INFO = "xilinx.com:interface:video_timing:2.0 video_timing FIELD" *)
  output logic FIELD
);
  logic [3:0] profile_meta, profile_sync, profile_active;
  logic [11:0] h_count, v_count;
  evip_modes::raster_t raster;
  // Decode from the same synchronized sample that becomes profile_active.
  // Mode changes still restart both counters on that exact edge.
  always_ff @(posedge pixel_clk or negedge resetn) begin
    if (!resetn) raster <= evip_modes::timing(4'd0);
    else         raster <= evip_modes::timing(profile_sync);
  end
  wire profile_valid = |raster.ht;
  wire [11:0] h_total_cfg = raster.ht;
  wire [11:0] v_total_cfg = raster.vt;
  wire hsync_pulse = h_count >= raster.hs && h_count < raster.he;
  wire vsync_pulse = v_count >= raster.vs && v_count < raster.ve;

  always_comb begin
    ACTIVE_VIDEO = 1'b0;
    HBLANK = 1'b1;
    VBLANK = 1'b1;
    HSYNC = 1'b1;
    VSYNC = 1'b1;
    FIELD = 1'b0;

    if (resetn && profile_valid) begin
      ACTIVE_VIDEO = (h_count < raster.width) && (v_count < raster.height);
      HBLANK = (h_count >= raster.width);
      VBLANK = (v_count >= raster.height);
      HSYNC = hsync_pulse ? raster.positive : !raster.positive;
      VSYNC = vsync_pulse ? raster.positive : !raster.positive;
    end
  end

  always_ff @(posedge pixel_clk or negedge resetn) begin
    if (!resetn) begin
      profile_meta <= 2'd0;
      profile_sync <= 2'd0;
      profile_active <= 2'd0;
      h_count <= 12'd0;
      v_count <= 12'd0;
    end else begin
      profile_meta <= timing_profile;
      profile_sync <= profile_meta;

      if (profile_sync != profile_active) begin
        profile_active <= profile_sync;
        h_count <= 12'd0;
        v_count <= 12'd0;
      end else if (!profile_valid) begin
        h_count <= 12'd0;
        v_count <= 12'd0;
      end else if (enable) begin
        if (h_count == (h_total_cfg - 1'b1)) begin
          h_count <= 12'd0;
          if (v_count == (v_total_cfg - 1'b1))
            v_count <= 12'd0;
          else
            v_count <= v_count + 1'b1;
        end else begin
          h_count <= h_count + 1'b1;
        end
      end
    end
  end
endmodule
