`timescale 1ns/1ps
module tb_hdmi_480p_cts_island_guard;
  localparam logic [2:0] MODE_CONTROL=3'd0, MODE_DATA_PREAMBLE=3'd3,
                         MODE_DATA_GUARD=3'd5, MODE_DATA_PAYLOAD=3'd6;
  logic clk=0, resetn=0, packet_valid=0, sent=0;
  logic [10:0] de_pipe=0, hs_pipe=0, vs_pipe=0;
  integer cycles=0, packet_starts=0, islands=0, preambles=0, guards=0, payloads=0;
  integer framing_errors=0, symbol_errors=0, d3_errors=0;
  logic in_island=0;
  logic [3:0] decoded0;
  wire active_raw, hblank, vblank, hsync_raw, vsync_raw, field;
  wire [2:0] symbol_mode;
  wire hdmi_active, line_prepare, packet_start;
  wire packet_ready, packet_loaded, packet_loaded_avi, packet_active, packet_done;
  wire [8:0] packet_data;
  wire [9:0] lane0_video, lane1_video, lane2_video, lane0, lane1, lane2;
  wire [23:0] src_header=24'h000001;
  wire [55:0] src_sub=56'h0018005b620000;
  always #19.858 clk=~clk;

  hdmi_video_timing_gen timing (
    .pixel_clk(clk), .resetn(resetn), .enable(1'b1), .timing_profile(2'd0),
    .ACTIVE_VIDEO(active_raw), .HBLANK(hblank), .VBLANK(vblank),
    .HSYNC(hsync_raw), .VSYNC(vsync_raw), .FIELD(field)
  );

  always_ff @(posedge clk or negedge resetn) begin
    if(!resetn) begin de_pipe<='0; hs_pipe<='0; vs_pipe<='0; end
    else begin
      de_pipe[0]<=active_raw; hs_pipe[0]<=hsync_raw; vs_pipe[0]<=vsync_raw;
      for(integer k=1;k<11;k=k+1) begin
        de_pipe[k]<=de_pipe[k-1]; hs_pipe[k]<=hs_pipe[k-1]; vs_pipe[k]<=vs_pipe[k-1];
      end
    end
  end

  hdmi_line_slot_scheduler #(.VIDEO_LOOKAHEAD_CYCLES(10),.H_COUNT_WIDTH(32)) sched (
    .pixel_clk(clk),.aresetn(resetn),.h_total(32'd800),.h_active_size(32'd640),
    .h_sync_start(32'd656),.hsync_active_level(1'b0),
    .hdmi_mode_request(1'b1),.video_profile_valid(1'b1),.hdmi_mode_active(hdmi_active),
    .packet_active(packet_active),.video_de_lookahead(active_raw),
    .video_de_delayed(de_pipe[10]),.hsync_delayed(hs_pipe[10]),
    .packet_loaded(packet_loaded),.packet_offer(packet_valid),.packet_cancel(1'b0),
    .line_prepare(line_prepare),.symbol_mode(symbol_mode),.packet_start(packet_start)
  );

  hdmi_packet_assembler assembler (
    .pixel_clk(clk),.resetn(resetn),.packet_valid(packet_valid),.packet_ready(packet_ready),
    .packet_cancel(1'b0),.packet_cancel_link(1'b0),.packet_start(packet_start),
    .packet_loaded(packet_loaded),.packet_loaded_avi(packet_loaded_avi),
    .packet_header(src_header),.packet_sub0(src_sub),.packet_sub1(src_sub),
    .packet_sub2(src_sub),.packet_sub3(src_sub),.packet_active(packet_active),
    .packet_data(packet_data),.packet_done(packet_done)
  );

  always_ff @(posedge clk or negedge resetn) begin
    if(!resetn) begin packet_valid<=0; sent<=0; end
    else if(!sent && packet_ready && hdmi_active) begin packet_valid<=1; sent<=1; end
    else if(packet_valid && packet_ready) packet_valid<=0;
  end

  hdmi_tmds_video_encoder video_encoder (
    .pixel_clk(clk),.serial_clk(clk),.aresetn(resetn),.video_rgb_rbg(24'h000000),
    .video_de(de_pipe[10]),.hsync(hs_pipe[10]),.vsync(vs_pipe[10]),
    .lane0_blue_symbol(lane0_video),.lane1_green_symbol(lane1_video),
    .lane2_red_symbol(lane2_video)
  );

  hdmi_tmds_mode_mux #(.ENCODER_LATENCY(3)) mux (
    .pixel_clk(clk),.aresetn(resetn),.symbol_mode(symbol_mode),
    .hsync(hs_pipe[10]),.vsync(vs_pipe[10]),.packet_data(packet_data),
    .video_lane0(lane0_video),.video_lane1(lane1_video),.video_lane2(lane2_video),
    .tmds_lane0(lane0),.tmds_lane1(lane1),.tmds_lane2(lane2)
  );

  function automatic logic [3:0] terc4_nibble(input logic [9:0] symbol);
    case(symbol)
      10'b1010011100: terc4_nibble=4'h0;
      10'b1001100011: terc4_nibble=4'h1;
      10'b1011100100: terc4_nibble=4'h2;
      10'b1011100010: terc4_nibble=4'h3;
      10'b0101110001: terc4_nibble=4'h4;
      10'b0100011110: terc4_nibble=4'h5;
      10'b0110001110: terc4_nibble=4'h6;
      10'b0100111100: terc4_nibble=4'h7;
      10'b1011001100: terc4_nibble=4'h8;
      10'b0100111001: terc4_nibble=4'h9;
      10'b0110011100: terc4_nibble=4'hA;
      10'b1011000110: terc4_nibble=4'hB;
      10'b1010001110: terc4_nibble=4'hC;
      10'b1001110001: terc4_nibble=4'hD;
      10'b0101100011: terc4_nibble=4'hE;
      10'b1011000011: terc4_nibble=4'hF;
      default: terc4_nibble=4'hx;
    endcase
  endfunction

  always @(negedge clk) begin
    if(resetn) begin
      cycles=cycles+1;
      if(packet_start) packet_starts=packet_starts+1;
      case(mux.mode_pipe[2])
        MODE_DATA_PREAMBLE: begin
          if(!in_island) begin in_island=1; preambles=0; guards=0; payloads=0; end
          preambles=preambles+1;
        end
        MODE_DATA_GUARD: begin
          if(in_island) guards=guards+1;
          decoded0=terc4_nibble(lane0);
          if(lane1!==10'b0100110011 || lane2!==10'b0100110011 ||
             decoded0===4'hx || decoded0[3:2]!==2'b11)
            symbol_errors=symbol_errors+1;
        end
        MODE_DATA_PAYLOAD: begin
          if(in_island) begin
            decoded0=terc4_nibble(lane0);
            if(payloads==0 && decoded0[3]!==1'b0) d3_errors=d3_errors+1;
            if(payloads>0 && decoded0[3]!==1'b1) d3_errors=d3_errors+1;
            if(decoded0===4'hx || terc4_nibble(lane1)===4'hx || terc4_nibble(lane2)===4'hx)
              symbol_errors=symbol_errors+1;
            payloads=payloads+1;
          end
        end
        default: begin
          if(in_island) begin
            islands=islands+1;
            if(preambles!=8 || guards!=4 || payloads!=32)
              framing_errors=framing_errors+1;
            in_island=0;
          end
        end
      endcase
    end
  end

  initial begin
    repeat(20) @(negedge clk); resetn=1;
    repeat(1_000_000) @(posedge clk);
    $display("CTS_RESULT cycles=%0d hdmi_active=%b starts=%0d islands=%0d pre=%0d guard=%0d payload=%0d framing_errors=%0d d3_errors=%0d symbol_errors=%0d",
      cycles,hdmi_active,packet_starts,islands,preambles,guards,payloads,framing_errors,d3_errors,symbol_errors);
    if(packet_starts==0 || islands==0) $fatal(1,"CTS test never transmitted a Data Island");
    if(framing_errors!=0) $fatal(1,"CTS 7-17 island framing is noncompliant");
    if(d3_errors!=0) $fatal(1,"CTS 7-17 channel-0 D3 payload sequence is noncompliant");
    if(symbol_errors!=0) $fatal(1,"CTS legal TERC4/Data Island Guard symbol check failed");
    $display("PASS CTS 7-17 480p60 Data Island framing and channel-0 TERC4 rules");
    $finish;
  end
endmodule