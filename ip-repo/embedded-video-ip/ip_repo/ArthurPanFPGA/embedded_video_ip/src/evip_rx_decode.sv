`timescale 1ns/1ps
// HDMI 1.4b sections 5.2 and 5.3. Input words are aligned, bit zero first.
module evip_rx_decode #(parameter AUDIO=1)(
 input wire clk,rst, input wire [9:0] c0,c1,c2,
 output reg de,hs,vs,hdmi,mute, output reg [23:0] rgb,
 output reg [47:0] pcm, output reg pcm_valid,
 output reg [19:0] n,cts, output reg [31:0] avi,
 output reg [31:0] packets,errors,corrected,output reg [23:0] audio_info, output reg [1:0] yq,
 output reg acr_update
);
 function automatic [2:0] ctl(input [9:0] x);
   case(x)
    10'b1101010100: ctl=4;
    10'b0010101011: ctl=5;
    10'b0101010100: ctl=6;
    10'b1010101011: ctl=7;
    default: ctl=0;
   endcase
 endfunction
 function automatic [7:0] pixel(input [9:0] x);
    reg [7:0] q;
    begin
      q=x[7:0]^{8{x[9]}};
      pixel={q[7:1]^q[6:0]^{7{~x[8]}},q[0]};
    end
 endfunction
 function automatic [4:0] terc(input [9:0] x);
    case(x)
      10'b1010011100: terc = 4'h0;
      10'b1001100011: terc = 4'h1;
      10'b1011100100: terc = 4'h2;
      10'b1011100010: terc = 4'h3;
      10'b0101110001: terc = 4'h4;
      10'b0100011110: terc = 4'h5;
      10'b0110001110: terc = 4'h6;
      10'b0100111100: terc = 4'h7;
      10'b1011001100: terc = 4'h8;
      10'b0100111001: terc = 4'h9;
      10'b0110011100: terc = 4'hA;
      10'b1011000110: terc = 4'hB;
      10'b1010001110: terc = 4'hC;
      10'b1001110001: terc = 4'hD;
      10'b0101100011: terc = 4'hE;
      10'b1011000011: terc = 4'hF;
      default: terc=16;
    endcase
 endfunction
 wire [2:0] a=ctl(c0),b=ctl(c1),c=ctl(c2);
 wire [4:0] t0=terc(c0),t1=terc(c1),t2=terc(c2);
 wire ctrl=a[2]&&b[2]&&c[2];
 wire dg=c1==10'h133 && c2==10'h133 && t0[4:2]==3'b011;
 wire vg=c0==10'h2cc && c1==10'h133 && c2==10'h2cc;
 reg [3:0] pre;
 reg pre_di;
 reg [1:0] guard_count;
 reg island,video,packet_done,malformed,bad;
 reg [4:0] idx;
 reg [31:0] header;
 reg [63:0] sub[0:3];
 integer i;
 always @(posedge clk) begin
   de<=0;
   packet_done<=0;
   if(rst) begin
     guard_count<=0;video<=0; hs<=0;vs<=0;pre<=0;pre_di<=0;island<=0;idx<=0;hdmi<=0;bad<=0;malformed<=0;
   end else if(ctrl) begin
     guard_count<=0;hs<=a[0];vs<=a[1];video<=0;island<=0;idx<=0;bad<=0;
     // Strictly distinguish video preamble (CTL2=0) from data-island preamble (CTL2=1); restart count on type switch.
     if(b==5 && (c==4 || c==5)) begin
       pre<=(pre!=0 && pre_di==(c==5)) ? (pre==8?4'd8:pre+1'b1) : 4'd1;
       pre_di<=(c==5);
     end else begin
       pre<=0;pre_di<=0;
     end
   end else if(!video && dg && (island||(pre==8 && pre_di))) begin
     hdmi<=1;island<=1;idx<=0;hs<=t0[0];vs<=t0[1];bad<=0;
   end else if(!video && vg && pre==8 && !pre_di && guard_count<2 && !island) begin
     hdmi<=1;guard_count<=guard_count+1;
   end else if(island) begin
     hs<=t0[0];vs<=t0[1];
     header<={t0[2],header[31:1]};
     for(i=0;i<4;i=i+1) sub[i]<={t2[i],t1[i],sub[i][63:2]};
     idx<=idx+1'b1;
     bad<=bad|t0[4]|t1[4]|t2[4];
     if(idx==31) begin
       packet_done<=1; malformed<=bad|t0[4]|t1[4]|t2[4]; bad<=0;
     end
   end else begin
     pre<=0; video<=1; de<=1;rgb<={pixel(c2),pixel(c0),pixel(c1)};
   end
 end

 // Generated single-bit syndrome maps, including parity bits.
 function automatic [31:0] fix32(input [7:0] s);
   case(s)
        8'h4a: fix32 = 32'h1;
        8'h94: fix32 = 32'h2;
        8'h2f: fix32 = 32'h4;
        8'h5e: fix32 = 32'h8;
        8'hbc: fix32 = 32'h10;
        8'h7f: fix32 = 32'h20;
        8'hfe: fix32 = 32'h40;
        8'hfb: fix32 = 32'h80;
        8'hf1: fix32 = 32'h100;
        8'he5: fix32 = 32'h200;
        8'hcd: fix32 = 32'h400;
        8'h9d: fix32 = 32'h800;
        8'h3d: fix32 = 32'h1000;
        8'h7a: fix32 = 32'h2000;
        8'hf4: fix32 = 32'h4000;
        8'hef: fix32 = 32'h8000;
        8'hd9: fix32 = 32'h10000;
        8'hb5: fix32 = 32'h20000;
        8'h6d: fix32 = 32'h40000;
        8'hda: fix32 = 32'h80000;
        8'hb3: fix32 = 32'h100000;
        8'h61: fix32 = 32'h200000;
        8'hc2: fix32 = 32'h400000;
        8'h83: fix32 = 32'h800000;
        8'h1: fix32 = 32'h1000000;
        8'h2: fix32 = 32'h2000000;
        8'h4: fix32 = 32'h4000000;
        8'h8: fix32 = 32'h8000000;
        8'h10: fix32 = 32'h10000000;
        8'h20: fix32 = 32'h20000000;
        8'h40: fix32 = 32'h40000000;
        8'h80: fix32 = 32'h80000000;
        default: fix32=0;
   endcase
 endfunction
 function automatic [63:0] fix64(input [7:0] s);
   case(s)
        8'hbf: fix64 = 64'h1;
        8'h79: fix64 = 64'h2;
        8'hf2: fix64 = 64'h4;
        8'he3: fix64 = 64'h8;
        8'hc1: fix64 = 64'h10;
        8'h85: fix64 = 64'h20;
        8'hd: fix64 = 64'h40;
        8'h1a: fix64 = 64'h80;
        8'h34: fix64 = 64'h100;
        8'h68: fix64 = 64'h200;
        8'hd0: fix64 = 64'h400;
        8'ha7: fix64 = 64'h800;
        8'h49: fix64 = 64'h1000;
        8'h92: fix64 = 64'h2000;
        8'h23: fix64 = 64'h4000;
        8'h46: fix64 = 64'h8000;
        8'h8c: fix64 = 64'h10000;
        8'h1f: fix64 = 64'h20000;
        8'h3e: fix64 = 64'h40000;
        8'h7c: fix64 = 64'h80000;
        8'hf8: fix64 = 64'h100000;
        8'hf7: fix64 = 64'h200000;
        8'he9: fix64 = 64'h400000;
        8'hd5: fix64 = 64'h800000;
        8'had: fix64 = 64'h1000000;
        8'h5d: fix64 = 64'h2000000;
        8'hba: fix64 = 64'h4000000;
        8'h73: fix64 = 64'h8000000;
        8'he6: fix64 = 64'h10000000;
        8'hcb: fix64 = 64'h20000000;
        8'h91: fix64 = 64'h40000000;
        8'h25: fix64 = 64'h80000000;
        8'h4a: fix64 = 64'h100000000;
        8'h94: fix64 = 64'h200000000;
        8'h2f: fix64 = 64'h400000000;
        8'h5e: fix64 = 64'h800000000;
        8'hbc: fix64 = 64'h1000000000;
        8'h7f: fix64 = 64'h2000000000;
        8'hfe: fix64 = 64'h4000000000;
        8'hfb: fix64 = 64'h8000000000;
        8'hf1: fix64 = 64'h10000000000;
        8'he5: fix64 = 64'h20000000000;
        8'hcd: fix64 = 64'h40000000000;
        8'h9d: fix64 = 64'h80000000000;
        8'h3d: fix64 = 64'h100000000000;
        8'h7a: fix64 = 64'h200000000000;
        8'hf4: fix64 = 64'h400000000000;
        8'hef: fix64 = 64'h800000000000;
        8'hd9: fix64 = 64'h1000000000000;
        8'hb5: fix64 = 64'h2000000000000;
        8'h6d: fix64 = 64'h4000000000000;
        8'hda: fix64 = 64'h8000000000000;
        8'hb3: fix64 = 64'h10000000000000;
        8'h61: fix64 = 64'h20000000000000;
        8'hc2: fix64 = 64'h40000000000000;
        8'h83: fix64 = 64'h80000000000000;
        8'h1: fix64 = 64'h100000000000000;
        8'h2: fix64 = 64'h200000000000000;
        8'h4: fix64 = 64'h400000000000000;
        8'h8: fix64 = 64'h800000000000000;
        8'h10: fix64 = 64'h1000000000000000;
        8'h20: fix64 = 64'h2000000000000000;
        8'h40: fix64 = 64'h4000000000000000;
        8'h80: fix64 = 64'h8000000000000000;
        default: fix64=0;
   endcase
 endfunction
 wire [7:0] he,se[0:3];
 hdmi_bch_ecc #(.DATA_WIDTH(24)) hb(header[23:0],he);
 reg [7:0] synd;
 reg [31:0] saved_header;
 reg saved_bad,checked;
 always @(posedge clk) begin
   checked<=!rst && packet_done;
   if(packet_done) begin
     saved_header<=header;synd<=header[31:24]^he;saved_bad<=malformed;
   end
 end
 wire [31:0] hm=fix32(synd);
 wire [3:0] uncorr,changed;
 wire [55:0] body[0:3];
 for(genvar k=0;k<4;k=k+1) begin:g_bch
   hdmi_bch_ecc #(.DATA_WIDTH(56)) sb(sub[k][55:0],se[k]);
   reg [7:0] s;
   reg [55:0] saved;
   always @(posedge clk) if(packet_done) begin
     s<=se[k]^sub[k][63:56];saved<=sub[k][55:0];
   end
   wire [63:0] mask=fix64(s);
   assign changed[k]=|s;
   assign uncorr[k]=(|s)&&!(|mask);
   assign body[k]=saved^mask[55:0];
 end
 reg [23:0] h;
 reg [223:0] data;
 reg ready,invalid,repaired;
 wire [7:0] typ=h[7:0];
 reg [7:0] sums[0:5];
 reg [7:0] sum_a,sum_b;
 reg [2:0] sum_pipe;
 reg info_bad;
 // Both InfoFrame sizes are fixed. Exclude PB11..PB13 for Audio.
 always @(posedge clk) begin
   sums[0]<=typ+h[15:8]+h[23:16];
   sums[1]<=data[7:0]+data[15:8]+data[23:16];
   sums[2]<=data[31:24]+data[39:32]+data[47:40];
   sums[3]<=data[55:48]+data[63:56]+data[71:64];
   sums[4]<=data[79:72]+data[87:80];
   sums[5]<=typ==8'h82 ? data[95:88]+data[103:96]+data[111:104] : 0;
   sum_a<=sums[0]+sums[1]+sums[2];
   sum_b<=sums[3]+sums[4]+sums[5];
   info_bad<=8'(sum_a+sum_b)!=0;
   sum_pipe<=rst?0:{sum_pipe[1:0],checked};
 end
 reg [3:0] present,flat;
 reg [223:0] queue;
 wire [3:0] packet_present=h[11:8];
 wire layout0_present_valid=packet_present==4'b0000 ||
   packet_present==4'b0001 || packet_present==4'b0011 ||
   packet_present==4'b0111 || packet_present==4'b1111;
 wire [55:0] sample0=queue[55:0];
 wire left_parity_error=^{sample0[51:48],sample0[23:0]};
 wire right_parity_error=^{sample0[55:52],sample0[47:24]};
 wire parity=left_parity_error||right_parity_error;
 always @(posedge clk) begin
   ready<=sum_pipe[2];
   acr_update<=0;
   pcm_valid<=0;
   if(checked) begin
     h<=saved_header[23:0]^hm[23:0];
     data<={body[3],body[2],body[1],body[0]};
     invalid<=saved_bad||(|uncorr)||((|synd)&&!(|hm));
     repaired<=(|changed)||(|synd);
   end
   if(rst) begin
     ready<=0;present<=0;packets<=0;errors<=0;corrected<=0;mute<=0;
     n<=0;cts<=0;avi<=0;yq<=0;audio_info<=0;pcm<=0;
   end else if(ready) begin
     if(invalid || (typ==8'h02 && !h[12] && !layout0_present_valid) ||
          ((typ==8'h82 || typ==8'h84) &&
          (info_bad || (typ==8'h82 ? h[23:16]!=13 : h[23:16]!=10)))) errors<=errors+1;
     else begin
       packets<=packets+1;
       if(repaired) corrected<=corrected+1;
       case(typ)
         8'h82: begin avi<=data[39:8];yq<=data[47:46];end
         8'h84: audio_info<=data[31:8];
         // HDMI 1.4b 5.3.6: simultaneous Set_AVMUTE and Clear_AVMUTE is invalid; preserve current mute state.
         8'h03: if(data[0] && !data[4]) mute<=1; else if(data[4] && !data[0]) mute<=0;
         8'h01: if(AUDIO) begin
           // Zero N is invalid and must not overwrite a locked N; zero CTS retains the prior CTS.
           if(|{data[35:32],data[47:40],data[55:48]}) begin
             n<={data[35:32],data[47:40],data[55:48]};
             if(|{data[11:8],data[23:16],data[31:24]}) begin
               cts<={data[11:8],data[23:16],data[31:24]};
               acr_update<=1;
             end
           end
         end
         8'h02: if(AUDIO && !h[12]) begin
           queue<=data;present<=h[11:8];flat<=h[19:16];
         end
         default: ;
       endcase
     end
   end else if(AUDIO && |present) begin
     queue<=queue>>56;present<=present>>1;flat<=flat>>1;
     if(present[0]) begin
       pcm_valid<=!mute;
       pcm<={flat[0]||sample0[52]||right_parity_error ? 24'd0:sample0[47:24],
             flat[0]||sample0[48]||left_parity_error ? 24'd0:sample0[23:0]};
       // HDMI 1.4b 5.3.4/7.6: subpacket payload is undefined when sample_flat=1; do not count parity errors.
       if(!flat[0] && parity) errors<=errors+1;
     end
   end
 end
endmodule
