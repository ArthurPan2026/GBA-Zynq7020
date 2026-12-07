// Project-owned video composition; retain the packaged AXI4S-to-video IP.
module embedded_video_ip_video_out_wrapper (
 input wire aclk,aresetn,hdmi_ref_clk,
 input wire [1:0] clock_mode, input wire pixel_reset_hold,
 input wire [1:0] timing_profile,
 input wire [23:0] s_axis_video_tdata, input wire s_axis_video_tvalid,
 input wire s_axis_video_tuser,s_axis_video_tlast, output wire s_axis_video_tready,
 output wire [23:0] video_rgb, output wire video_de,video_hsync,video_vsync,video_vsync_raw,
 output wire pixel_clk,serial_monitor_clk,pixel_aresetn,
 (* CLOCK_BUFFER_TYPE="NONE" *) output wire serial_clk,
 (* CLOCK_BUFFER_TYPE="NONE" *) output wire serdes_pixel_clk,
 output wire hdmi_mmcm_locked,pixel_reset_ext_asserted,output wire [1:0] locked_profiles
);
 wire active,field_id,hblank,hsync,vblank,vsync;
 reg [25:0] stream0, stream1;
 wire [25:0] stream0_hold_stage0, stream0_hold_stage1;
 wire [25:0] stream1_hold_stage0, stream1_hold_stage1;
 reg [1:0] stream_count;
 genvar stream_hold_bit;
 generate
  for (stream_hold_bit=0; stream_hold_bit<26; stream_hold_bit=stream_hold_bit+1) begin: g_stream0_hold_delay
   // Preserve a small min-delay guard on the AXI video FIFO write-data bus.
   // This path was the routed WHS limiter: stream0_reg directly drove the
   // XPM FIFO BRAM data pins with only a short net and no logic delay.
   (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) hold_delay_stage0 (
    .I0(stream0[stream_hold_bit]), .O(stream0_hold_stage0[stream_hold_bit])
   );
   (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) hold_delay_stage1 (
    .I0(stream0_hold_stage0[stream_hold_bit]), .O(stream0_hold_stage1[stream_hold_bit])
   );
   // The two-entry skid queue has the same short same-clock path when stream1
   // shifts into stream0. Keep equivalent hold margin on that whole bus too.
   (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) shift_delay_stage0 (
    .I0(stream1[stream_hold_bit]), .O(stream1_hold_stage0[stream_hold_bit])
   );
   (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) shift_delay_stage1 (
    .I0(stream1_hold_stage0[stream_hold_bit]), .O(stream1_hold_stage1[stream_hold_bit])
   );
  end
 endgenerate
 wire sink_ready;
 reg pixel_resetn_request;
 wire stream_push = s_axis_video_tvalid && s_axis_video_tready;
 wire stream_pop = (stream_count != 0) && sink_ready;
 assign s_axis_video_tready = (stream_count != 2) && !pixel_reset_hold;

 // Register the control-domain reset request before it reaches the
 // asynchronous pixel reset synchronizer. The request remains asserted for
 // global reset, mode reset hold, and an unlocked serializer MMCM.
 always @(posedge aclk or negedge aresetn) begin
  if (!aresetn)
   pixel_resetn_request <= 1'b0;
  else
   pixel_resetn_request <= !pixel_reset_hold && hdmi_mmcm_locked;
 end
 always @(posedge aclk) begin
  if (!aresetn || pixel_reset_hold) begin
   stream_count <= 0;
   stream0 <= 0;
   stream1 <= 0;
  end else begin
   case ({stream_push,stream_pop})
    2'b10: stream_count <= stream_count + 1'b1;
    2'b01: stream_count <= stream_count - 1'b1;
    default: begin end
   endcase
   if (stream_pop) stream0 <= stream1_hold_stage1;
   if (stream_push) begin
    if (stream_count == 0 || (stream_count == 1 && stream_pop))
     stream0 <= {s_axis_video_tuser,s_axis_video_tlast,s_axis_video_tdata};
    else stream1 <= {s_axis_video_tuser,s_axis_video_tlast,s_axis_video_tdata};
   end
  end
 end
 hdmi_four_mode_clocks clocks(.ctrl_clk(aclk),.resetn(aresetn),.ref_clk(hdmi_ref_clk),
  .mode(clock_mode),.pixel_clk(pixel_clk),.serial_clk(serial_clk),
  .serdes_pixel_clk(serdes_pixel_clk),.serial_monitor_clk(serial_monitor_clk),.locked(hdmi_mmcm_locked));
 assign locked_profiles={2{hdmi_mmcm_locked}};
 assign pixel_reset_ext_asserted=!pixel_resetn_request;
 embedded_video_ip_reset_sync pixel_reset(.clk(pixel_clk),
  .async_aresetn(pixel_resetn_request),.sync_aresetn(pixel_aresetn));
 hdmi_video_timing_gen timing_gen(.pixel_clk(pixel_clk),.resetn(pixel_aresetn),
  .enable(1'b1),.timing_profile(timing_profile),.ACTIVE_VIDEO(active),
  .FIELD(field_id),.HBLANK(hblank),.HSYNC(hsync),.VBLANK(vblank),.VSYNC(vsync));
 // Launch both control-domain VSYNC synchronizers from a pixel-domain flop.
 // The formatter retains the original raster timing.
 reg vsync_status;
 always @(posedge pixel_clk or negedge pixel_aresetn) begin
  if (!pixel_aresetn)
   vsync_status <= 1'b0;
  else
   vsync_status <= vsync;
 end
 assign video_vsync_raw=vsync_status;
 embedded_video_ip_video_out_video_out_0 video_out (
  .aclk(aclk),.aclken(!pixel_reset_hold),.aresetn(aresetn),.fid(1'b0),
  .s_axis_video_tdata(stream0_hold_stage1[23:0]),.s_axis_video_tlast(stream0_hold_stage1[24]),
  .s_axis_video_tready(sink_ready),.s_axis_video_tuser(stream0_hold_stage1[25]),
  .s_axis_video_tvalid(stream_count != 0),.vid_active_video(video_de),
  .vid_data(video_rgb),.vid_hsync(video_hsync),.vid_vsync(video_vsync),
  .vid_io_out_ce(1'b1),.vid_io_out_clk(pixel_clk),.vid_io_out_reset(!pixel_aresetn),
  .vtg_active_video(active),.vtg_field_id(field_id),.vtg_hblank(hblank),
  .vtg_hsync(hsync),.vtg_vblank(vblank),.vtg_vsync(vsync));
endmodule
