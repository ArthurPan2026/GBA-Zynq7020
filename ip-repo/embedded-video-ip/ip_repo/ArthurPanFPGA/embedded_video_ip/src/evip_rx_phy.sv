`timescale 1ns/1ps
// 7-series, one CMT in the receiving bank. The DRP edits only integer
// counters. Keep M=30 so that lock and filter coefficients never change.
module evip_rx_phy(
 input wire aclk,aresetn,ref_clk_200,
 input wire clk_p,clk_n,input wire [2:0] data_p,data_n,
 output wire pixel_clk, pixel_rst, output wire [29:0] words,
 output wire [2:0] aligned,output wire [14:0] taps,
 output reg [17:0] clock_khz,output wire locked,delay_ready);
 wire rx_clk,measure_clk,serial_raw,serial_clk,fb,fb_buf;
 IBUFDS #(.IOSTANDARD("TMDS_33")) clock_in(.I(clk_p),.IB(clk_n),.O(rx_clk));
 BUFG monitor(.I(rx_clk),.O(measure_clk));
 // Sample Gray count at 1 ms intervals with a 100 MHz control clock.
 reg [17:0] count=0,gray=0,previous=0,timer=0;
 (* ASYNC_REG="TRUE" *) reg [17:0] meta,sync_count;
 always @(posedge measure_clk) begin count<=count+1;gray<=count^(count>>1);end
 reg [17:0] bin;
 always @* begin
   bin[17]=sync_count[17];
   for(integer k=16;k>=0;k=k-1) bin[k]=bin[k+1]^sync_count[k];
 end
 reg [1:0] band,last_band,active_band;
 reg [3:0] state;
 reg [2:0] step;
 reg [15:0] di;
 wire [15:0] dout;
 wire drdy;
 wire [6:0] addr=step==0 ? 7'h16 : 7'h07+step;
 // M=30. D=1/3/6, serial O=6/2/1, pixel O=30/10/5.
 // Program EDGE and NO_COUNT in both directions on every band change.
 wire [13:0] divclk=active_band==3 ? 14'h0c3 : active_band==2 ? 14'h2042 : 14'h1041;
 wire [11:0] serial_counts=active_band==1 ? 12'h0c3 : 12'h041;
 wire [11:0] pixel_counts=active_band==3 ? 12'h083 : active_band==2 ? 12'h145 : 12'h3cf;
 reg mm_rst=1;
 reg [15:0] timeout_count;
 (* ASYNC_REG="TRUE" *) reg [1:0] lock_sync=0,ready_sync=0;
 always @(posedge aclk) begin
   meta<=gray;sync_count<=meta;
   lock_sync<={lock_sync[0],locked};
   ready_sync<={ready_sync[0],delay_ready};
   mm_rst<=!aresetn || state!=6 || band!=active_band;
   if(!aresetn) begin
     timer<=0;clock_khz<=0;previous<=0;band<=0;last_band<=0;
     state<=0;step<=0;active_band<=0;di<=0;timeout_count<=0;
   end else begin
     timer<=timer+1;
     if(timer==99999) begin
       timer<=0;clock_khz<=bin-previous;previous<=bin;
       last_band<=band;
       if(clock_khz>=146000 && clock_khz<=151000) band<=3;
       else if(clock_khz>=24500 && clock_khz<=28500) band<=1;
       else if(clock_khz>=71000 && clock_khz<=78000) band<=2;
       else band<=0;
     end
     case(state)
       0: if(band!=0 && band==last_band) begin active_band<=band;step<=0;state<=1;end
       1: state<=2;
       2: if(drdy) begin
         case(step)
           0: di<={dout[15:14],divclk};
           1: di<={dout[15:12],serial_counts};
           2: di<={dout[15:8],1'b0,active_band==3,dout[5:0]};
           3: di<={dout[15:12],pixel_counts};
           4: di<={dout[15:8],active_band==3,1'b0,dout[5:0]};
           default: di<=0;
         endcase
         state<=3;
       end
       3: state<=4;
       4: if(drdy) begin step<=step+1; state<=step==4?6:1;end
       6: if(band!=active_band) state<=0;
       default: state<=0;
     endcase
     if(state==0 || (state==6 && lock_sync[1])) timeout_count<=0;
     else if(&timeout_count) begin state<=0;timeout_count<=0;end
     else timeout_count<=timeout_count+1;
   end
 end
 wire slow_raw,local_clk;
 MMCME2_ADV #(.CLKIN1_PERIOD(6.734),.DIVCLK_DIVIDE(6),.CLKFBOUT_MULT_F(30.0),
     .CLKOUT0_DIVIDE_F(1.0),.CLKOUT1_DIVIDE(5),.BANDWIDTH("OPTIMIZED")) mmcm(
   .CLKIN1(rx_clk),.CLKIN2(1'b0),.CLKINSEL(1'b1),.RST(mm_rst),.PWRDWN(1'b0),
   .CLKFBIN(fb_buf),.CLKFBOUT(fb),.CLKOUT0(serial_raw),.CLKOUT1(slow_raw),.LOCKED(locked),
   .DCLK(aclk),.DEN(state==1||state==3),.DWE(state==3),.DADDR(addr),.DI(di),.DO(dout),.DRDY(drdy),
   .PSCLK(1'b0),.PSEN(1'b0),.PSINCDEC(1'b0));
 BUFG feedback(.I(fb),.O(fb_buf));
 BUFIO fast(.I(serial_raw),.O(serial_clk));
 BUFR #(.BUFR_DIVIDE("BYPASS"),.SIM_DEVICE("7SERIES")) slow(.I(slow_raw),.CE(1'b1),.CLR(1'b0),.O(local_clk));
 BUFG global_pixel(.I(slow_raw),.O(pixel_clk));
 // Capture reset even while REFCLK is stopped and release it locally.
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] ref_release=0;
 // The combined software/global reset must span a control clock edge.
 // As with fault below, register the request before asynchronous fanout.
 reg ref_request_n=0;
 always @(posedge aclk) ref_request_n<=aresetn;
 always @(posedge ref_clk_200 or negedge ref_request_n)
   if(!ref_request_n) ref_release<=0;
   else ref_release<={ref_release[0],1'b1};
 reg [5:0] delay_reset=0;
 always @(posedge ref_clk_200)
   if(!ref_release[1]) delay_reset<=0;
   else if(!delay_reset[5]) delay_reset<=delay_reset+1'b1;
 IDELAYCTRL calibration(.REFCLK(ref_clk_200),.RST(!delay_reset[5]),.RDY(delay_ready));
 // A single registered request remains asserted even with a stopped pixel clock.
 reg fault=1;
 always @(posedge aclk) fault<=!aresetn||!lock_sync[1]||!ready_sync[1]||mm_rst;
 (* ASYNC_REG="TRUE" *) reg [4:0] reset_pipe=31;
 always @(posedge pixel_clk or posedge fault)
   if(fault) reset_pipe<=31; else reset_pipe<=reset_pipe>>1;
 assign pixel_rst=reset_pipe[0];
 wire [9:0] lane[0:2];
 wire [2:0] control;

 reg [9:0] past[0:2][0:2];
 reg [1:0] offset[0:2];
 // Freeze skew through the entire active line. Entering blanking must
 // never change a delay tap or duplicate the last active symbol.
 reg [2:0] edge_seen;
 reg acquiring;
 reg [2:0] old_control=0;
 // All channels leave control together. Delay early lanes by up to two symbols.
 always @(posedge pixel_clk) begin
   old_control<=control;
   if(pixel_rst || !(&aligned)) begin edge_seen<=0;acquiring<=0;end
   else if(&control) begin edge_seen<=0;acquiring<=1;end
   else if(!(|control)) acquiring<=0;
   else if(acquiring) edge_seen<=edge_seen|(old_control&~control);
 end
 for(genvar i=0;i<3;i=i+1) begin:g_lane
   evip_rx_lane receiver(local_clk,serial_clk,pixel_rst,data_p[i],data_n[i],
     lane[i],control[i],aligned[i],taps[i*5+:5]);
   always @(posedge pixel_clk) begin
     past[i][0]<=lane[i];past[i][1]<=past[i][0];past[i][2]<=past[i][1];
     if(pixel_rst || !(&aligned)) offset[i]<=0;
     else if(acquiring && (&old_control) && !(&control))
       offset[i]<=!control[i] && (|control) ? 1:0;
     else if(acquiring && (edge_seen[i] || (old_control[i]&&!control[i])) && (|control) && offset[i]<2)
        offset[i]<=offset[i]+1;
   end
   reg [9:0] aligned_word;
   always @(posedge pixel_clk) aligned_word<=past[i][offset[i]];
   assign words[10*i+:10]=aligned_word;
 end
endmodule

module evip_rx_lane(
 input wire pixel_clk,serial_clk,rst,p,n,
 output reg [9:0] word,output reg control,output reg aligned,output reg [4:0] tap);
 wire pad,delayed,cascade1,cascade2;
 wire [9:0] q;
 reg load;
 IBUFDS #(.IOSTANDARD("TMDS_33")) pad_in(.I(p),.IB(n),.O(pad));
 IDELAYE2 #(.DELAY_SRC("IDATAIN"),.IDELAY_TYPE("VAR_LOAD"),.HIGH_PERFORMANCE_MODE("TRUE"),
   .REFCLK_FREQUENCY(200.0),.SIGNAL_PATTERN("DATA")) delay_in(
   .IDATAIN(pad),.DATAOUT(delayed),.DATAIN(1'b0),.C(pixel_clk),.LD(load),.CNTVALUEIN(tap),
   .LDPIPEEN(1'b0),.CE(1'b0),.INC(1'b0),.CINVCTRL(1'b0),.REGRST(rst));
 ISERDESE2 #(.DATA_RATE("DDR"),.DATA_WIDTH(10),.INTERFACE_TYPE("NETWORKING"),
    .NUM_CE(1),.IOBDELAY("IFD"),.SERDES_MODE("MASTER")) des_master(
   .CLK(serial_clk),.CLKB(~serial_clk),.CLKDIV(pixel_clk),.RST(rst),.BITSLIP(1'b0),
   .CE1(1'b1),.CE2(1'b1),.D(1'b0),.DDLY(delayed),.OCLK(1'b0),.OCLKB(1'b0),
   .DYNCLKSEL(1'b0),.DYNCLKDIVSEL(1'b0),.OFB(1'b0),.CLKDIVP(1'b0),
   .SHIFTIN1(1'b0),.SHIFTIN2(1'b0),.SHIFTOUT1(cascade1),.SHIFTOUT2(cascade2),
   .Q1(q[9]),.Q2(q[8]),.Q3(q[7]),.Q4(q[6]),.Q5(q[5]),.Q6(q[4]),.Q7(q[3]),.Q8(q[2]));
 ISERDESE2 #(.DATA_RATE("DDR"),.DATA_WIDTH(10),.INTERFACE_TYPE("NETWORKING"),
    .NUM_CE(1),.IOBDELAY("IFD"),.SERDES_MODE("SLAVE")) des_slave(
   .CLK(serial_clk),.CLKB(~serial_clk),.CLKDIV(pixel_clk),.RST(rst),.BITSLIP(1'b0),
   .CE1(1'b1),.CE2(1'b1),.D(1'b0),.DDLY(1'b0),.OCLK(1'b0),.OCLKB(1'b0),
   .DYNCLKSEL(1'b0),.DYNCLKDIVSEL(1'b0),.OFB(1'b0),.CLKDIVP(1'b0),
   .SHIFTIN1(cascade1),.SHIFTIN2(cascade2),
   .Q3(q[1]),.Q4(q[0]));
 function automatic is_ctl(input [9:0] x);
   is_ctl=x==10'h354||x==10'h0ab||x==10'h154||x==10'h2ab;
 endfunction
 reg [19:0] window;
 reg [9:0] hits,winner;
 reg [3:0] run[0:9],slip,best_slip,prior_slip;
 reg [5:0] span,best;
 reg [4:0] center;
 reg [13:0] dwell;
 reg [15:0] watchdog;
 wire [3:0] choice=winner[0]?4'd0:winner[1]?4'd1:winner[2]?4'd2:winner[3]?4'd3:winner[4]?4'd4:winner[5]?4'd5:winner[6]?4'd6:winner[7]?4'd7:winner[8]?4'd8:winner[9]?4'd9:4'd0;
 wire [5:0] width_next=choice==prior_slip?span+1'b1:6'd1;
 always @(posedge pixel_clk) begin
   window<={q,window[19:10]};
   word<=window[slip+:10];
   control<=is_ctl(window[slip+:10]);
   for(integer j=0;j<10;j=j+1) begin
     hits[j]<=is_ctl(window[j+:10]);
     if(rst||dwell<32||!hits[j]) run[j]<=0;
     // The winner is sticky until training restarts. After the first
     // threshold event a counter wrap cannot change the selected slip.
     else run[j]<=run[j]+1'b1;
     if(rst||dwell<32) winner[j]<=0;
     else if(run[j]==10) winner[j]<=1;
   end
   load<=0;
   if(rst) begin
     tap<=0;load<=1;slip<=0;dwell<=0;aligned<=0;watchdog<=0;
     span<=0;best<=0;center<=0;best_slip<=0;prior_slip<=0;
   end else if(aligned) begin
     if(control) watchdog<=0;
     else watchdog<=watchdog+1;
     if(&watchdog) begin aligned<=0;tap<=0;load<=1;best<=0;span<=0;dwell<=0;end
   end else begin
     dwell<=dwell+1;
     if(dwell==8191) begin
       prior_slip<=choice;span<=|winner?width_next:0;
       if((|winner)&&width_next>best) begin
         center<=tap-width_next[5:1];best<=width_next;best_slip<=choice;
       end
     end
     if(dwell==8192) begin
       dwell<=0;tap<=tap+1;load<=1;watchdog<=0;
       if(tap==31) begin
         if(best>=3) begin aligned<=1;tap<=center;slip<=best_slip;end
         best<=0;span<=0;
       end
     end
   end
 end
endmodule
