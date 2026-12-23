`timescale 1ns/1ps
// EmbeddedVideoIP 单一 PL+PS composite 顶层。
module embedded_video_ip_top #(
  parameter integer DIRECTION = 0,
  parameter integer RX_ENABLE_YCC = 1,
  parameter integer MAX_INPUT_WIDTH = 1920,
  parameter integer MAX_INPUT_HEIGHT = 1080,
  parameter integer AXI_ADDR_WIDTH = 12,
  parameter integer SUPPORTED_VICS = 511,
  parameter integer DVI_ONLY = 0,
  parameter integer ENABLE_HDMI_AUDIO = 0,
  parameter integer AUDIO_SAMPLE_RATE_HZ = 48000,
  parameter integer EXTERNAL_AUDIO_REF = 0,
  parameter integer MANAGED_AUDIO = 0,
  parameter integer AUDIO_REALTIME = 0,
  parameter integer AUDIO_STOP_ON_LOSS = 0,
  parameter integer AUDIO_TAGGED = 0,
  parameter integer COLORIMETRY = 0,
  parameter integer YCC_RANGE = 0
) (
  input wire aclk,
  input wire aresetn,
  input wire hdmi_ref_clk,

  input wire [23:0] s_axis_video_tdata,
  input wire s_axis_video_tvalid,
  output wire s_axis_video_tready,
  input wire s_axis_video_tuser,
  input wire s_axis_video_tlast,

  input wire audio_pcm_clk,
  input wire audio_ref_ce,
  input wire audio_ref_valid,
  input wire audio_sync_ack,
  output wire audio_sync_req,
  input wire [31:0] s_axis_audio_pcm_tuser,
  input wire [47:0] s_axis_audio_pcm_tdata,
  input wire s_axis_audio_pcm_tvalid,
  output wire s_axis_audio_pcm_tready,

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

  output wire tmds_tx_clk_p,
  output wire tmds_tx_clk_n,
  output wire [2:0] tmds_tx_data_p,
  output wire [2:0] tmds_tx_data_n,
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
  generate
    if (DIRECTION == 0) begin : g_tx
      evip_tx #(
      .MANAGED_AUDIO(MANAGED_AUDIO),.AUDIO_REALTIME(AUDIO_REALTIME),.AUDIO_STOP_ON_LOSS(AUDIO_STOP_ON_LOSS),.AUDIO_TAGGED(AUDIO_TAGGED),
      .EXTERNAL_AUDIO_REF(EXTERNAL_AUDIO_REF),
      .MAX_INPUT_WIDTH(MAX_INPUT_WIDTH),
      .MAX_INPUT_HEIGHT(MAX_INPUT_HEIGHT),
      .AXI_ADDR_WIDTH(AXI_ADDR_WIDTH),
      .SUPPORTED_VICS(SUPPORTED_VICS),
      .DVI_ONLY(DVI_ONLY),
      .ENABLE_HDMI_AUDIO(ENABLE_HDMI_AUDIO),
      .AUDIO_SAMPLE_RATE_HZ(AUDIO_SAMPLE_RATE_HZ),
      .COLORIMETRY(COLORIMETRY),
      .YCC_RANGE(YCC_RANGE)
      ) tx (
      .audio_ref_valid(audio_ref_valid),.audio_sync_ack(audio_sync_ack),
      .audio_sync_req(audio_sync_req),.s_axis_audio_pcm_tuser(s_axis_audio_pcm_tuser),
      .audio_ref_ce(audio_ref_ce),
      .aclk(aclk),
      .aresetn(aresetn),
      .hdmi_ref_clk(hdmi_ref_clk),
      .s_axis_video_tdata(s_axis_video_tdata),
      .s_axis_video_tvalid(s_axis_video_tvalid),
      .s_axis_video_tready(s_axis_video_tready),
      .s_axis_video_tuser(s_axis_video_tuser),
      .s_axis_video_tlast(s_axis_video_tlast),
      .audio_pcm_clk(audio_pcm_clk),
      .s_axis_audio_pcm_tdata(s_axis_audio_pcm_tdata),
      .s_axis_audio_pcm_tvalid(s_axis_audio_pcm_tvalid),
      .s_axis_audio_pcm_tready(s_axis_audio_pcm_tready),
      .s_axi_awaddr(s_axi_awaddr),
      .s_axi_awvalid(s_axi_awvalid),
      .s_axi_awready(s_axi_awready),
      .s_axi_wdata(s_axi_wdata),
      .s_axi_wstrb(s_axi_wstrb),
      .s_axi_wvalid(s_axi_wvalid),
      .s_axi_wready(s_axi_wready),
      .s_axi_bresp(s_axi_bresp),
      .s_axi_bvalid(s_axi_bvalid),
      .s_axi_bready(s_axi_bready),
      .s_axi_araddr(s_axi_araddr),
      .s_axi_arvalid(s_axi_arvalid),
      .s_axi_arready(s_axi_arready),
      .s_axi_rdata(s_axi_rdata),
      .s_axi_rresp(s_axi_rresp),
      .s_axi_rvalid(s_axi_rvalid),
      .s_axi_rready(s_axi_rready),
      .tmds_tx_clk_p(tmds_tx_clk_p),
      .tmds_tx_clk_n(tmds_tx_clk_n),
      .tmds_tx_data_p(tmds_tx_data_p),
      .tmds_tx_data_n(tmds_tx_data_n)
      );
      assign rx_ddc_sda = 1'bz;
      assign rx_hpd = 0;
      assign rx_irq = 0;
      assign m_axis_video_tdata = 0;
      assign m_axis_video_tvalid = 0;
      assign m_axis_video_tuser = 0;
      assign m_axis_video_tlast = 0;
      assign m_axis_audio_pcm_tdata = 0;
      assign m_axis_audio_pcm_tvalid = 0;
      assign rx_audio_ref_ce = 0;
      assign rx_audio_ref_valid = 0;
    end else begin : g_rx
      evip_rx #(.AXI_ADDR_WIDTH(AXI_ADDR_WIDTH),.AUDIO(ENABLE_HDMI_AUDIO && !DVI_ONLY),
        .YCC(RX_ENABLE_YCC && !DVI_ONLY)) rx (
      .aclk(aclk),
      .aresetn(aresetn),
      .s_axi_awaddr(s_axi_awaddr),
      .s_axi_awvalid(s_axi_awvalid),
      .s_axi_awready(s_axi_awready),
      .s_axi_wdata(s_axi_wdata),
      .s_axi_wstrb(s_axi_wstrb),
      .s_axi_wvalid(s_axi_wvalid),
      .s_axi_wready(s_axi_wready),
      .s_axi_bresp(s_axi_bresp),
      .s_axi_bvalid(s_axi_bvalid),
      .s_axi_bready(s_axi_bready),
      .s_axi_araddr(s_axi_araddr),
      .s_axi_arvalid(s_axi_arvalid),
      .s_axi_arready(s_axi_arready),
      .s_axi_rdata(s_axi_rdata),
      .s_axi_rresp(s_axi_rresp),
      .s_axi_rvalid(s_axi_rvalid),
      .s_axi_rready(s_axi_rready),
      .rx_ref_clk(rx_ref_clk),
      .rx_axis_clk(rx_axis_clk),
      .tmds_rx_clk_p(tmds_rx_clk_p),
      .tmds_rx_clk_n(tmds_rx_clk_n),
      .tmds_rx_data_p(tmds_rx_data_p),
      .tmds_rx_data_n(tmds_rx_data_n),
      .rx_ddc_scl(rx_ddc_scl),
      .rx_ddc_sda(rx_ddc_sda),
      .rx_hpd(rx_hpd),
      .rx_irq(rx_irq),
      .m_axis_video_tdata(m_axis_video_tdata),
      .m_axis_video_tvalid(m_axis_video_tvalid),
      .m_axis_video_tready(m_axis_video_tready),
      .m_axis_video_tuser(m_axis_video_tuser),
      .m_axis_video_tlast(m_axis_video_tlast),
      .m_axis_audio_pcm_tdata(m_axis_audio_pcm_tdata),
      .m_axis_audio_pcm_tvalid(m_axis_audio_pcm_tvalid),
      .m_axis_audio_pcm_tready(m_axis_audio_pcm_tready),
      .rx_audio_ref_ce(rx_audio_ref_ce), .rx_audio_ref_valid(rx_audio_ref_valid)
      );
      assign s_axis_audio_pcm_tready=0;
      assign audio_sync_req=0;
      assign s_axis_video_tready=0;
      assign tmds_tx_clk_p=0;
      assign tmds_tx_clk_n=0;
      assign tmds_tx_data_p=0;
      assign tmds_tx_data_n=0;
    end
  endgenerate
endmodule
