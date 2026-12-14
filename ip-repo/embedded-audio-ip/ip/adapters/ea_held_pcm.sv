// SPDX-License-Identifier: CERN-OHL-W-2.0
// Held signed stereo on 100 MHz. frame_ce must be synchronous, 48 kHz
// derived from the same reference. Not for AXI streams or unrelated clocks.
module ea_held_pcm #(parameter integer START_GUARD=0) (
 input wire clk, resetn, frame_ce,
 input wire signed [15:0] left, right,
 output wire [47:0] pcm
);
 // Integrate in sixths of a clock. Split the boundary interval exactly.
 reg started;
 reg [11:0] phase;
 reg [1:0] quarter;
 wire tick = phase >= 3119;
 // Pipeline the input mux, split weights, products and integrator.
 // The cut after the previous interval supplies the next interval's seed.
 reg signed [15:0] xl,xr;
 reg signed [3:0] head,spill;
 reg signed [19:0] hl,hr,sl,sr,seed_l,seed_r;
 reg signed [27:0] il,ir;
 reg cut1,cut2,cut3;
 reg [1:0] q1,q2,q3;
 wire [11:0] excess=phase-12'd3119;
 wire signed [27:0] box_l=il+8, box_r=ir+8;
 // Divide by 16, leaving 3125/4096 gain for interpolation peaks.
 reg [47:0] history[0:255];
 reg [7:0] wp,filled;
 always @(posedge clk) begin
   if(!resetn) begin
     started<=0; phase<=0; quarter<=0; il<=0; ir<=0; wp<=0; filled<=0;
     cut1<=0; cut2<=0; cut3<=0; head<=0; spill<=0;
     xl<=0; xr<=0; hl<=0; hr<=0; sl<=0; sr<=0;
   end else begin
     if(!started) started<=frame_ce;
     else if(tick) begin phase<=excess; quarter<=quarter+1'b1; end
     else phase<=phase+6;
     xl<=left; xr<=right;
     head<=!started ? 4'd0 : tick ? 4'd6-excess[3:0] : 4'd6;
     spill<=tick ? excess[3:0] : 4'd0;
     cut1<=tick; cut2<=cut1; cut3<=cut2;
     q1<=quarter; q2<=q1; q3<=q2;
     hl<=xl*head; hr<=xr*head;
     sl<=xl*spill; sr<=xr*spill;
     seed_l<=sl; seed_r<=sr;
     il<=(cut3 ? $signed({{8{seed_l[19]}},seed_l}) : il)+hl;
     ir<=(cut3 ? $signed({{8{seed_r[19]}},seed_r}) : ir)+hr;
     if(cut3) begin
       history[wp]<={box_r[27:4],box_l[27:4]};
       wp<=wp+1'b1;
       if(filled<191) filled<=filled+1'b1;
     end
   end
 end
 // scipy.signal.firwin(191,23000,fs=192000,window=('kaiser',8))
 // Q18 with exact unity DC gain. Tap symmetry about index 95.
 function automatic signed [17:0] coeff(input [7:0] k);
   case(k)
     0: coeff=1;
     1: coeff=3;
     2: coeff=3;
     3: coeff=1;
     4: coeff=-4;
     5: coeff=-7;
     6: coeff=-8;
     7: coeff=-3;
     8: coeff=6;
     9: coeff=15;
     10: coeff=16;
     11: coeff=8;
     12: coeff=-9;
     13: coeff=-25;
     14: coeff=-30;
     15: coeff=-18;
     16: coeff=9;
     17: coeff=39;
     18: coeff=51;
     19: coeff=36;
     20: coeff=-6;
     21: coeff=-55;
     22: coeff=-81;
     23: coeff=-64;
     24: coeff=-3;
     25: coeff=72;
     26: coeff=120;
     27: coeff=105;
     28: coeff=24;
     29: coeff=-88;
     30: coeff=-169;
     31: coeff=-164;
     32: coeff=-60;
     33: coeff=99;
     34: coeff=227;
     35: coeff=243;
     36: coeff=118;
     37: coeff=-99;
     38: coeff=-293;
     39: coeff=-346;
     40: coeff=-203;
     41: coeff=81;
     42: coeff=362;
     43: coeff=473;
     44: coeff=325;
     45: coeff=-36;
     46: coeff=-428;
     47: coeff=-627;
     48: coeff=-489;
     49: coeff=-47;
     50: coeff=484;
     51: coeff=806;
     52: coeff=704;
     53: coeff=180;
     54: coeff=-518;
     55: coeff=-1008;
     56: coeff=-978;
     57: coeff=-379;
     58: coeff=516;
     59: coeff=1228;
     60: coeff=1320;
     61: coeff=662;
     62: coeff=-461;
     63: coeff=-1460;
     64: coeff=-1742;
     65: coeff=-1055;
     66: coeff=328;
     67: coeff=1697;
     68: coeff=2260;
     69: coeff=1591;
     70: coeff=-84;
     71: coeff=-1929;
     72: coeff=-2903;
     73: coeff=-2327;
     74: coeff=-324;
     75: coeff=2148;
     76: coeff=3726;
     77: coeff=3366;
     78: coeff=988;
     79: coeff=-2343;
     80: coeff=-4847;
     81: coeff=-4926;
     82: coeff=-2107;
     83: coeff=2506;
     84: coeff=6570;
     85: coeff=7580;
     86: coeff=4226;
     87: coeff=-2629;
     88: coeff=-9919;
     89: coeff=-13438;
     90: coeff=-9620;
     91: coeff=2705;
     92: coeff=21420;
     93: coeff=41563;
     94: coeff=57017;
     95: coeff=62806;
     default: coeff=0;
   endcase
 endfunction
 reg [7:0] tap,addr;
 reg running,v1,v2,last1,last2;
 reg [47:0] data;
 reg signed [17:0] h;
 reg signed [41:0] pl,pr;
 reg signed [47:0] al,ar;
 wire signed [47:0] total_l=al+pl, total_r=ar+pr;
 reg signed [29:0] fl,fr;
 reg ready;
 always @(posedge clk) begin
   if(!resetn) begin
     running<=0; v1<=0; v2<=0; ready<=0; tap<=0; addr<=0;
     al<=131072; ar<=131072; fl<=0; fr<=0;
   end else begin
     ready<=v2 && last2;
     if(cut3 && q3==3) begin
       addr<=wp; tap<=0; running<=1;
     end else if(running) begin
       addr<=addr-1'b1; tap<=tap+1'b1;
       if(tap==190) running<=0;
     end
     v1<=running; v2<=v1; last1<=tap==190; last2<=last1;
     data<=tap<filled ? history[addr] : 48'b0;
     h<=coeff(tap>95 ? 8'd190-tap : tap);
     pl<=$signed(data[23:0])*h; pr<=$signed(data[47:24])*h;
     if(v2) begin
       al<=last2 ? 131072 : total_l;
       ar<=last2 ? 131072 : total_r;
       if(last2) begin fl<=total_l[47:18]; fr<=total_r[47:18]; end
     end
   end
 end
 // One-pole DC estimate at 48 kHz (3.73 Hz), 11 fractional bits.
 reg signed [40:0] dl,dr;
 wire signed [29:0] yl=fl-$signed(dl[40:11]), yr=fr-$signed(dr[40:11]);
 function automatic [23:0] sat(input signed [29:0] x);
   sat=x>8388607 ? 24'h7fffff : x < -8388608 ? 24'h800000 : x[23:0];
 endfunction
 reg [47:0] filtered;
 reg signed [29:0] dl_step,dr_step;
 reg update_dc;
 always @(posedge clk) begin
   if(!resetn) begin dl<=0; dr<=0; filtered<=0; update_dc<=0; end
   else begin
     update_dc<=ready;
     if(ready) begin
       dl_step<=yl; dr_step<=yr;
       filtered<={sat(yr),sat(yl)};
     end
     if(update_dc) begin dl<=dl+dl_step; dr<=dr+dr_step; end
   end
 end
 generate if(START_GUARD) begin : guard
   // Stereo lookahead only on onset from digital silence. The delay
   // allows a sustained onset to pass with its original attack intact.
   reg [47:0] delay_line[0:127];
   reg [6:0] pos,active;
   reg [8:0] quiet;
   reg full,opened;
   wire present=|{left,right};
   always @(posedge clk) begin
     if(!resetn) begin
       pos<=0; active<=0; quiet<=0; full<=0; opened<=0;
     end else if(frame_ce) begin
       delay_line[pos]<=filtered;
       pos<=pos+1'b1;
       if(&pos) full<=1;
       if(present) begin
         quiet<=0;
         if(active<100) active<=active+1'b1;
         if(active==99) opened<=1;
       end else begin
         if(quiet<256) quiet<=quiet+1'b1;
         if(quiet>=7) active<=0;
         if(quiet>=255) opened<=0;
       end
     end
   end
   assign pcm=opened && full ? delay_line[pos] : 48'b0;
 end else begin : transparent
   assign pcm=filtered;
 end endgenerate
endmodule
