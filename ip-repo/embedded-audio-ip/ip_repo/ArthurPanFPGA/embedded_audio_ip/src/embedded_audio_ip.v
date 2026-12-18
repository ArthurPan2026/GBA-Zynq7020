// SPDX-License-Identifier: CERN-OHL-W-2.0
`include "ea_regs.vh"
module embedded_audio_ip #(
 parameter integer CLOCK_SOURCE=1, RATE=48000, BITS=24, SLOT=32,
 DEPTH=32, ENABLE_TX=1, ENABLE_RX=1, ENABLE_MONITOR=1,
 RX_DEPTH=0, MON_DEPTH=0
)(
 (* X_INTERFACE_INFO="xilinx.com:signal:clock:1.0 aclk CLK",
 X_INTERFACE_PARAMETER="ASSOCIATED_BUSIF s_axi:s_axis_pcm_tx:m_axis_pcm_rx:m_axis_pcm_monitor, ASSOCIATED_RESET aresetn" *)
 input wire aclk, input wire aresetn, input wire audio_ref_clk,
 input wire [11:0] s_axi_awaddr, input wire [2:0] s_axi_awprot,
 input wire s_axi_awvalid, output wire s_axi_awready,
 input wire [31:0] s_axi_wdata, input wire [3:0] s_axi_wstrb,
 input wire s_axi_wvalid, output wire s_axi_wready,
 output reg [1:0] s_axi_bresp, output reg s_axi_bvalid, input wire s_axi_bready,
 input wire [11:0] s_axi_araddr, input wire [2:0] s_axi_arprot,
 input wire s_axi_arvalid, output wire s_axi_arready,
 output reg [31:0] s_axi_rdata, output reg [1:0] s_axi_rresp,
 output reg s_axi_rvalid, input wire s_axi_rready,
 input wire [47:0] s_axis_pcm_tx_tdata, input wire s_axis_pcm_tx_tvalid,
 output wire s_axis_pcm_tx_tready,
 output wire [47:0] m_axis_pcm_rx_tdata, output wire m_axis_pcm_rx_tvalid,
 input wire m_axis_pcm_rx_tready,
 output wire [47:0] m_axis_pcm_monitor_tdata, output wire m_axis_pcm_monitor_tvalid,
 input wire m_axis_pcm_monitor_tready,
 output wire mclk_out,bclk,tx_lrclk,rx_lrclk,tx_sdata,codec_muten,
 input wire rx_sdata, output wire sample_ce,irq, output wire [3:0] errors
);
 reg [7:0] control;
 reg [5:0] out_cfg;
 wire [31:0] out_status;
 wire [1:0] out_fault;
 wire out_valid,out_submit;
 wire [9:0] out_cmd;
 reg [15:0] gain,ceiling;
 reg [15:0] limited;
 always @(posedge aclk)
   if(!aresetn) limited<=32768;
   else limited<=gain<ceiling?gain:ceiling;
 wire [18:0] protection;
 wire [47:0] consumed;
 wire [31:0] blocks,rails,ms_l,ms_r;
 wire [23:0] meter_l,meter_r;
 wire up,played,captured;
 wire [3:0] fault;
 wire [15:0] tx_fill,rx_fill;
 ea_engine #(.CLOCK_SOURCE(CLOCK_SOURCE),.RATE(RATE),.BITS(BITS),.SLOT(SLOT),
   .DEPTH(DEPTH),.RX_DEPTH(RX_DEPTH),.MON_DEPTH(MON_DEPTH),
   .ENABLE_TX(ENABLE_TX),.ENABLE_RX(ENABLE_RX),.ENABLE_MONITOR(ENABLE_MONITOR))
   engine(aclk,aresetn,audio_ref_clk,control,limited,
   s_axis_pcm_tx_tdata,s_axis_pcm_tx_tvalid,s_axis_pcm_tx_tready,
   m_axis_pcm_rx_tdata,m_axis_pcm_rx_tvalid,m_axis_pcm_rx_tready,
   m_axis_pcm_monitor_tdata,m_axis_pcm_monitor_tvalid,m_axis_pcm_monitor_tready,
   mclk_out,bclk,tx_lrclk,rx_lrclk,tx_sdata,codec_muten,rx_sdata,
   sample_ce,up,played,captured,fault,tx_fill,rx_fill,protection,consumed,
   out_cfg,out_cmd,out_submit,out_valid,out_status,out_fault);
 ea_meter meter(aclk,up,played,consumed,blocks,rails,ms_l,ms_r,meter_l,meter_r);
 reg [11:0] addr;
 reg [31:0] data;
 reg [3:0] strobes,pending,mask;
 reg got_addr,got_data,was_up;
 assign out_cmd=data[9:0];
 assign out_submit=got_addr && got_data && addr==`EA_OUT_CMD && strobes==15 && data[31:10]==0;
 reg [31:0] epoch,seq;
 reg [63:0] count[0:9],snapshot[0:9];
 reg [23:0] peak_l,peak_r,snap_l,snap_r;
 reg [63:0] gap;
 wire tx_fire=s_axis_pcm_tx_tvalid && s_axis_pcm_tx_tready;
 wire rx_fire=m_axis_pcm_rx_tvalid && m_axis_pcm_rx_tready;
 wire [8:0] events={rx_fire,tx_fire,fault[3] && !pending[3],fault[2:0],captured,played,sample_ce};
 assign s_axi_awready=aresetn && !got_addr && !s_axi_bvalid;
 assign s_axi_wready=aresetn && !got_data && !s_axi_bvalid;
 assign s_axi_arready=aresetn && !s_axi_rvalid;
 assign irq=|(pending & mask);
 assign errors=pending;
 function [23:0] magnitude(input [23:0] v);
   magnitude=v[23] ? -v:v;
 endfunction
 reg [23:0] left,right;
 reg check_peak;
 integer i;
 always @(posedge aclk) begin
   if(!aresetn) begin
     control<=0; out_cfg<=0; gain<=32768; ceiling<=32768; pending<=0; mask<=0; epoch<=0; seq<=0; was_up<=0;
     got_addr<=0; got_data<=0; s_axi_bvalid<=0; s_axi_bresp<=0;
     s_axi_rvalid<=0; s_axi_rresp<=0; s_axi_rdata<=0;
     peak_l<=0; peak_r<=0; snap_l<=0; snap_r<=0; gap<=0; check_peak<=0;
     for(i=0;i<10;i=i+1) begin count[i]<=0; snapshot[i]<=0; end
   end else begin
     was_up<=up;
     if(up && !was_up) epoch<=epoch+1'b1;
     pending<=pending | fault;
     for(i=0;i<9;i=i+1) if(events[i]) count[i]<=count[i]+1'b1;
     if(fault[0]) begin
       gap<=gap+1'b1;
       if(gap>=count[9]) count[9]<=gap+1'b1;
     end else if(sample_ce || !up) gap<=0;
     check_peak<=rx_fire;
     left<=magnitude(m_axis_pcm_rx_tdata[23:0]);
     right<=magnitude(m_axis_pcm_rx_tdata[47:24]);
     if(check_peak) begin
       if(left>peak_l) peak_l<=left;
       if(right>peak_r) peak_r<=right;
     end
     if(s_axi_bready) s_axi_bvalid<=0;
     if(s_axi_rready) s_axi_rvalid<=0;
     if(s_axi_awready && s_axi_awvalid) begin addr<=s_axi_awaddr; got_addr<=1; end
     if(s_axi_wready && s_axi_wvalid) begin
       data<=s_axi_wdata; strobes<=s_axi_wstrb; got_data<=1;
     end
     if(got_addr && got_data) begin
       got_addr<=0; got_data<=0; s_axi_bvalid<=1; s_axi_bresp<=0;
       case(addr)
         `EA_CONTROL: if(strobes[0]) control<=data[7:0];
         `EA_OUT_CFG: if(strobes==15 && !control[0] && data[31:6]==0) out_cfg<=data[5:0];
                      else s_axi_bresp<=2;
         `EA_OUT_CMD: if(!out_submit || !out_valid) s_axi_bresp<=2;
         `EA_CEILING: begin
           if(strobes[0]) ceiling[7:0]<=data[7:0];
           if(strobes[1]) ceiling[15:8]<=data[15:8];
         end
         `EA_GAIN: begin
           if(strobes[0]) gain[7:0]<=data[7:0];
           if(strobes[1]) gain[15:8]<=data[15:8];
         end
         `EA_IRQ_STATUS: if(strobes[0]) pending<=(pending & ~data[3:0]) | fault;
         `EA_IRQ_ENABLE: if(strobes[0]) mask<=data[3:0];
         `EA_SNAP: if(strobes==15) begin
           seq<=data;
           for(i=0;i<10;i=i+1) snapshot[i]<=count[i];
           snap_l<=peak_l; snap_r<=peak_r;
         end else s_axi_bresp<=2;
         default:s_axi_bresp<=2;
       endcase
     end
     if(s_axi_arready && s_axi_arvalid) begin
       s_axi_rvalid<=1; s_axi_rresp<=0;
       case(s_axi_araddr)
         `EA_ID: s_axi_rdata<=32'h45414950;
         `EA_ABI: s_axi_rdata<=32'h10000;
         `EA_BUILD: s_axi_rdata<=32'h00010001;
         `EA_CAPS: s_axi_rdata<=8|(ENABLE_MONITOR<<2)|(ENABLE_RX<<1)|ENABLE_TX;
         `EA_OUT_CFG: s_axi_rdata<={26'b0,out_cfg};
         `EA_OUT_STATUS: s_axi_rdata<=out_status;
         `EA_OUT_FAULT: s_axi_rdata<={30'b0,out_fault};
         `EA_CONTROL: s_axi_rdata<={24'b0,control};
         `EA_STATUS: s_axi_rdata<={30'b0,codec_muten,up};
         `EA_FORMAT: s_axi_rdata<=(SLOT<<8)|BITS;
         `EA_RATE: s_axi_rdata<=RATE;
         `EA_GAIN: s_axi_rdata<={16'b0,gain};
         `EA_CEILING: s_axi_rdata<={16'b0,ceiling};
         `EA_GUARD: s_axi_rdata<={13'b0,protection};
         `EA_DEPTH: s_axi_rdata<=DEPTH;
         `EA_BLOCKS: s_axi_rdata<=blocks;
         `EA_RAILS: s_axi_rdata<=rails;
         `EA_MS_L: s_axi_rdata<=ms_l;
         `EA_MS_R: s_axi_rdata<=ms_r;
         `EA_TX_PEAK_L: s_axi_rdata<={8'b0,meter_l};
         `EA_TX_PEAK_R: s_axi_rdata<={8'b0,meter_r};
         `EA_TX_FILL: s_axi_rdata<={16'b0,tx_fill};
         `EA_RX_FILL: s_axi_rdata<={16'b0,rx_fill};
         `EA_IRQ_STATUS: s_axi_rdata<={28'b0,pending};
         `EA_IRQ_ENABLE: s_axi_rdata<={28'b0,mask};
         `EA_SNAP: s_axi_rdata<=seq;
         `EA_EPOCH: s_axi_rdata<=epoch;
         `EA_PEAK_L: s_axi_rdata<={8'b0,snap_l};
         `EA_PEAK_R: s_axi_rdata<={8'b0,snap_r};
         default:begin
           s_axi_rdata<=0; s_axi_rresp<=2;
           for(i=0;i<10;i=i+1) begin
             if(s_axi_araddr==112+8*i) begin s_axi_rdata<=snapshot[i][31:0]; s_axi_rresp<=0; end
             if(s_axi_araddr==116+8*i) begin s_axi_rdata<=snapshot[i][63:32]; s_axi_rresp<=0; end
           end
         end
       endcase
     end
   end
 end
endmodule
