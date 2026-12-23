`timescale 1ns/1ps
// EDID 1.3, preferred DTD 1080p60. CEA extension advertises only compiled features.
// Draw SDA low or release. No clock stretching. Host accesses bytes through
// inactive bank while the active bank remains available on the cable.
module evip_rx_edid #(parameter AUDIO=1,YCC=1,HPD_CYCLES=12000000)(
 input wire aclk,aresetn,scl,sda,output reg pull_low,output wire hpd,
 input wire [7:0] wr_addr,wr_data,input wire we,commit,disable_hpd,
 input wire [7:0] rd_addr,output wire [7:0] active_byte,shadow_byte,
 output reg rejected,output wire busy,output reg [31:0] reads);
 function automatic [7:0] checksum(input logic [1015:0] data);
   checksum=0;
   for(integer i=0;i<127;i++) checksum=checksum-data[i*8+:8];
 endfunction
 // EDID bytes are packed least significant byte first.
 localparam [143:0] RANGE_LIMITS={
   64'h2020202020200a00,8'd15, // maximum pixel clock in 10 MHz units
   8'd68,8'd30,8'd61,8'd29,   // horizontal kHz and vertical Hz, max then min
   40'h00fd000000};
 localparam [1015:0] BASE_DATA={
   152'h01000000000000000000000000000010000000,
   RANGE_LIMITS,
   144'h200a302e33205852205049564500fc000000,
   144'h1e0000110ee000452c58402d387118803a02, // preferred 1080p60
   144'h010101010101010101010101010101010000,
   8'h20, // established timings: VGA 60 Hz only
   280'h4f4810269b4957a000000a781b308003012401000000000201d01600ffffffffffff00};
 localparam [1023:0] BASE={checksum(BASE_DATA),BASE_DATA};
 // Standalone digital receiver. Bridges must publish the downstream intersection.
 localparam [63:0] AUDIO_BLOCKS={32'h00000183,8'h07,8'h7f,8'h09,8'h23};
 localparam [1015:0] CTA={792'd0, AUDIO ? AUDIO_BLOCKS : 64'd0,
                         48'h0010000c0365,evip_modes::SVD,8'h49,
                         1'b0,1'(AUDIO),{2{1'(YCC)}},4'd0,AUDIO ? 8'h1c : 8'h14,16'h0302};
 localparam [1023:0] EXT={checksum(CTA),CTA};
 localparam [2047:0] ROM={EXT,BASE};
 reg [7:0] bank0[0:255],bank1[0:255];
 initial for(integer k=0;k<256;k=k+1) begin
   bank0[k]=ROM[8*k+:8];bank1[k]=ROM[8*k+:8];
 end
 reg bank=0,checking;
 reg [7:0] idx,sum;
 reg [31:0] holdoff;
 reg [7:0] ptr;
 // The cable reader and checksum logic always own opposite banks.
 // Keep the CPU ports independent, share one other read port per bank.
 wire [7:0] side0=bank0[bank ? idx : ptr];
 wire [7:0] side1=bank1[bank ? ptr : idx];
 wire [7:0] probe=bank ? side0 : side1;
 assign active_byte=bank?bank1[rd_addr]:bank0[rd_addr];
 assign shadow_byte=bank?bank0[rd_addr]:bank1[rd_addr];
 assign busy=checking||holdoff!=0;
 assign hpd=aresetn&&!disable_hpd&&holdoff==0;
 wire [7:0] tx=bank ? side1 : side0;
 localparam IDLE=0,ADDR=1,OFFSET=2,SEGMENT=3,ACK=4,SEND=5,REPLY=6,WAIT_STOP=7;
 reg [2:0] state,next_state,bits;
 reg [7:0] shift;
 reg ack_active;
 (* ASYNC_REG="TRUE" *) reg [2:0] ck,da;
 wire rise=ck[2:1]==2'b01,fall=ck[2:1]==2'b10;
 wire start=da[2:1]==2'b10 && ck[2]&&ck[1];
 wire stop=da[2:1]==2'b01 && ck[2]&&ck[1];
 always @(posedge aclk) begin
   if(!aresetn) begin checking<=0;holdoff<=0;idx<=0;rejected<=0;sum<=0;end
   else if(checking) begin
     sum<=sum+probe;idx<=idx+1;
     if((idx[6:0]==127 && (sum+probe)!=8'd0) ||
        (idx<8 && probe!=BASE[8*idx+:8]) || (idx==126&&probe!=1) ||
        (idx==128&&probe!=2) || (idx==131 && probe[6:4]!=EXT[30:28])) begin
       checking<=0;rejected<=1;
     end else if(idx==255) begin checking<=0;holdoff<=HPD_CYCLES;end
   end else if(holdoff!=0) begin
     if(holdoff==1) begin
       if(state==IDLE||state==WAIT_STOP) begin bank<=!bank;holdoff<=0;end
     end else holdoff<=holdoff-1;
   end else if(commit) begin checking<=1;idx<=0;sum<=0;rejected<=0;end
   else if(we) begin
     if(bank) bank0[wr_addr]<=wr_data;else bank1[wr_addr]<=wr_data;
   end
 end
 always @(posedge aclk) begin
   ck<={ck[1:0],scl};da<={da[1:0],sda};
   if(!aresetn) begin
     ptr<=0;bits<=0;state<=IDLE;pull_low<=0;reads<=0;ack_active<=0;
   end else if(stop||start) begin
     state<=start?ADDR:IDLE;bits<=0;pull_low<=0;ack_active<=0;
   end else case(state)
    ADDR,OFFSET,SEGMENT: if(rise) begin
      shift<={shift[6:0],da[1]};bits<=bits+1;
      if(bits==7) begin
        state<=ACK;ack_active<=0;
        if(state==ADDR) case({shift[6:0],da[1]})
          8'ha0: next_state<=OFFSET;
          8'ha1: next_state<=SEND;
          8'h60: next_state<=SEGMENT;
          default: state<=WAIT_STOP;
        endcase
        else begin
          next_state<=WAIT_STOP;
          if(state==OFFSET) ptr<={shift[6:0],da[1]};
          else if({shift[6:0],da[1]}!=0) state<=WAIT_STOP;
        end
      end
    end
    ACK: if(fall) begin
      if(!ack_active) begin pull_low<=1;ack_active<=1;end
      else begin
        pull_low<=next_state==SEND && !tx[7];
        state<=next_state;bits<=0;
      end
    end
    SEND: if(fall) begin
      if(bits==7) begin
        state<=REPLY;ptr<=ptr+1;pull_low<=0;reads<=reads+1;bits<=0;
      end else begin bits<=bits+1;pull_low<=!tx[6-bits];end
    end
    REPLY: if(rise) begin
      if(!da[1]) begin state<=ACK;next_state<=SEND;ack_active<=1;end
      else state<=WAIT_STOP;
    end
    default: pull_low<=0;
   endcase
 end
endmodule
