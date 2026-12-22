// SPDX-License-Identifier: CERN-OHL-W-2.0
// Statistics on actual pre-gain serializer consumption. A completed
// block is retained until the next 1024 commits, regardless of stalls.
module ea_meter(
 input wire clk,up,commit,input wire [47:0] pcm,
 output reg [31:0] blocks,rails,ms_l,ms_r,
 output reg [23:0] peak_l,peak_r);
 reg pending;
 reg [9:0] n;
 // 1024 * (-32768)^2 = 2^40, including a full negative rail block.
 reg [40:0] sum_l,sum_r;
 function automatic [23:0] magnitude(input [23:0] x);
   magnitude=(x ^ {24{x[23]}}) + {{23{1'b0}},x[23]};
 endfunction
 reg [31:0] sq_l,sq_r;
 reg [23:0] mag_l,mag_r,max_l,max_r;
 wire signed [15:0] l=pcm[23:8],r=pcm[47:32];
 wire [23:0] pl=mag_l>max_l?mag_l:max_l;
 wire [23:0] pr=mag_r>max_r?mag_r:max_r;
 always @(posedge clk) begin
   if(!up) begin
     n<=0;pending<=0;sum_l<=0;sum_r<=0;max_l<=0;max_r<=0;
     blocks<=0;rails<=0;ms_l<=0;ms_r<=0;peak_l<=0;peak_r<=0;
   end else begin
     pending<=commit;
     if(commit) begin
       sq_l<=l*l;sq_r<=r*r;
       mag_l<=magnitude(pcm[23:0]);
       mag_r<=magnitude(pcm[47:24]);
       if(pcm[23:0]==24'h800000 || pcm[23:0]==24'h7fffff ||
          pcm[47:24]==24'h800000 || pcm[47:24]==24'h7fffff) rails<=rails+1'b1;
     end
     if(pending) begin
       n<=n+1'b1;
       if(&n) begin
         ms_l<=(sum_l+sq_l)>>10;ms_r<=(sum_r+sq_r)>>10;
         peak_l<=pl;peak_r<=pr;blocks<=blocks+1'b1;
         sum_l<=0;sum_r<=0;max_l<=0;max_r<=0;
       end else begin
         sum_l<=sum_l+sq_l;sum_r<=sum_r+sq_r;max_l<=pl;max_r<=pr;
       end
     end
   end
 end
endmodule
