`timescale 1ns/1ps
module tb_gba_hdmi_480p_audio_tone;
localparam integer PCLK=25_169_492, HT=800;
integer run_cycles=5300000, cycles=0, lp=0, lines=0, phase=0, tidx=0;
integer gen=0, accepted=0, dropped=0, frames=0, packets=0, acrs=0, underflows=0, deferred=0, maxgap=0, lastpacket=-1;
integer n,i,gap;
logic clk=0,rstn=0,aen=0,ten=0,line_prepare=0,vsync=0;
logic [47:0] pcm=0; logic pvalid=0;
wire pready,pvalid_out,pcancel,pclink,underflow,overflow;
wire [23:0] header; wire [55:0] s0,s1,s2,s3;
always #19.865 clk=~clk;
function automatic logic signed [23:0] tone(input integer idx);
real a,v; begin a=6.283185307179586*(idx%48)/48.0; v=4000000.0*$sin(a); tone=$rtoi(v); end
endfunction
hdmi_pcm_packet_source #(.AUDIO_SAMPLE_RATE_HZ(48000),.FIFO_ADDR_WIDTH(4),.ACR_N(6144),
.USE_VIDEO_PROFILE_CLOCKS(1'b1),.USE_PACKET_PHASE_CREDIT(1'b1),.VGA_PROFILE_CLOCK_HZ(PCLK)) dut(
// Model immediate acceptance and two additional VGA packet opportunities.
.packet_island_committed(pvalid_out),.output_color_ycbcr(1'b0),.second_slot_window(lp==49 || lp==97),
.pixel_clk(clk),.audio_pcm_clk(clk),.pixel_clock_hz(32'(PCLK)),.h_total(32'(HT)),.video_vic(8'd1),
.pixel_aresetn(rstn),.audio_pcm_aresetn(rstn),.hdmi_mode_active(1'b1),.vsync(vsync),
.line_prepare(line_prepare),.packet_active(1'b0),.audio_pcm_tdata(pcm),.audio_pcm_tvalid(pvalid),
.audio_pcm_tready(pready),.hdmi_audio_enable(aen),.audio_mute(1'b0),.audio_gain_q15(17'd32768),
.packet_ready(1'b1),.packet_valid(pvalid_out),.packet_cancel(pcancel),.packet_cancel_link(pclink),
.packet_header(header),.packet_sub0(s0),.packet_sub1(s1),.packet_sub2(s2),.packet_sub3(s3),
.audio_underflow_event(underflow),.audio_overflow_event(overflow));
always @(negedge clk) begin
 if(!rstn) begin lp=0;lines=0;phase=0;tidx=0;pvalid=0;pcm=0;line_prepare=0;vsync=0; end
 else begin
  if(lp==0) begin line_prepare=1;vsync=((lines%525)==0);lines=lines+1;lp=1; end
  else begin line_prepare=0;vsync=0;if(lp==HT-1)lp=0;else lp=lp+1;end
  pvalid=0;
  if(ten) begin phase=phase+48000;if(phase>=PCLK)begin phase=phase-PCLK;pvalid=1;
   pcm={tone((tidx+12)%48),tone(tidx)};tidx=(tidx+1)%48;gen=gen+1;end end
 end
end
always @(posedge clk) if(rstn) begin
 cycles=cycles+1;
 if(dut.g_hdmi_audio_enabled.select_sample && dut.g_hdmi_audio_enabled.gain_output_valid && line_prepare)begin deferred=deferred+1;if(dut.g_hdmi_audio_enabled.packet_launch)$fatal(1,"sample launch not deferred");end
 if(pvalid)begin if(pready)accepted=accepted+1;else dropped=dropped+1;end if(underflow && ten)underflows=underflows+1;
 if(pvalid_out&&header[7:0]==8'h01)begin
  acrs=acrs+1;
  if(s0[7:0]!==0||s0[15:8]!==0||s0[23:16]!==8'h62||s0[31:24]!==8'h51||
  s0[39:32]!==0||s0[47:40]!==8'h18||s0[55:48]!==0||s1!==s0||s2!==s0||s3!==s0)
   $fatal(1,"ACR mismatch %h",s0);
 end
 if(pvalid_out&&header[7:0]==8'h02)begin
  packets=packets+1;n=0;for(i=0;i<4;i=i+1)if(header[8+i])n=n+1;
  if(n==0||header[11:8]!==((1<<n)-1))$fatal(1,"bad flags %h",header);
  for(i=0;i<n;i=i+1)begin
   case(i)
    0:if($signed(s0[23:0])!==tone(frames%48)||$signed(s0[47:24])!==tone((frames+12)%48))$fatal(1,"tone mismatch frame=%0d got=%h/%h expected=%h/%h",frames,s0[23:0],s0[47:24],tone(frames%48),tone((frames+12)%48));
    1:if($signed(s1[23:0])!==tone(frames%48)||$signed(s1[47:24])!==tone((frames+12)%48))$fatal(1,"tone mismatch frame=%0d got=%h/%h expected=%h/%h",frames,s1[23:0],s1[47:24],tone(frames%48),tone((frames+12)%48));
    2:if($signed(s2[23:0])!==tone(frames%48)||$signed(s2[47:24])!==tone((frames+12)%48))$fatal(1,"tone mismatch frame=%0d got=%h/%h expected=%h/%h",frames,s2[23:0],s2[47:24],tone(frames%48),tone((frames+12)%48));
    3:if($signed(s3[23:0])!==tone(frames%48)||$signed(s3[47:24])!==tone((frames+12)%48))$fatal(1,"tone mismatch frame=%0d got=%h/%h expected=%h/%h",frames,s3[23:0],s3[47:24],tone(frames%48),tone((frames+12)%48));
   endcase
   frames=frames+1;
  end
  if(lastpacket>=0)begin gap=cycles-lastpacket;if(gap>maxgap)maxgap=gap;end lastpacket=cycles;
 end
end
initial begin
 if($value$plusargs("RUN_CYCLES=%d",run_cycles))begin end
 repeat(20)@(negedge clk);rstn=1;repeat(20)@(negedge clk);aen=1;repeat(40)@(negedge clk);ten=1;
 repeat(run_cycles)@(posedge clk);ten=0;repeat(20000)@(posedge clk);
 $display("RESULT cycles=%0d gen=%0d accepted=%0d dropped=%0d frames=%0d packets=%0d ACR=%0d underflow=%0d deferred=%0d maxgap=%0d",cycles,gen,accepted,dropped,frames,packets,acrs,underflows,deferred,maxgap);
 if(dropped||underflows)$fatal(1,"PCM drop/HDMI underflow");
 if(frames<accepted-8||frames>accepted)$fatal(1,"frame loss/dup accepted=%0d out=%0d",accepted,frames);
 if(maxgap>4000)$fatal(1,"audio packet gap %0d cycles",maxgap);
 if(deferred==0)$fatal(1,"test did not hit the launch/write collision");
 if(acrs<(run_cycles/30000))$fatal(1,"ACR cadence low %0d",acrs);
 $display("PASS synthetic 1kHz stereo tone through 480p60 HDMI packetizer");$finish;
end
endmodule
