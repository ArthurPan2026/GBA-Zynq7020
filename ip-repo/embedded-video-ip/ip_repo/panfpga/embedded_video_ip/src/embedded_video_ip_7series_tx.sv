`timescale 1ns/1ps
// 7系列HDMI发射低层：SystemVerilog TMDS 编码/串行化，并由本模块生成音频包。
module embedded_video_ip_7series_tx #(
  parameter bit ENABLE_HDMI_AUDIO = 1'b1,
  parameter bit USE_PACKET_PHASE_CREDIT = 1'b1,
  parameter integer PIXEL_CLOCK_HZ = 25_178_571,
  parameter integer AUDIO_SAMPLE_RATE_HZ = 48_000,
  parameter integer USE_RUNTIME_VIDEO_PROFILE = 0,
  parameter integer VGA_PROFILE_CLOCK_HZ = 25_178_571,
  parameter integer HD_PROFILE_CLOCK_HZ = 74_250_000,
  parameter integer H_ACTIVE_SIZE = 640,
  parameter integer HBLANK_PIXELS = 160,
  parameter integer H_TOTAL = H_ACTIVE_SIZE + HBLANK_PIXELS,
  parameter integer H_SYNC_START = 656,
  parameter bit HSYNC_ACTIVE_LEVEL = 1'b1,
  parameter integer ACR_N =
      (AUDIO_SAMPLE_RATE_HZ == 32_000) ? 4_096 :
      (AUDIO_SAMPLE_RATE_HZ == 44_100) ? 6_272 :
      (AUDIO_SAMPLE_RATE_HZ == 96_000) ? 12_288 :
      (AUDIO_SAMPLE_RATE_HZ == 192_000) ? 24_576 : 6_144,
  parameter integer OUTPUT_COLOR_MODE = 0, // Static color mode unless DYNAMIC_COLOR_MODE is set.
  parameter bit DYNAMIC_COLOR_MODE = 1'b0,
  parameter integer COLORIMETRY = 0,       // YCbCr: 0=BT.601, 1=BT.709
  parameter integer YCC_RANGE = 0,         // YCbCr: 0=limited, 1=full
  parameter integer OUTPUT_COLOR_DEPTH = 8 // Current TMDS clock profile supports 8 bpc only
) (
  input  logic        pixel_clk,
  (* CLOCK_BUFFER_TYPE="NONE" *) input logic serial_clk,
  (* CLOCK_BUFFER_TYPE="NONE" *) input logic serdes_pixel_clk,
  input  logic        audio_pcm_clk,
  input  logic        aresetn,
  input  logic        hdmi_mode_request,
  input  logic        output_color_ycbcr,
  input  logic [23:0] video_rgb,
  input  logic        video_de,
  input  logic        hsync,
  input  logic        vsync,
  input  logic [1:0]  mode_timing_profile,
  input  logic [47:0] audio_pcm_tdata,
  input  logic        audio_pcm_tvalid,
  output logic        audio_pcm_tready,
  input  logic        hdmi_audio_enable,
  input  logic        audio_mute,
  input  logic [16:0] audio_gain_q15,
  output logic        tmds_tx_clk_p,
  output logic        tmds_tx_clk_n,
  output logic [2:0]  tmds_tx_data_p,
  output logic [2:0]  tmds_tx_data_n,
  output logic        audio_underflow_event,
  output logic        audio_overflow_event,
  output wire [1:0] phy_errors
);
  localparam integer VIDEO_LOOKAHEAD_CYCLES = 10;
  localparam integer VIDEO_PIPE_STAGES = VIDEO_LOOKAHEAD_CYCLES + 1;
  localparam integer HORIZONTAL_COUNT_WIDTH = (USE_RUNTIME_VIDEO_PROFILE != 0) ? 16 : 32;
  localparam logic [9:0] TMDS_CLOCK_SYMBOL = 10'b1111100000;

  logic pixel_aresetn, audio_pcm_aresetn;
  logic [2:0] tmds_release_pipe;
  logic tmds_serializer_aresetn;
  logic de_pipe [0:VIDEO_LOOKAHEAD_CYCLES];
  logic hsync_pipe [0:VIDEO_LOOKAHEAD_CYCLES];
  logic vsync_pipe [0:VIDEO_LOOKAHEAD_CYCLES];
  logic [2:0] symbol_mode;
  logic symbol_payload_active;
  logic hdmi_mode_active;
  logic packet_start;
  logic line_prepare, packet_cancel;
  logic packet_prepare_second_window, packet_island_committed;
  logic packet_cancel_assembler, packet_cancel_link_assembler;
  logic packet_valid, packet_ready, packet_loaded, packet_active, packet_done;
  logic packet_is_avi_offer;
  logic packet_loaded_avi;
  logic packet_cancel_link;
  logic packet_cancel_sched;
  logic [23:0] packet_header;
  logic [55:0] packet_sub0, packet_sub1, packet_sub2, packet_sub3;
  logic [31:0] active_pixel_clock_hz;
  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) logic [1:0] mode_profile_meta, mode_profile_sync;
  logic [31:0] active_h_total, active_h_active_size, active_h_sync_start;
  logic active_hsync_active_level;
  logic [7:0] active_video_vic;
  logic active_profile_valid;
  logic [8:0] packet_data;
  logic [9:0] video_lane0, video_lane1, video_lane2;
  logic [9:0] tmds_lane0, tmds_lane1, tmds_lane2;
  logic [23:0] encoder_pixel_rbg;
  logic [23:0] encoder_rgb_pixel_rbg, encoder_ycbcr_pixel_rbg;
  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) logic output_color_meta, output_color_sync;
  logic underflow_pixel, overflow_audio;
  integer pipe_index;

  embedded_video_ip_reset_sync u_pixel_reset_sync (
    .clk(pixel_clk), .async_aresetn(aresetn), .sync_aresetn(pixel_aresetn)
  );
  embedded_video_ip_reset_sync u_audio_reset_sync (
    .clk(audio_pcm_clk), .async_aresetn(aresetn), .sync_aresetn(audio_pcm_aresetn)
  );

  // TMDS 编码器保留两拍像素延迟；再延迟释放串行器复位以屏蔽流水填充期间的未知值。
  always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
    if (!pixel_aresetn)
      tmds_release_pipe <= 3'b000;
    else
      tmds_release_pipe <= {tmds_release_pipe[1:0],1'b1};
  end
  always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
    if (!pixel_aresetn) begin
      output_color_meta <= 1'b0;
      output_color_sync <= 1'b0;
    end else begin
      output_color_meta <= output_color_ycbcr;
      output_color_sync <= output_color_meta;
    end
  end
  assign tmds_serializer_aresetn = pixel_aresetn && tmds_release_pipe[2];

  always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
    if (!pixel_aresetn) begin
      mode_profile_meta <= 2'd0;
      mode_profile_sync <= 2'd0;
    end else begin
      mode_profile_meta <= mode_timing_profile;
      mode_profile_sync <= mode_profile_meta;
    end
  end

  // Register the selected mode geometry after CDC synchronization so its
  // decode does not sit on the per-pixel HDMI packet and line-slot paths.
  generate
    if (USE_RUNTIME_VIDEO_PROFILE != 0) begin : g_runtime_profile_registers
      always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
        if (!pixel_aresetn) begin
          active_pixel_clock_hz <= 32'(VGA_PROFILE_CLOCK_HZ);
          active_h_total <= 32'd800;
          active_h_active_size <= 32'd640;
          active_h_sync_start <= 32'd656;
          active_hsync_active_level <= 1'b0;
          active_video_vic <= 8'd1;
          active_profile_valid <= 1'b1;
        end else begin
          case (mode_profile_sync)
            2'd0: begin
              active_pixel_clock_hz <= 32'(VGA_PROFILE_CLOCK_HZ);
              active_h_total <= 32'd800;
              active_h_active_size <= 32'd640;
              active_h_sync_start <= 32'd656;
              active_hsync_active_level <= 1'b0;
              active_video_vic <= 8'd1;
              active_profile_valid <= 1'b1;
            end
            2'd1: begin
              active_pixel_clock_hz <= 32'(HD_PROFILE_CLOCK_HZ);
              active_h_total <= 32'd1650;
              active_h_active_size <= 32'd1280;
              active_h_sync_start <= 32'd1390;
              active_hsync_active_level <= 1'b1;
              active_video_vic <= 8'd4;
              active_profile_valid <= 1'b1;
            end
            2'd2: begin
              active_pixel_clock_hz <= 32'(HD_PROFILE_CLOCK_HZ);
              active_h_total <= 32'd2200;
              active_h_active_size <= 32'd1920;
              active_h_sync_start <= 32'd2008;
              active_hsync_active_level <= 1'b1;
              active_video_vic <= 8'd34;
              active_profile_valid <= 1'b1;
            end
            2'd3: begin
              active_pixel_clock_hz <= 32'd148500000;
              active_h_total <= 32'd2200;
              active_h_active_size <= 32'd1920;
              active_h_sync_start <= 32'd2008;
              active_hsync_active_level <= 1'b1;
              active_video_vic <= 8'd16;
              active_profile_valid <= 1'b1;
            end
            default: begin
              active_pixel_clock_hz <= 32'd0;
              active_h_total <= 32'd0;
              active_h_active_size <= 32'd0;
              active_h_sync_start <= 32'd0;
              active_hsync_active_level <= 1'b0;
              active_video_vic <= 8'd0;
              active_profile_valid <= 1'b0;
            end
          endcase
        end
      end
    end else begin : g_static_profile_configuration
      always_comb begin
        active_pixel_clock_hz = 32'(PIXEL_CLOCK_HZ);
        active_h_total = 32'(H_TOTAL);
        active_h_active_size = 32'(H_ACTIVE_SIZE);
        active_h_sync_start = 32'(H_SYNC_START);
        active_hsync_active_level = HSYNC_ACTIVE_LEVEL;
        active_video_vic = 8'd1;
        active_profile_valid = 1'b1;
      end
    end
  endgenerate
  // DVI 使用全范围 RGB。量化选择与像素一起进入流水线。
  wire [7:0] rgb_quantization_vic = hdmi_mode_active ? active_video_vic : 8'd1;
  generate
    if (DYNAMIC_COLOR_MODE && (OUTPUT_COLOR_DEPTH == 8)) begin : g_runtime_color_mode
      hdmi_rgb_quantization_pipeline #(.LATENCY(VIDEO_LOOKAHEAD_CYCLES)) u_rgb_pipeline (
        .pixel_clk(pixel_clk), .resetn(pixel_aresetn),
        .video_vic(rgb_quantization_vic), .rgb_full_rbg(video_rgb),
        .rgb_default_rbg(encoder_rgb_pixel_rbg)
      );
      hdmi_rgb_to_ycbcr444_pipeline #(
        .COLORIMETRY(COLORIMETRY), .YCC_RANGE(YCC_RANGE),
        .LATENCY(VIDEO_LOOKAHEAD_CYCLES)
      ) u_ycbcr_pipeline (
        .pixel_clk(pixel_clk), .resetn(pixel_aresetn),
        .rgb_rbg(video_rgb), .ycbcr_rbg(encoder_ycbcr_pixel_rbg)
      );
      always_comb
        encoder_pixel_rbg = hdmi_mode_active && output_color_sync ? encoder_ycbcr_pixel_rbg :
                                                                    encoder_rgb_pixel_rbg;
    end else if ((OUTPUT_COLOR_DEPTH == 8) && (OUTPUT_COLOR_MODE == 0)) begin : g_rgb_8bit
      hdmi_rgb_quantization_pipeline #(.LATENCY(VIDEO_LOOKAHEAD_CYCLES)) u_color_pipeline (
        .pixel_clk(pixel_clk), .resetn(pixel_aresetn),
        .video_vic(rgb_quantization_vic), .rgb_full_rbg(video_rgb),
        .rgb_default_rbg(encoder_pixel_rbg)
      );
    end else if ((OUTPUT_COLOR_DEPTH == 8) && (OUTPUT_COLOR_MODE == 1)) begin : g_ycbcr444_8bit
      hdmi_rgb_quantization_pipeline #(.LATENCY(VIDEO_LOOKAHEAD_CYCLES)) u_dvi_rgb_pipeline (
        .pixel_clk(pixel_clk), .resetn(pixel_aresetn),
        .video_vic(8'd1), .rgb_full_rbg(video_rgb),
        .rgb_default_rbg(encoder_rgb_pixel_rbg)
      );
      hdmi_rgb_to_ycbcr444_pipeline #(
        .COLORIMETRY(COLORIMETRY), .YCC_RANGE(YCC_RANGE),
        .LATENCY(VIDEO_LOOKAHEAD_CYCLES)
      ) u_color_pipeline (
        .pixel_clk(pixel_clk), .resetn(pixel_aresetn),
        .rgb_rbg(video_rgb), .ycbcr_rbg(encoder_ycbcr_pixel_rbg)
      );
      always_comb
        encoder_pixel_rbg = hdmi_mode_active ? encoder_ycbcr_pixel_rbg : encoder_rgb_pixel_rbg;
    end else begin : g_unsupported_color_profile
      // Fail closed in hardware and stop simulation: 10-bit Deep Color needs
      // HDMI pixel-group packing and a 1.25x TMDS clock profile that this TX
      // does not implement. Never silently zero-extend 8-bit samples.
      assign encoder_pixel_rbg = 24'h000000;
      initial $fatal(1, "Only 8-bit RGB or YCbCr 4:4:4 profiles are implemented");
    end
  endgenerate

  // 延迟视频输入10个像素时钟，为首个有效像素前插入8拍前导和2拍保护带。
  always_ff @(posedge pixel_clk or negedge pixel_aresetn) begin
    if (!pixel_aresetn) begin
      for (pipe_index = 0; pipe_index < VIDEO_PIPE_STAGES; pipe_index = pipe_index + 1) begin
        de_pipe[pipe_index] <= 1'b0;
        hsync_pipe[pipe_index] <= 1'b0;
        vsync_pipe[pipe_index] <= 1'b0;
      end
    end else begin
      de_pipe[0] <= video_de;
      hsync_pipe[0] <= hsync;
      vsync_pipe[0] <= vsync;
      for (pipe_index = 1; pipe_index < VIDEO_PIPE_STAGES; pipe_index = pipe_index + 1) begin
        de_pipe[pipe_index] <= de_pipe[pipe_index-1];
        hsync_pipe[pipe_index] <= hsync_pipe[pipe_index-1];
        vsync_pipe[pipe_index] <= vsync_pipe[pipe_index-1];
      end
    end
  end

  hdmi_pcm_packet_source #(
    .ENABLE_HDMI_AUDIO(ENABLE_HDMI_AUDIO),
    .AUDIO_SAMPLE_RATE_HZ(AUDIO_SAMPLE_RATE_HZ),
    .USE_PACKET_PHASE_CREDIT(USE_PACKET_PHASE_CREDIT),
    .ACR_N(ACR_N),
    .USE_VIDEO_PROFILE_CLOCKS(USE_RUNTIME_VIDEO_PROFILE != 0),
    .VGA_PROFILE_CLOCK_HZ(VGA_PROFILE_CLOCK_HZ),
    .HD_PROFILE_CLOCK_HZ(HD_PROFILE_CLOCK_HZ),
    .DYNAMIC_AVI_COLOR_MODE(DYNAMIC_COLOR_MODE),
    .AVI_COLOR_MODE(OUTPUT_COLOR_MODE),
    .AVI_COLORIMETRY(COLORIMETRY),
    .AVI_YCC_RANGE(YCC_RANGE)
  ) u_audio_packet_source (
    .pixel_clk(pixel_clk), .audio_pcm_clk(audio_pcm_clk),
    .pixel_clock_hz(active_pixel_clock_hz), .h_total(active_h_total), .video_vic(active_video_vic),
    .output_color_ycbcr(output_color_sync),
    .pixel_aresetn(pixel_aresetn), .audio_pcm_aresetn(audio_pcm_aresetn),
    .hdmi_mode_active(hdmi_mode_active), .vsync(vsync_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .line_prepare(line_prepare),
    .second_slot_window(packet_prepare_second_window),
    .packet_island_committed(packet_island_committed),
    .packet_active(packet_active),
    .audio_pcm_tdata(audio_pcm_tdata), .audio_pcm_tvalid(audio_pcm_tvalid),
    .audio_pcm_tready(audio_pcm_tready),
    .hdmi_audio_enable(hdmi_audio_enable),
    .audio_mute(audio_mute), .audio_gain_q15(audio_gain_q15),
    .packet_ready(packet_ready), .packet_valid(packet_valid),
    .packet_is_avi_offer(packet_is_avi_offer), .packet_cancel(packet_cancel),
    .packet_cancel_link(packet_cancel_link), .packet_header(packet_header), .packet_sub0(packet_sub0), .packet_sub1(packet_sub1),
    .packet_sub2(packet_sub2), .packet_sub3(packet_sub3),
    .audio_underflow_event(underflow_pixel), .audio_overflow_event(overflow_audio)
  );

  hdmi_packet_assembler #(.STATIC_AVI_ONLY(!ENABLE_HDMI_AUDIO)) u_packet_assembler (
    .pixel_clk(pixel_clk), .resetn(pixel_aresetn),
    .packet_valid(packet_valid), .packet_ready(packet_ready),
    .packet_cancel(packet_cancel_assembler),
    .packet_cancel_link(packet_cancel_link_assembler),
    .packet_start(packet_start), .packet_loaded(packet_loaded),
    .packet_loaded_avi(packet_loaded_avi),
    .packet_header(packet_header), .packet_sub0(packet_sub0),
    .packet_sub1(packet_sub1), .packet_sub2(packet_sub2),
    .packet_sub3(packet_sub3),
    .packet_active(packet_active), .packet_data(packet_data), .packet_done(packet_done)
  );

  hdmi_line_slot_scheduler #(
    .VIDEO_LOOKAHEAD_CYCLES(VIDEO_LOOKAHEAD_CYCLES),
    .H_COUNT_WIDTH(HORIZONTAL_COUNT_WIDTH)
  ) u_line_slot_scheduler (
    .pixel_clk(pixel_clk), .aresetn(pixel_aresetn),
    .h_total(active_h_total[HORIZONTAL_COUNT_WIDTH-1:0]),
    .h_active_size(active_h_active_size[HORIZONTAL_COUNT_WIDTH-1:0]),
    .h_sync_start(active_h_sync_start[HORIZONTAL_COUNT_WIDTH-1:0]),
    .hsync_active_level(active_hsync_active_level),
    .hdmi_mode_request(hdmi_mode_request), .video_profile_valid(active_profile_valid),
    .hdmi_mode_active(hdmi_mode_active),
    .packet_active(packet_active),
    .video_de_lookahead(video_de), .video_de_delayed(de_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .hsync_delayed(hsync_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .packet_loaded(packet_loaded), .packet_offer(packet_valid), .packet_cancel(packet_cancel_sched),
    .line_prepare(line_prepare),
    .packet_prepare_second_window(packet_prepare_second_window),
    .packet_island_committed(packet_island_committed),
    .symbol_mode(symbol_mode), .symbol_payload_active(symbol_payload_active),
    .packet_start(packet_start)
  );

  // Audio disable may cancel a not-yet-started audio packet. Preserve an AVI
  // InfoFrame so its data island retains legal HDMI framing.
  assign packet_cancel_sched = packet_cancel_link |
                               (packet_cancel && !(packet_loaded_avi || packet_is_avi_offer));
  assign packet_cancel_assembler = packet_cancel && !packet_island_committed;
  assign packet_cancel_link_assembler = packet_cancel_link && !packet_island_committed;

  // RBG 顺序映射到 TMDS 通道0/1/2；YCbCr 模式下对应 Cb/Y/Cr。
  hdmi_tmds_video_encoder u_systemverilog_video_encoder (
    .pixel_clk(pixel_clk), .serial_clk(serial_clk), .aresetn(pixel_aresetn),
    .video_rgb_rbg(encoder_pixel_rbg),
    .video_de(de_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .hsync(hsync_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .vsync(vsync_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .lane0_blue_symbol(video_lane0), .lane1_green_symbol(video_lane1),
    .lane2_red_symbol(video_lane2)
  );

  hdmi_tmds_mode_mux #(.ENCODER_LATENCY(3), .USE_DIRECT_PAYLOAD_ACTIVE(1'b1)) u_hdmi_mode_mux (
    .pixel_clk(pixel_clk), .aresetn(pixel_aresetn), .symbol_mode(symbol_mode),
    .symbol_payload_active(symbol_payload_active),
    .hsync(hsync_pipe[VIDEO_LOOKAHEAD_CYCLES]),
    .vsync(vsync_pipe[VIDEO_LOOKAHEAD_CYCLES]), .packet_data(packet_data),
    .video_lane0(video_lane0), .video_lane1(video_lane1), .video_lane2(video_lane2),
    .tmds_lane0(tmds_lane0), .tmds_lane1(tmds_lane1), .tmds_lane2(tmds_lane2)
  );

  logic [29:0] phy_symbols;
  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) logic [15:0] phy_release_pipe;
  wire [2:0] phy_reset_release_delay;
  always_ff @(posedge pixel_clk or negedge tmds_serializer_aresetn) begin
    if (!tmds_serializer_aresetn) begin
      phy_symbols <= {3{10'b1101010100}};
    end else begin
      phy_symbols <= {tmds_lane2,tmds_lane1,tmds_lane0};
    end
  end
  // OSERDESE2 RST belongs to CLKDIV (serdes_pixel_clk): assert it
  // asynchronously, then release it only after the shared clock-domain shift.
  always_ff @(posedge serdes_pixel_clk or negedge tmds_serializer_aresetn) begin
    if (!tmds_serializer_aresetn)
      phy_release_pipe <= '1;
    else
      phy_release_pipe <= {phy_release_pipe[14:0],1'b0};
  end
  // Preserve guardband on the CLKDIV-to-OSERDES RST hold arc. The reset
  // assertion remains asynchronous through this monotonic combinational path;
  // release still originates only from the CLKDIV-synchronized pipe.
  (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) u_phy_reset_delay0 (
    .I0(phy_release_pipe[15]), .O(phy_reset_release_delay[0])
  );
  (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) u_phy_reset_delay1 (
    .I0(phy_reset_release_delay[0]), .O(phy_reset_release_delay[1])
  );
  (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'b10)) u_phy_reset_delay2 (
    .I0(phy_reset_release_delay[1]), .O(phy_reset_release_delay[2])
  );
  assign phy_errors = 2'b00;
  wire phy_output_reset = phy_reset_release_delay[2];
  // 时钟通道发送固定TMDS时钟图样，三个数据通道使用7-series OSERDESE2/OBUFDS。
  hdmi_7series_output_serdes #(.PARALLEL_WIDTH(10)) u_clock_serdes (
    .pixel_clk(serdes_pixel_clk), .serial_clk(serial_clk), .serial_p(tmds_tx_clk_p),
    .serial_n(tmds_tx_clk_n), .parallel_data(TMDS_CLOCK_SYMBOL), .areset(phy_output_reset)
  );
  hdmi_7series_output_serdes #(.PARALLEL_WIDTH(10)) u_data0_serdes (
    .pixel_clk(serdes_pixel_clk), .serial_clk(serial_clk), .serial_p(tmds_tx_data_p[0]),
    .serial_n(tmds_tx_data_n[0]), .parallel_data(phy_symbols[0 +: 10]), .areset(phy_output_reset)
  );
  hdmi_7series_output_serdes #(.PARALLEL_WIDTH(10)) u_data1_serdes (
    .pixel_clk(serdes_pixel_clk), .serial_clk(serial_clk), .serial_p(tmds_tx_data_p[1]),
    .serial_n(tmds_tx_data_n[1]), .parallel_data(phy_symbols[10 +: 10]), .areset(phy_output_reset)
  );
  hdmi_7series_output_serdes #(.PARALLEL_WIDTH(10)) u_data2_serdes (
    .pixel_clk(serdes_pixel_clk), .serial_clk(serial_clk), .serial_p(tmds_tx_data_p[2]),
    .serial_n(tmds_tx_data_n[2]), .parallel_data(phy_symbols[20 +: 10]), .areset(phy_output_reset)
  );

  assign audio_underflow_event = underflow_pixel;
  assign audio_overflow_event = overflow_audio;
endmodule
