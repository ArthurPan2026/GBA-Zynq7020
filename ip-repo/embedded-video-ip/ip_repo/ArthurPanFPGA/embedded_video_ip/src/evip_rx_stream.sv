`timescale 1ns/1ps
// One-beat lookahead generates EOL. Frame breaks use the transition of
// VSYNC during blanking; its polarity need not be known in advance.
module evip_rx_stream #(
 parameter YCC=1, AUDIO=1
)(
 input wire pixel_clk,link_reset,aclk,aresetn,
 input wire [29:0] words,
 output wire [23:0] video_data, output wire video_valid,video_sof,video_last,input wire video_ready,
 output wire [47:0] pcm_data,output wire pcm_valid,input wire pcm_ready,
 output wire [383:0] status,
 output wire ref_ce,ref_valid,
 input wire pcm_clk
);
 (* MAX_FANOUT=40 *) reg rst=1;
 always @(posedge pixel_clk) rst<=link_reset;
 wire de,hs,vs,hdmi,mute,pvalid;
 wire [47:0] pcm;
 wire [23:0] rgb,info;
 wire [19:0] n,cts;
 wire acr_update;
 wire [31:0] avi,packets,errors,corrected;
 wire [1:0] yq;
 evip_rx_decode #(.AUDIO(AUDIO)) decode(
  pixel_clk,rst,words[9:0],words[19:10],words[29:20],
  de,hs,vs,hdmi,mute,rgb,pcm,pvalid,n,cts,avi,packets,errors,corrected,info,yq,acr_update);
 if (AUDIO) begin : g_ref
   evip_rx_reference recovered(pixel_clk,rst,n,cts,acr_update,pcm_clk,aresetn,ref_ce,ref_valid);
 end else begin : g_no_ref
   assign ref_ce=0;
   assign ref_valid=0;
 end
 reg prev_vs,prev_de,prev_hs,first,frame_pending,stable;
 reg frame_started;
 reg [15:0] pixels,lines,width,height,period,h_total,v_total,total_lines;
 reg [31:0] frames,bad_frames;
 reg [23:0] hold_rgb;
 reg bad_line;
 wire new_frame=!de && vs!=prev_vs && lines!=0;
 wire [1:0] fmt=avi[6:5];
 wire [6:0] vic=avi[30:24];
 wire supported=fmt==0 || (YCC && fmt!=3);
 // An established HDMI link may change raster without losing the clock.
 // Only accept a changed height after a complete, consistent advertised frame.
 evip_modes::raster_t announced;
 assign announced=evip_modes::timing(evip_modes::from_vic({1'b0,vic}));
 reg [11:0] advertised_width,advertised_height;
 reg matches_width;
 always @(posedge pixel_clk) begin
   advertised_width<=announced.width;
   advertised_height<=announced.height;
   matches_width<=width=={4'b0,advertised_width};
 end
 wire confirmed_change=stable && hdmi && matches_width && lines=={4'b0,advertised_height};
 reg active;
 always @(posedge pixel_clk) begin
   prev_de<=de;prev_vs<=vs;prev_hs<=hs;hold_rgb<=rgb;first<=de&&frame_pending;
   period<=period+1;
   if(!prev_hs&&hs) begin h_total<=period+1;period<=0;total_lines<=total_lines+1;end
   if(de) begin
     frame_pending<=0;pixels<=pixels+1;
   end
   if(prev_de&&!de) begin
     width<=pixels;lines<=lines+1;pixels<=0;
     if(lines!=0 && width!=pixels) bad_line<=1;
   end
   if(new_frame) begin
     lines<=0;height<=lines;frame_pending<=1;
     frames<=frames+1;total_lines<=0;v_total<=total_lines;
     frame_started<=1;
     stable<=frame_started && !bad_line && (height==lines || confirmed_change) && lines>=240 && width>=320;
     bad_line<=0;
     // Lock may occur midway through a line. Only count VS-to-VS intervals.
     if(frame_started && bad_line) bad_frames<=bad_frames+1;
   end
   if(rst) begin
     prev_de<=0;prev_vs<=0;prev_hs<=0;frame_pending<=0;first<=0;stable<=0;
     pixels<=0;lines<=0;width<=0;height<=0;period<=0;h_total<=0;v_total<=0;
     total_lines<=0;frames<=0;bad_frames<=0;bad_line<=0;frame_started<=0;
   end
 end
 // In 4:2:2, channel 2 alternates Cb and Cr; channel 1 carries Y.
 // With the one-beat lookahead, both chroma components are available.
 reg [7:0] cb;
 reg odd;
 always @(posedge pixel_clk) begin
   if(!prev_de) odd<=0;
   else begin odd<=!odd;if(!odd) cb<=hold_rgb[23:16];end
   if(rst) odd<=0;
 end
 wire [7:0] u=fmt==1?(odd?cb:hold_rgb[23:16]):hold_rgb[15:8];
 wire [7:0] v=fmt==1?(odd?hold_rgb[23:16]:rgb[23:16]):hold_rgb[23:16];
 wire bt709=avi[15:14]==2 || (avi[15:14]==0 && width>=1280);
 wire limited=avi[19:18]==1 || (avi[19:18]==0 && vic>1);
 wire full_y=yq==1;
 function automatic [7:0] clip(input signed [20:0] value);
   clip=value<0?0:(value>65280?255:value[15:8]);
 endfunction
 function automatic [7:0] expand_rgb(input [7:0] x);
   reg [2047:0] lut;
   begin
     lut=2048'hfffffffffffffffffffffffffffffffffffffffffffefdfbfaf9f8f7f6f4f3f2f1f0efedecebeae9e8e6e5e4e3e2e1e0dedddcdbdad9d7d6d5d4d3d2d0cfcecdcccbc9c8c7c6c5c4c2c1c0bfbebdbbbab9b8b7b6b4b3b2b1b0afadacabaaa9a8a6a5a4a3a2a19f9e9d9c9b9a98979695949392908f8e8d8c8b8988878685848281807f7e7d7b7a7978777674737271706f6d6c6b6a69686665646362615f5e5d5c5b5a58575655545351504f4e4d4c4b4948474645444241403f3e3d3b3a3938373634333231302f2d2c2b2a29282625242322211f1e1d1c1b1a18171615141311100f0e0d0c0a09080706050302010000000000000000000000000000000000;
     expand_rgb=lut[8*x+:8];
   end
 endfunction
 reg [2:0] t0,t1,t2,t3,t4,tag2;
 reg [23:0] rgb0,rgb1,rgb2,rgb3,rgb4,out_rgb;
 reg [4:0] chroma;
 reg signed [9:0] du,dv,dy;
 reg signed [10:0] kr,kg1,kg2,kb,ky;
 (* use_dsp="yes" *) reg signed [20:0] p_r,p_gu,p_gv,p_b,p_y;
 reg signed [20:0] rv,gu,gv,bu,base,red,green,blue;
 reg [23:0] converted;
 always @(posedge pixel_clk) begin
   t0<={prev_de&&stable&&supported&&!mute,first,!de};
   t1<=t0;t2<=t1;t3<=t2;t4<=t3;tag2<=t4;
   chroma<={chroma[3:0],YCC&&fmt!=0};
   rgb0<=limited?{expand_rgb(hold_rgb[23:16]),expand_rgb(hold_rgb[15:8]),expand_rgb(hold_rgb[7:0])}:hold_rgb;
   rgb1<=rgb0;rgb2<=rgb1;rgb3<=rgb2;rgb4<=rgb3;
   du<=$signed({1'b0,u})-128;
   dv<=$signed({1'b0,v})-128;
   dy<=$signed({1'b0,hold_rgb[7:0]})-(full_y?0:16);
   ky<=full_y?256:298;
   kr<=bt709?(full_y?403:459):(full_y?359:409);
   kg1<=bt709?(full_y?48:55):(full_y?88:100);
   kg2<=bt709?(full_y?120:136):(full_y?183:208);
   kb<=bt709?(full_y?475:541):(full_y?454:516);
   p_y<=dy*ky;p_r<=dv*kr;p_gu<=du*kg1;p_gv<=dv*kg2;p_b<=du*kb;
   base<=p_y+128;rv<=p_r;gu<=p_gu;gv<=p_gv;bu<=p_b;
   red<=base+rv;green<=base-gu-gv;blue<=base+bu;
   converted<={clip(red),clip(blue),clip(green)};
   out_rgb<=chroma[4]?converted:rgb4;
   if(rst) begin t0<=0;t1<=0;t2<=0;t3<=0;t4<=0;tag2<=0;end
 end
 wire vf,pf;
 // Both stream outputs share a clock and must leave reset on the same edge.
 (* ASYNC_REG="TRUE" *) reg [2:0] reset_sync=7;
 always @(posedge aclk or posedge rst)
   if(rst) reset_sync<=7;else reset_sync<=reset_sync>>1;
 reg [15:0] dropped,pcm_overflows;
 always @(posedge pixel_clk) begin
   if(tag2[2]&&tag2[1]) active<=1;
   if(tag2[2] && (tag2[1]||active) && vf) begin active<=0;dropped<=dropped+1;end
   if(pvalid&&pf) pcm_overflows<=pcm_overflows+1;
   if(rst) begin active<=0;dropped<=0;pcm_overflows<=0;end
 end
 evip_rx_fifo #(.WIDTH(26),.DEPTH(2048)) video_fifo(
   pixel_clk,rst,aclk,aresetn,reset_sync[0],tag2[2]&&(tag2[1]||active),{tag2[1:0],out_rgb},vf,
   {video_sof,video_last,video_data},video_valid,video_ready);
 if(AUDIO) begin:g_audio
   // Terminate the existing asynchronous PCM FIFO in the same
   // domain as the recovered sample events, independent of video AXIS.
   (* ASYNC_REG="TRUE" *) reg [2:0] pcm_reset=7;
   always @(posedge pcm_clk or posedge rst)
     if(rst) pcm_reset<=7; else pcm_reset<=pcm_reset>>1;
   evip_rx_fifo #(.WIDTH(48),.DEPTH(512)) audio_fifo(
     pixel_clk,rst,pcm_clk,aresetn,pcm_reset[0],pvalid,pcm,pf,pcm_data,pcm_valid,pcm_ready);
 end else begin:g_silent
   assign pf=0;assign pcm_data=0;assign pcm_valid=0;
 end
 assign status={{5'd0,info,stable,hdmi,mute},bad_frames,corrected,errors,packets,
            {12'd0,cts},{12'd0,n},avi,{pcm_overflows,dropped},frames,{v_total,h_total},{height,width}};
endmodule

// A final holding register preserves TVALID and TDATA through link resets.
// 1 pixel edge per TMDS character at 8 bpc. Generate sample events, never
// a fabric clock. The downstream watchdog also runs if pixel_clk stops.
module evip_rx_reference #(
  parameter integer ACR_AGE_BITS=20,
  parameter integer GAP_BITS=14 // 81.92 us at 200 MHz, >2 periods at 32 kHz
)(
 input wire pixel_clk,rst,input wire [19:0] n,cts,input wire update,
 input wire axis_clk,axis_resetn,output reg ce,valid
);
 // Register complete ACR transactions. The protocol decoder publishes
 // N and CTS together. No comparison feeds the NCO reset on this edge.
 reg [19:0] next_step,next_cts;
 reg pending,changed;
 always @(posedge pixel_clk) begin
   pending<=update && !rst;
   if(update) begin next_step<=n; next_cts<=cts; end
 end
 reg [19:0] step;
 reg [26:0] period,phase;
 reg [ACR_AGE_BITS-1:0] age;
 reg active;
 reg toggle=0, acr_toggle=0;
 wire [27:0] sum={1'b0,phase}+{8'b0,step};
 // All supported LPCM modes have at least 128 pixel periods per sample.
 wire sane=(next_step!=0 && next_step<next_cts);
 // Use the registered previous period. A change of the nominal clock
 // profile or N starts a new epoch. Small CTS variation keeps the phase.
 wire [12:0] coarse_delta={1'b0,period[26:15]}-{1'b0,next_cts[19:8]};
 always @(posedge pixel_clk)
   changed<=!rst && pending && (step!=next_step ||
            (coarse_delta>13'd4 && coarse_delta<13'd8188));
 always @(posedge pixel_clk) begin
   if(rst) acr_toggle<=0;
   if(rst || (pending && !sane)) begin
     age<=0; active<=0; phase<=0; step<=0; period<=0;
   end else begin
     if(pending) begin
       acr_toggle<=!acr_toggle;
       step<=next_step; period<={next_cts,7'b0}; active<=1; age<=0;
     end else if(&age) active<=0;
     else age<=age+1'b1;
     // Preserve fractional phase through CTS quantization and clock drift.
     if(!active || changed) phase<=0;
     else if(sum >= {1'b0,period}) begin
       phase<=sum[26:0]-period;
       toggle<=!toggle;
     end else phase<=sum[26:0];
   end
 end

 (* ASYNC_REG="TRUE" *) reg [2:0] events;
 (* ASYNC_REG="TRUE" *) reg [1:0] live;
 reg [GAP_BITS-1:0] gap;
 (* ASYNC_REG="TRUE" *) reg [2:0] acr_events;
 reg fresh,seen;
 always @(posedge axis_clk) begin
   if(!axis_resetn) begin
     acr_events<={acr_events[1:0],acr_toggle}; fresh<=0; live<=0; events<=0; gap<=0; seen<=0; valid<=0; ce<=0;
   end else begin
     acr_events<={acr_events[1:0],acr_toggle};
     live<={live[0],active};
     events<={events[1:0],toggle};
     ce<=0;
     if(!live[1]) begin gap<=0; seen<=0; valid<=0; fresh<=0; end
     else if(!fresh) begin
       if(acr_events[2]!=acr_events[1]) fresh<=1;
       gap<=0; seen<=0; valid<=0;
     end
     else if(events[2]!=events[1]) begin
       gap<=0; seen<=1; valid<=seen; ce<=seen;
     end else if(&gap) begin fresh<=0; seen<=0; valid<=0; end
     else gap<=gap+1'b1;
   end
 end
endmodule

module evip_rx_fifo #(parameter WIDTH=26, DEPTH=2048)(
 input wire wr_clk,rst,aclk,aresetn,read_reset,push,input wire [WIDTH-1:0] din,output wire blocked,
 output reg [WIDTH-1:0] data,output reg valid,input wire ready);
 wire full,empty,wb,rb;
 wire [WIDTH-1:0] dout;
 wire take=(!valid||ready)&&!empty&&!rb&&!read_reset;
 assign blocked=full||wb;
 xpm_fifo_async #(.FIFO_WRITE_DEPTH(DEPTH),.WRITE_DATA_WIDTH(WIDTH),.READ_DATA_WIDTH(WIDTH),
    .READ_MODE("fwft"),.FIFO_READ_LATENCY(0),.FIFO_MEMORY_TYPE("block"),
    .CDC_SYNC_STAGES(3),.USE_ADV_FEATURES("0000")) fifo(
   .rst(rst),.wr_clk(wr_clk),.rd_clk(aclk),.din(din),.wr_en(push&&!blocked),.rd_en(take),
   .dout(dout),.full(full),.empty(empty),.wr_rst_busy(wb),.rd_rst_busy(rb),
   .sleep(1'b0),.injectdbiterr(1'b0),.injectsbiterr(1'b0));
 always @(posedge aclk) begin
   if(!aresetn || read_reset) valid<=0;
   else if(!valid||ready) begin valid<=take;data<=dout;end
 end
endmodule
