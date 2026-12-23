`timescale 1ns/1ps
// EmbeddedVideoIP 2.0 AXI4-Stream Video pass-through and control core.
// One 24-bit pixel is transferred per accepted beat. TUSER[0] marks SOF and
// TLAST marks EOL. Pixel component packing follows AMD UG934 RBG:
// TDATA[23:16]=R, TDATA[15:8]=B, TDATA[7:0]=G.
module embedded_video_ip_axis_core #(
  parameter int unsigned AXI_ADDR_WIDTH = 6,
  parameter int unsigned MAX_INPUT_WIDTH = 640,
  parameter int unsigned MAX_INPUT_HEIGHT = 480,
  parameter logic [8:0] OUTPUT_MODE_MASK = 9'h1ff,
  parameter bit DVI_ONLY = 1'b0,
  parameter bit MANAGED_AUDIO = 1'b0,
  parameter bit ENABLE_HDMI_AUDIO = 1'b0,
  parameter int unsigned AUDIO_SAMPLE_RATE_HZ = 48000
) (
  input  logic aclk,
  input  logic aresetn,

  input  logic [23:0] s_axis_video_tdata,
  input  logic        s_axis_video_tvalid,
  output logic        s_axis_video_tready,
  input  logic        s_axis_video_tuser,
  input  logic        s_axis_video_tlast,
  output logic [23:0] m_axis_video_tdata,
  output logic        m_axis_video_tvalid,
  input  logic        m_axis_video_tready,
  output logic        m_axis_video_tuser,
  output logic        m_axis_video_tlast,

  input  logic [AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
  input  logic s_axi_awvalid,
  output logic s_axi_awready,
  input  logic [31:0] s_axi_wdata,
  input  logic [3:0] s_axi_wstrb,
  input  logic s_axi_wvalid,
  output logic s_axi_wready,
  output logic [1:0] s_axi_bresp,
  output logic s_axi_bvalid,
  input  logic s_axi_bready,
  input  logic [AXI_ADDR_WIDTH-1:0] s_axi_araddr,
  input  logic s_axi_arvalid,
  output logic s_axi_arready,
  output logic [31:0] s_axi_rdata,
  output logic [1:0] s_axi_rresp,
  output logic s_axi_rvalid,
  input  logic s_axi_rready,

  output logic hdmi_audio_enable,
  output logic [16:0] audio_command,
  input logic [16:0] audio_engine_status,
  output logic hdmi_link_mode,
  output logic output_color_ycbcr,
  output logic audio_mute,
  output logic [16:0] audio_gain_q15,
  input  logic audio_underflow,
  input  logic audio_overflow,
  input  logic [5:0] hdmi_diag_status,
  input  logic [1:0] phy_errors,
  output logic [3:0] video_mode_request,
  output logic video_mode_commit,
  output logic video_mode_error_clear,
  input  logic [3:0] video_mode_active,
  input  logic video_mode_busy,
  input  logic video_mode_error,
  input  logic [2:0] video_mode_debug_state,
  input  logic [2:0] video_mode_failure_stage,
  output logic video_mode_config_ready,
  input  logic video_mode_vsync_level,
  output logic [31:0] frame_count,
  output logic [31:0] frame_error_flags
);
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_CONTROL = 'h00;
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_INPUT_SIZE = 'h04;
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_STATUS = 'h08;
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_FRAME_COUNT = 'h0c;
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_ERRORS = 'h10;
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_AUDIO_GAIN_Q15 = 'h14;
  localparam logic [AXI_ADDR_WIDTH-1:0] REG_AUDIO_STATUS = 'h18;

  logic [31:0] control_reg;
  logic [31:0] input_size_reg;
  logic [16:0] audio_gain_reg;
  logic audio_underflow_sticky, audio_overflow_sticky;
  logic aw_saved, w_saved;
  logic [AXI_ADDR_WIDTH-1:0] awaddr_saved;
  logic [31:0] wdata_saved;
  logic [3:0] wstrb_saved;
  logic [1:0] bresp_reg;
  logic aw_fire, w_fire, write_fire;
  logic [AXI_ADDR_WIDTH-1:0] write_addr;
  logic [31:0] write_data;
  logic [3:0] write_strb;
  logic [31:0] read_value;

  logic [11:0] pixels_in_line;
  logic [11:0] lines_in_frame;
  logic frame_active;
  logic [31:0] frame_input_size;
  logic stream_fire;
  logic [31:0] status_value;

  // Compute all allowable modes on the size write. A subsequent control
  // write only selects a bit, even if its W beat arrived before AW.
  function automatic logic [8:0] matching_modes(input logic [31:0] size);
    evip_modes::raster_t r;
    for (int i = 0; i < 9; i++) begin
      r = evip_modes::timing(i[3:0]);
      matching_modes[i] = OUTPUT_MODE_MASK[i] &&
          (r.width <= MAX_INPUT_WIDTH) && (r.height <= MAX_INPUT_HEIGHT) &&
          (size == {4'b0, r.height, 4'b0, r.width});
    end
  endfunction

  logic [8:0] size_modes;
  function automatic logic candidate_valid(
    input logic [31:0] candidate_control,
    input logic [8:0] modes
  );
    logic [3:0] mode_value;
    begin
      mode_value = candidate_control[12:9];
      candidate_valid = (mode_value < 9) && modes[mode_value] &&
                        !(DVI_ONLY && (candidate_control[3] ||
                                       candidate_control[4] ||
                                       candidate_control[5])) &&
                        !(candidate_control[5] &&
                          (!ENABLE_HDMI_AUDIO || !candidate_control[3])) &&
                        !(candidate_control[4] && !candidate_control[3]);
    end
  endfunction

  function automatic logic [31:0] merge_strb(
    input logic [31:0] old_value,
    input logic [31:0] new_value,
    input logic [3:0] strobe
  );
    logic [31:0] result;
    integer lane;
    begin
      result = old_value;
      for (lane = 0; lane < 4; lane = lane + 1)
        if (strobe[lane])
          result[lane*8 +: 8] = new_value[lane*8 +: 8];
      merge_strb = result;
    end
  endfunction

  wire [31:0] candidate_control = merge_strb(control_reg, write_data, write_strb);
  wire candidate_dimensions_valid =
      (input_size_reg[15:0] != 0) && (input_size_reg[31:16] != 0) &&
      (input_size_reg[15:0] <= MAX_INPUT_WIDTH) &&
      (input_size_reg[31:16] <= MAX_INPUT_HEIGHT);
  wire current_config_valid = candidate_dimensions_valid &&
                              candidate_valid(control_reg, size_modes);

  always_comb begin
    s_axi_awready = !aw_saved && !s_axi_bvalid;
    s_axi_wready = !w_saved && !s_axi_bvalid;
    aw_fire = s_axi_awvalid && s_axi_awready;
    w_fire = s_axi_wvalid && s_axi_wready;
    write_fire = (aw_saved || aw_fire) && (w_saved || w_fire) && !s_axi_bvalid;
    write_addr = aw_saved ? awaddr_saved : s_axi_awaddr;
    write_data = w_saved ? wdata_saved : s_axi_wdata;
    write_strb = w_saved ? wstrb_saved : s_axi_wstrb;

    s_axi_arready = !s_axi_rvalid;
    s_axi_rresp = 2'b00;
    s_axi_bresp = bresp_reg;

    video_mode_request = control_reg[12:9];
    video_mode_config_ready = current_config_valid;
    hdmi_link_mode = !DVI_ONLY && control_reg[3];
    output_color_ycbcr = !DVI_ONLY && control_reg[3] && control_reg[4];
    hdmi_audio_enable = !DVI_ONLY && ENABLE_HDMI_AUDIO &&
                        control_reg[3] && control_reg[5];
    audio_mute = control_reg[6];
    audio_gain_q15 = audio_gain_reg;

    m_axis_video_tdata = s_axis_video_tdata;
    m_axis_video_tuser = s_axis_video_tuser;
    m_axis_video_tlast = s_axis_video_tlast;
    m_axis_video_tvalid = s_axis_video_tvalid && control_reg[0] &&
                          current_config_valid;
    s_axis_video_tready = m_axis_video_tready && control_reg[0] &&
                          current_config_valid;
    stream_fire = s_axis_video_tvalid && s_axis_video_tready;

    status_value = 32'd0;
    status_value[0] = control_reg[0];
    status_value[1] = video_mode_busy;
    status_value[2] = video_mode_error;
    status_value[28:25] = video_mode_active;
    status_value[5] = current_config_valid;
    status_value[10] = DVI_ONLY;
    status_value[11] = hdmi_link_mode;
    status_value[12] = |frame_error_flags;
    status_value[18:13] = hdmi_diag_status;
    status_value[20:19] = phy_errors;
    status_value[21] = ENABLE_HDMI_AUDIO && !DVI_ONLY;
    case (AUDIO_SAMPLE_RATE_HZ)
      32000: status_value[24:22] = 3'd0;
      44100: status_value[24:22] = 3'd1;
      48000: status_value[24:22] = 3'd2;
      96000: status_value[24:22] = 3'd3;
      192000: status_value[24:22] = 3'd4;
      88200: status_value[24:22] = 3'd5;
      176400: status_value[24:22] = 3'd6;
      default: status_value[24:22] = 3'd7;
    endcase

    case (s_axi_araddr)
      'h1c: read_value = {23'd0, OUTPUT_MODE_MASK};
      'h20: read_value = {15'd0,audio_command};
      'h24: read_value = {15'd0,audio_engine_status};
      'h28: read_value = {24'h455603,7'd0,MANAGED_AUDIO};
      REG_CONTROL: read_value = control_reg;
      REG_INPUT_SIZE: read_value = input_size_reg;
      REG_STATUS: read_value = status_value;
      REG_FRAME_COUNT: read_value = frame_count;
      REG_ERRORS: read_value = frame_error_flags;
      REG_AUDIO_GAIN_Q15: read_value = {15'd0, audio_gain_reg};
      REG_AUDIO_STATUS: read_value = {
        27'd0, phy_errors, audio_overflow_sticky, audio_underflow_sticky,
        (hdmi_audio_enable && hdmi_link_mode)
      };
      default: read_value = 32'd0;
    endcase
  end

  always_ff @(posedge aclk) begin
    if (!aresetn) begin
      control_reg <= 32'd0;
      input_size_reg <= {16'd480, 16'd640};
      size_modes <= matching_modes({16'd480, 16'd640});
      audio_gain_reg <= 17'd32768;
      audio_command <= 0;
      audio_underflow_sticky <= 1'b0;
      audio_overflow_sticky <= 1'b0;
      aw_saved <= 1'b0;
      w_saved <= 1'b0;
      awaddr_saved <= '0;
      wdata_saved <= '0;
      wstrb_saved <= '0;
      bresp_reg <= 2'b00;
      s_axi_bvalid <= 1'b0;
      s_axi_rvalid <= 1'b0;
      s_axi_rdata <= 32'd0;
      video_mode_commit <= 1'b0;
      video_mode_error_clear <= 1'b0;
    end else begin
      video_mode_commit <= 1'b0;
      video_mode_error_clear <= 1'b0;

      if (s_axi_bvalid && s_axi_bready)
        s_axi_bvalid <= 1'b0;
      if (aw_fire) begin
        awaddr_saved <= s_axi_awaddr;
        aw_saved <= 1'b1;
      end
      if (w_fire) begin
        wdata_saved <= s_axi_wdata;
        wstrb_saved <= s_axi_wstrb;
        w_saved <= 1'b1;
      end
      if (write_fire) begin
        aw_saved <= 1'b0;
        w_saved <= 1'b0;
        s_axi_bvalid <= 1'b1;
        bresp_reg <= 2'b00;
        case (write_addr)
          'h20: begin
            if (!MANAGED_AUDIO || !ENABLE_HDMI_AUDIO || DVI_ONLY || write_strb!=4'hf ||
                write_data[31:17]!=0 || write_data[2:0]>4 ||
                write_data[7:6]==3 || (write_data[7:6]==2 && write_data[8]) ||
                (write_data[7:6]==1 && write_data[5:3]==7))
              bresp_reg <= 2'b10;
            else audio_command <= write_data[16:0];
          end
          REG_CONTROL: begin
            logic config_fields_changed;
            logic candidate_ok;
            config_fields_changed = (candidate_control[12:9] != control_reg[12:9]) ||
                                    (candidate_control[4:3] != control_reg[4:3]);
            candidate_ok = candidate_valid(candidate_control, size_modes);
            if ((config_fields_changed && (video_mode_busy || !candidate_control[7])) ||
                (candidate_control[7] && !candidate_ok) ||
                (candidate_control[5] &&
                 (!ENABLE_HDMI_AUDIO || !candidate_control[3] || DVI_ONLY))) begin
              bresp_reg <= 2'b10;
            end else begin
              control_reg <= candidate_control & 32'h00001e79;
              if (candidate_control[7] &&
                  ((candidate_control[12:9] != control_reg[12:9]) ||
                   video_mode_error))
                video_mode_commit <= 1'b1;
              if (write_strb[1] && write_data[8])
                video_mode_error_clear <= 1'b1;
            end
          end
          REG_INPUT_SIZE: begin
            logic [31:0] merged_size;
            merged_size = merge_strb(input_size_reg, write_data, write_strb);
            if ((merged_size[15:0] == 0) || (merged_size[31:16] == 0) ||
                (merged_size[15:0] > MAX_INPUT_WIDTH) ||
                (merged_size[31:16] > MAX_INPUT_HEIGHT)) begin
              bresp_reg <= 2'b10;
            end else begin
              input_size_reg <= merged_size;
              size_modes <= matching_modes(merged_size);
            end
          end
          REG_AUDIO_GAIN_Q15: begin
            logic [31:0] merged_gain;
            merged_gain = merge_strb({15'd0, audio_gain_reg},
                                     write_data, write_strb);
            if (merged_gain[31:17] != 0)
              bresp_reg <= 2'b10;
            else
              audio_gain_reg <= merged_gain[16:0];
          end
          default: bresp_reg <= 2'b10;
        endcase
      end

      if (s_axi_rvalid && s_axi_rready)
        s_axi_rvalid <= 1'b0;
      if (s_axi_arvalid && s_axi_arready) begin
        s_axi_rdata <= read_value;
        s_axi_rvalid <= 1'b1;
      end

      if (video_mode_error_clear) begin
        audio_underflow_sticky <= 1'b0;
        audio_overflow_sticky <= 1'b0;
      end else begin
        if (audio_underflow) audio_underflow_sticky <= 1'b1;
        if (audio_overflow) audio_overflow_sticky <= 1'b1;
      end
    end
  end

  always_ff @(posedge aclk) begin
    logic [12:0] next_line_pixels;
    if (!aresetn) begin
      pixels_in_line <= 12'd0;
      lines_in_frame <= 12'd0;
      frame_active <= 1'b0;
      frame_input_size <= 32'd0;
      frame_count <= 32'd0;
      frame_error_flags <= 32'd0;
    end else if (stream_fire) begin
      next_line_pixels = {1'b0, pixels_in_line} + 13'd1;
      if (s_axis_video_tuser) begin
        if (frame_active) begin
          if (pixels_in_line != 0)
            frame_error_flags[0] <= 1'b1;
          if (lines_in_frame != frame_input_size[31:16])
            frame_error_flags[1] <= 1'b1;
        end
        // 帧首锁存尺寸，切换分辨率后仍用旧尺寸核验上一帧。
        frame_input_size <= input_size_reg;
        frame_active <= 1'b1;
        frame_count <= frame_count + 1'b1;
        pixels_in_line <= 12'd1;
        lines_in_frame <= 12'd0;
        if (s_axis_video_tlast) begin
          if (input_size_reg[15:0] != 1)
            frame_error_flags[0] <= 1'b1;
          pixels_in_line <= 12'd0;
          lines_in_frame <= 12'd1;
        end
      end else if (!frame_active) begin
        frame_error_flags[2] <= 1'b1;
      end else if (s_axis_video_tlast) begin
        if (next_line_pixels != frame_input_size[15:0])
          frame_error_flags[0] <= 1'b1;
        pixels_in_line <= 12'd0;
        lines_in_frame <= lines_in_frame + 1'b1;
      end else if (next_line_pixels[12]) begin
        pixels_in_line <= 12'hfff;
        frame_error_flags[0] <= 1'b1;
      end else begin
        pixels_in_line <= next_line_pixels[11:0];
      end

      if (video_mode_error_clear)
        frame_error_flags <= 32'd0;
    end else if (video_mode_error_clear) begin
      frame_error_flags <= 32'd0;
    end
  end

  initial begin
    if (OUTPUT_MODE_MASK[0] !== 1'b1)
      $fatal(1, "640x480p60/VIC 1 must be included in every EmbeddedVideoIP build");
    if ((MAX_INPUT_WIDTH < 640) || (MAX_INPUT_HEIGHT < 480))
      $fatal(1, "EmbeddedVideoIP input limits must include 640x480p60");
    if (ENABLE_HDMI_AUDIO &&
        (AUDIO_SAMPLE_RATE_HZ != 32000) &&
        (AUDIO_SAMPLE_RATE_HZ != 44100) &&
        (AUDIO_SAMPLE_RATE_HZ != 48000) &&
        (AUDIO_SAMPLE_RATE_HZ != 96000) &&
        (AUDIO_SAMPLE_RATE_HZ != 88200) &&
        (AUDIO_SAMPLE_RATE_HZ != 176400) &&
        (AUDIO_SAMPLE_RATE_HZ != 192000))
      $fatal(1, "Unsupported HDMI LPCM sample rate");
  end
endmodule
