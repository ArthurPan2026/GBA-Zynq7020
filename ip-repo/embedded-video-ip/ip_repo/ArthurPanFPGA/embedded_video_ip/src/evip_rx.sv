`timescale 1ns/1ps
module evip_rx #(parameter AXI_ADDR_WIDTH=12, AUDIO=1,YCC=1)(
  input wire aclk,
  input wire aresetn,
  input wire [AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
  input wire s_axi_awvalid,
  output wire s_axi_awready,
  input wire [31:0] s_axi_wdata,
  input wire [3:0] s_axi_wstrb,
  input wire s_axi_wvalid,
  output wire s_axi_wready,
  output wire [1:0] s_axi_bresp,
  output wire s_axi_bvalid,
  input wire s_axi_bready,
  input wire [AXI_ADDR_WIDTH-1:0] s_axi_araddr,
  input wire s_axi_arvalid,
  output wire s_axi_arready,
  output wire [31:0] s_axi_rdata,
  output wire [1:0] s_axi_rresp,
  output wire s_axi_rvalid,
  input wire s_axi_rready,
  input wire rx_ref_clk,
  input wire rx_axis_clk,
  input wire tmds_rx_clk_p,
  input wire tmds_rx_clk_n,
  input wire [2:0] tmds_rx_data_p,
  input wire [2:0] tmds_rx_data_n,
  input wire rx_ddc_scl,
  inout wire rx_ddc_sda,
  output wire rx_hpd,
  output wire rx_irq,
  output wire [23:0] m_axis_video_tdata,
  output wire m_axis_video_tvalid,
  input wire m_axis_video_tready,
  output wire m_axis_video_tuser,
  output wire m_axis_video_tlast,
  output wire [47:0] m_axis_audio_pcm_tdata,
  output wire m_axis_audio_pcm_tvalid,
  input wire m_axis_audio_pcm_tready,
  output wire rx_audio_ref_ce,rx_audio_ref_valid
);
  wire pixel_clk,pixel_rst,locked,calibrated;
  wire [29:0] words;
  wire [2:0] aligned;
  wire [14:0] taps;
  wire [17:0] clock_khz;
  wire [383:0] status;
  wire [406:0] snapshot;
  reg [1:0] control;
  evip_rx_phy phy(aclk,aresetn&&!control[0],rx_ref_clk,tmds_rx_clk_p,tmds_rx_clk_n,
    tmds_rx_data_p,tmds_rx_data_n,pixel_clk,pixel_rst,words,aligned,taps,clock_khz,locked,calibrated);
  evip_rx_stream #(.AUDIO(AUDIO),.YCC(YCC)) stream(
    pixel_clk,pixel_rst||!(&aligned),rx_axis_clk,aresetn,words,
    m_axis_video_tdata,m_axis_video_tvalid,m_axis_video_tuser,m_axis_video_tlast,m_axis_video_tready,
    m_axis_audio_pcm_tdata,m_axis_audio_pcm_tvalid,m_axis_audio_pcm_tready,status,
    rx_audio_ref_ce,rx_audio_ref_valid,aclk);
  (* ASYNC_REG="TRUE" *) reg [1:0] ref_sync;
  always @(posedge aclk)
    if(!aresetn) ref_sync<=0;
    else ref_sync<={ref_sync[0],rx_audio_ref_valid};
  // Handshake publishes coherent status even during asynchronous mode changes.
  reg send=0;
  wire ack;
  always @(posedge pixel_clk) if(ack) send<=0; else if(!pixel_rst) send<=1;
  xpm_cdc_handshake #(.WIDTH(407),.DEST_EXT_HSK(0)) stats_cdc(
    .src_clk(pixel_clk),.src_in({5'd0,taps,aligned,status}),.src_send(send),.src_rcv(ack),
    .dest_clk(aclk),.dest_out(snapshot),.dest_ack(1'b0));
  (* ASYNC_REG="TRUE" *) reg [1:0] lock_meta,lock_sync;
  reg [11:0] aw;
  reg [31:0] wdata,rdata,events,mask;
  reg [3:0] strb;
  reg have_addr,have_data,bvalid,rvalid;
  reg [2:0] rd_phase,wr_phase;
  wire write=have_addr&&have_data&&!bvalid&&wr_phase==0;
  wire [11:0] ar=s_axi_araddr[11:0];
  wire [7:0] live,shadow;
  reg [31:0] live_word,shadow_word;
  reg [7:0] edid_addr;
  reg read_shadow;
  wire edid_read=rd_phase!=0;
  wire edid_write=wr_phase!=0;
  wire [1:0] byte_idx=wr_phase[1:0]-1'b1;
  wire sda_low,busy,rejected;
  wire [31:0] reads;
  wire sda_in;
  IOBUF sda_pad(.IO(rx_ddc_sda),.I(1'b0),.O(sda_in),.T(!sda_low));
  evip_rx_edid #(.AUDIO(AUDIO),.YCC(YCC)) edid(
    aclk,aresetn,rx_ddc_scl,sda_in,sda_low,rx_hpd,
    {aw[7:2],byte_idx},wdata[8*byte_idx+:8],edid_write&&strb[byte_idx],
    write&&strb[0]&&aw==12'h004&&wdata[2],control[1],
    edid_addr,live,shadow,rejected,busy,reads);
  assign s_axi_awready=!have_addr&&!bvalid;
  assign s_axi_wready=!have_data&&!bvalid;
  assign s_axi_bresp=0;
  assign s_axi_bvalid=bvalid;
  assign s_axi_arready=!rvalid&&!edid_read;
  assign s_axi_rvalid=rvalid;
  assign s_axi_rdata=rdata;
  assign s_axi_rresp=0;
  assign rx_irq=|(events&mask);
  reg [31:0] prev_drop,prev_errors;
  reg prev_lock;
  wire [31:0] pending={28'd0,rejected,prev_errors!=snapshot[287:256],
                        prev_drop!=snapshot[127:96],prev_lock!=lock_sync[0]};
  always @(posedge aclk) begin
    lock_meta<={calibrated,locked};lock_sync<=lock_meta;
    prev_lock<=lock_sync[0];prev_drop<=snapshot[127:96];prev_errors<=snapshot[287:256];
    events<=events|pending;
    if(!aresetn) begin
      rd_phase<=0;wr_phase<=0;have_addr<=0;have_data<=0;bvalid<=0;rvalid<=0;events<=0;mask<=0;control<=0;rdata<=0;
    end else begin
      if(s_axi_awready&&s_axi_awvalid) begin aw<=s_axi_awaddr[11:0];have_addr<=1;end
      if(s_axi_wready&&s_axi_wvalid) begin wdata<=s_axi_wdata;strb<=s_axi_wstrb;have_data<=1;end
      if(bvalid&&s_axi_bready) bvalid<=0;
      if(edid_write) begin
        if(wr_phase==4) begin wr_phase<=0;have_addr<=0;have_data<=0;bvalid<=1;end
        else wr_phase<=wr_phase+1;
      end
      if(write && aw[11:8]==2) wr_phase<=1;
      else if(write) begin
        have_addr<=0;have_data<=0;bvalid<=1;
        if(strb[0]) case(aw)
          'h004: control<=wdata[1:0];
          'h00c: events<=(events&~wdata)|pending;
          'h010: mask<=wdata[3:0];
          default: ;
        endcase
      end
      if(rvalid&&s_axi_rready) rvalid<=0;
      if(edid_read) begin
        edid_addr<=edid_addr+1;
        rd_phase<=rd_phase+1;
        live_word<={live,live_word[31:8]};shadow_word<={shadow,shadow_word[31:8]};
        if(rd_phase==4) begin
          rvalid<=1;rd_phase<=0;
          rdata<=read_shadow?{shadow,shadow_word[31:8]}:{live,live_word[31:8]};
        end
      end
      if(s_axi_arvalid&&s_axi_arready && (ar[11:8]==1||ar[11:8]==2)) begin
        edid_addr<={ar[7:2],2'b0};rd_phase<=1;read_shadow<=ar[9];
      end else if(s_axi_arvalid&&s_axi_arready) begin
        rvalid<=1;
        case(ar)
          'h000: rdata<=32'h45560300;
          'h004: rdata<=control;
          'h008: rdata<={24'd0,snapshot[386:384],rejected,busy,rx_hpd,lock_sync};
          'h00c: rdata<=events;
          'h010: rdata<=mask;
          'h014: rdata<=reads;
          'h040: rdata<=clock_khz;
          'h044: rdata<=snapshot[401:387];
          'h048: rdata<={31'b0,ref_sync[1]};
          'h80: rdata<=snapshot[31:0];
          'h84: rdata<=snapshot[63:32];
          'h88: rdata<=snapshot[95:64];
          'h8c: rdata<=snapshot[127:96];
          'h90: rdata<=snapshot[159:128];
          'h94: rdata<=snapshot[191:160];
          'h98: rdata<=snapshot[223:192];
          'h9c: rdata<=snapshot[255:224];
          'ha0: rdata<=snapshot[287:256];
          'ha4: rdata<=snapshot[319:288];
          'ha8: rdata<=snapshot[351:320];
          'hac: rdata<=snapshot[383:352];
          default: rdata<=0;
        endcase
      end
    end
  end
endmodule
