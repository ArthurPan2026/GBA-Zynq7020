// SPDX-License-Identifier: CERN-OHL-W-2.0
// Optional 100 MHz AXI-stream adapter. FIFO and FIR share aclk.
// One accepted sample is one signed stereo pair. Destination ticks are 48 kHz.
module ea_asrc48 #(
 parameter integer IN_HZ=48000,
 parameter integer TRACK=1,
 parameter ROM_FILE = (IN_HZ==32000)?"ea_32000.mem":
    (IN_HZ==44100)?"ea_44100.mem":(IN_HZ==48000)?"ea_48000.mem":
    (IN_HZ==88200)?"ea_88200.mem":(IN_HZ==96000)?"ea_96000.mem":
    (IN_HZ==176400)?"ea_176400.mem":"ea_192000.mem"
)(
 input wire aclk, aresetn, dst_ce,
 input wire [47:0] s_data, input wire s_valid, output wire s_ready,
 output reg [47:0] m_data, output reg m_valid, input wire m_ready,
 output wire [9:0] level, output reg active,
 output reg starvation, missed_tick, clipped,
 output wire signed [31:0] correction
);
 localparam integer TAPS=IN_HZ<=48000?64:IN_HZ<=96000?128:256;
 localparam integer LG=$clog2(TAPS), TARGET=TAPS+64;
 localparam signed [31:0] STEP=(64'd268435456*IN_HZ+24000)/48000;
 localparam signed [31:0] LIMIT=STEP/500;
 initial begin
   if (!(IN_HZ==32000 || IN_HZ==44100 || IN_HZ==48000 || IN_HZ==88200 ||
         IN_HZ==96000 || IN_HZ==176400 || IN_HZ==192000)) $error("unsupported IN_HZ");
 end
 reg [9:0] wr,rd;
 assign level=wr-rd;
 assign s_ready=aresetn && level<512;
 always @(posedge aclk) begin
   if(!aresetn) wr<=0;
   else if(s_valid && s_ready) wr<=wr+1'b1;
 end
 // Q16 filtered fill error. The proportional servo is clamped at +/-2000 ppm.
 // TRACK=0 retains the nominal ratio for a backpressure-controlled media source.
 reg signed [31:0] filtered;
 wire signed [31:0] err=$signed({1'b0,level})-TARGET;
 wire signed [31:0] rate_adjust=(filtered >>> 3) <<< (LG-6);
 assign correction=!TRACK ? 0 : rate_adjust>LIMIT ? LIMIT :
                   rate_adjust< -LIMIT ? -LIMIT : rate_adjust;
 reg [27:0] phase;
 wire [31:0] advance=STEP+correction+{4'b0,phase};
 reg [3:0] retire;
 reg [LG:0] index;
 reg [4:0] bank;
 reg [10:0] fraction;
 reg [3:0] state;
 localparam IDLE=0, MAC=1, DRAIN=2, SAVE=3, MIX=4, ROUND=5, SEND=6, DELTA=7;
 reg signed [27:0] delta_l,delta_r;
 wire signed [17:0] coef_q;
 wire [47:0] read_pair;
 wire signed [23:0] left_q=read_pair[23:0],right_q=read_pair[47:24];
 reg signed [41:0] prod_l,prod_r;
 reg signed [51:0] acc_l,acc_r;
 reg valid_q,valid_p;
 wire [5:0] row={1'b0,bank}+index[LG];
 wire [8:0] address=rd[8:0]+index[LG-1:0];
 xpm_memory_sprom #(
   .ADDR_WIDTH_A(LG+6),.READ_DATA_WIDTH_A(18),.MEMORY_SIZE(33*TAPS*18),
   .MEMORY_PRIMITIVE("block"),.READ_LATENCY_A(1),.MEMORY_INIT_FILE(ROM_FILE)
 ) table_rom(.clka(aclk),.ena(state==MAC),.addra({row,index[LG-1:0]}),
   .douta(coef_q),.rsta(1'b0),.regcea(1'b1),.sleep(1'b0),
   .injectsbiterra(1'b0),.injectdbiterra(1'b0),.sbiterra(),.dbiterra());
 xpm_memory_sdpram #(
   .ADDR_WIDTH_A(9),.ADDR_WIDTH_B(9),.WRITE_DATA_WIDTH_A(48),
   .BYTE_WRITE_WIDTH_A(48),.READ_DATA_WIDTH_B(48),.MEMORY_SIZE(512*48),
   .CLOCKING_MODE("common_clock"),.MEMORY_PRIMITIVE("block"),
   .READ_LATENCY_B(1),.USE_MEM_INIT(0)
 ) ring(.clka(aclk),.clkb(aclk),.ena(s_ready && s_valid),.wea(1'b1),
   .addra(wr[8:0]),.dina(s_data),.enb(state==MAC),.addrb(address),.doutb(read_pair),
   .rstb(1'b0),.regceb(1'b1),.sleep(1'b0),.injectsbiterra(1'b0),
   .injectdbiterra(1'b0),.sbiterrb(),.dbiterrb());
 always @(posedge aclk) begin
   prod_l<=left_q*coef_q;
   prod_r<=right_q*coef_q;
   valid_q<=aresetn && state==MAC;
   valid_p<=aresetn && valid_q;
 end
 reg signed [27:0] first_l,first_r;
 reg signed [39:0] mix_l,mix_r;
 reg signed [28:0] result_l,result_r;
 wire signed [27:0] sum_l=(acc_l+65536)>>>17;
 wire signed [27:0] sum_r=(acc_r+65536)>>>17;
 function automatic signed [23:0] sat(input signed [28:0] x);
   sat=x>8388607?24'h7fffff:x< -8388608?24'h800000:x[23:0];
 endfunction
 always @(posedge aclk) begin
   if(!aresetn) begin
     rd<=0; state<=IDLE; phase<=0; active<=0; m_valid<=0; m_data<=0;
     filtered<=0; missed_tick<=0; starvation<=0; clipped<=0;
     index<=0; bank<=0; acc_l<=0; acc_r<=0;
   end else begin
     if(m_valid && m_ready) m_valid<=0;
     if(dst_ce && (state!=IDLE || (m_valid && !m_ready))) missed_tick<=1;
     if(valid_p) begin acc_l<=acc_l+prod_l; acc_r<=acc_r+prod_r; end
     case(state)
       IDLE: if(dst_ce && (!m_valid || m_ready)) begin
         if(level >= (active ? TAPS : TARGET)) begin
           active<=1; state<=MAC; index<=0; acc_l<=0; acc_r<=0;
           bank<=phase[27:23]; fraction<=phase[22:12];
           phase<=advance[27:0]; retire<=advance[31:28];
           filtered<=filtered+(((err<<<16)-filtered)>>>8);
         end else begin
           if(active) starvation<=1;
           active<=0; filtered<=0; phase<=0;
           m_valid<=1; m_data<=0;
         end
       end
       MAC: begin
         index<=index+1'b1;
         if(&index[LG-1:0]) state<=DRAIN;
       end
       DRAIN: if(!valid_q && !valid_p) state<=SAVE;
       SAVE: if(index[LG]) begin
         first_l<=sum_l; first_r<=sum_r; acc_l<=0; acc_r<=0; state<=MAC;
       end else state<=DELTA;
       DELTA: begin
         delta_l<=sum_l-first_l; delta_r<=sum_r-first_r;
         state<=MIX;
       end
       MIX: begin
         mix_l<=delta_l*$signed({1'b0,fraction});
         mix_r<=delta_r*$signed({1'b0,fraction});
         state<=ROUND;
       end
       ROUND: begin
         result_l<=first_l+((mix_l+1024)>>>11);
         result_r<=first_r+((mix_r+1024)>>>11);
         state<=SEND;
       end
       SEND: begin
         m_data<={sat(result_r),sat(result_l)}; m_valid<=1;
         if(result_l>8388607 || result_l< -8388608 ||
            result_r>8388607 || result_r< -8388608) clipped<=1;
         rd<=rd+retire; state<=IDLE;
       end
       default: state<=IDLE;
     endcase
   end
 end
endmodule
