`timescale 1ns/1ps
`include "ps_pl_contract_generated.vh"

// Zynq GBA 顶层全通路快速集成与切卡防残留验证测试台（覆盖 AXI-Lite/DDR/CDC/BIOS/音频/帧抓取/热切卡复位）
module tb_zynq_gba_top_smoke;
  localparam logic [31:0] DDR_BASE = 32'h1000_0000;
  localparam int ROM_WORDS   = 256;
  localparam int EWRAM_WORDS = 256;

  // 寄存器偏移常量
  localparam logic [11:0] REG_CTRL            = 12'h000;
  localparam logic [11:0] REG_KEYS            = 12'h004;
  localparam logic [11:0] REG_MAX_PAK_ADDR    = 12'h008;
  localparam logic [11:0] REG_CYCLE_PRECALC   = 12'h00C;
  localparam logic [11:0] REG_COMMIT          = 12'h014;
  localparam logic [11:0] REG_SW_RESET        = 12'h020;
  localparam logic [11:0] REG_FB_CAP_SEQ      = 12'h0AC;
  localparam logic [11:0] REG_BIOS_WR_ADDR    = 12'h0B4;
  localparam logic [11:0] REG_BIOS_WR_DATA    = 12'h0B8;
  localparam logic [11:0] REG_BIOS_WR_REQ     = 12'h0BC;
  localparam logic [11:0] REG_BIOS_WR_ACK     = 12'h0C0;
  localparam logic [11:0] REG_SENSOR_INPUT    = 12'h0E0;
  localparam logic [11:0] REG_DDR_ATOM_STAT   = 12'h12C;

  // 时钟与复位：clk_100 = 100 MHz，s_axi_aclk = 50 MHz（真实异源跨域）
  logic clk_100 = 1'b0;
  logic s_axi_aclk = 1'b0;
  logic rst_n = 1'b0;
  logic s_axi_aresetn = 1'b0;
  logic test_done = 1'b0;

  always #5  clk_100    = test_done ? 1'b0 : ~clk_100;
  always #10 s_axi_aclk = test_done ? 1'b0 : ~s_axi_aclk;

  // AXI4-Lite Master 信号
  logic [11:0] s_axi_awaddr  = '0;
  logic [2:0]  s_axi_awprot  = '0;
  logic        s_axi_awvalid = 1'b0;
  logic        s_axi_awready;
  logic [31:0] s_axi_wdata   = '0;
  logic [3:0]  s_axi_wstrb   = 4'hF;
  logic        s_axi_wvalid  = 1'b0;
  logic        s_axi_wready;
  logic [1:0]  s_axi_bresp;
  logic        s_axi_bvalid;
  logic        s_axi_bready  = 1'b0;
  logic [11:0] s_axi_araddr  = '0;
  logic [2:0]  s_axi_arprot  = '0;
  logic        s_axi_arvalid = 1'b0;
  logic        s_axi_arready;
  logic [31:0] s_axi_rdata;
  logic [1:0]  s_axi_rresp;
  logic        s_axi_rvalid;
  logic        s_axi_rready  = 1'b0;

  // Frame Capture BRAM Port B 信号
  logic        fb_cap_bram_en   = 1'b0;
  logic [3:0]  fb_cap_bram_we   = 4'h0;
  logic [17:0] fb_cap_bram_addr = 18'd0;
  logic [31:0] fb_cap_bram_din  = 32'd0;
  logic [31:0] fb_cap_bram_dout;

  // M_AXI 64-bit DDR3 接口信号
  logic [31:0] M_AXI_AWADDR;
  logic [7:0]  M_AXI_AWLEN;
  logic [2:0]  M_AXI_AWSIZE;
  logic [1:0]  M_AXI_AWBURST;
  logic        M_AXI_AWVALID;
  logic        M_AXI_AWREADY = 1'b0;
  logic [63:0] M_AXI_WDATA;
  logic [7:0]  M_AXI_WSTRB;
  logic        M_AXI_WLAST;
  logic        M_AXI_WVALID;
  logic        M_AXI_WREADY  = 1'b0;
  logic [1:0]  M_AXI_BRESP   = 2'b00;
  logic        M_AXI_BVALID  = 1'b0;
  logic        M_AXI_BREADY;

  logic [31:0] M_AXI_ARADDR;
  logic [7:0]  M_AXI_ARLEN;
  logic [2:0]  M_AXI_ARSIZE;
  logic [1:0]  M_AXI_ARBURST;
  logic        M_AXI_ARVALID;
  logic        M_AXI_ARREADY = 1'b0;
  logic [63:0] M_AXI_RDATA   = 64'd0;
  logic [1:0]  M_AXI_RRESP   = 2'b00;
  logic        M_AXI_RLAST   = 1'b0;
  logic        M_AXI_RVALID  = 1'b0;
  logic        M_AXI_RREADY;

  // 音频 / 板级 I/O / IRQ 监视信号
  logic        audio_pcm_tvalid;
  logic [47:0] audio_pcm_tdata;
  // Model the 48 kHz frame feedback from the separate audio IP on FCLK1.
  logic [12:0] pcm_phase;
  wire pcm_tick = pcm_phase >= 13'd6247;
  always @(posedge clk_100)
    if (!rst_n) pcm_phase <= 0;
    else pcm_phase <= pcm_tick ? pcm_phase - 13'd6247 : pcm_phase + 13'd3;
  logic [3:0]  leds;
  logic        irq;

  // DDR 内部模拟空间：ROM A / ROM B 与 EWRAM
  logic [31:0] rom_a_mem [0:ROM_WORDS-1];
  logic [31:0] rom_b_mem [0:ROM_WORDS-1];
  logic [31:0] ewram_mem [0:EWRAM_WORDS-1];
  logic        rom_bank_sel = 1'b0;

  int unsigned audio_nz_cnt = 0;

  // 实例化真实 zynq_gba_top
  zynq_gba_top #(
    .G_DDR_BASE     (DDR_BASE),
    .G_ENABLE_DEBUG (1'b1)
  ) dut (
    .clk_100          (clk_100),
    .rst_n            (rst_n),
    .s_axi_aclk       (s_axi_aclk),
    .s_axi_aresetn    (s_axi_aresetn),
    .s_axi_awaddr     (s_axi_awaddr),
    .s_axi_awprot     (s_axi_awprot),
    .s_axi_awvalid    (s_axi_awvalid),
    .s_axi_awready    (s_axi_awready),
    .s_axi_wdata      (s_axi_wdata),
    .s_axi_wstrb      (s_axi_wstrb),
    .s_axi_wvalid     (s_axi_wvalid),
    .s_axi_wready     (s_axi_wready),
    .s_axi_bresp      (s_axi_bresp),
    .s_axi_bvalid     (s_axi_bvalid),
    .s_axi_bready     (s_axi_bready),
    .s_axi_araddr     (s_axi_araddr),
    .s_axi_arprot     (s_axi_arprot),
    .s_axi_arvalid    (s_axi_arvalid),
    .s_axi_arready    (s_axi_arready),
    .s_axi_rdata      (s_axi_rdata),
    .s_axi_rresp      (s_axi_rresp),
    .s_axi_rvalid     (s_axi_rvalid),
    .s_axi_rready     (s_axi_rready),
    .fb_cap_bram_clk  (s_axi_aclk),
    .fb_cap_bram_rst  (~s_axi_aresetn),
    .fb_cap_bram_en   (fb_cap_bram_en),
    .fb_cap_bram_we   (fb_cap_bram_we),
    .fb_cap_bram_addr (fb_cap_bram_addr),
    .fb_cap_bram_din  (fb_cap_bram_din),
    .fb_cap_bram_dout (fb_cap_bram_dout),
    .M_AXI_AWADDR     (M_AXI_AWADDR),
    .M_AXI_AWLEN      (M_AXI_AWLEN),
    .M_AXI_AWSIZE     (M_AXI_AWSIZE),
    .M_AXI_AWBURST    (M_AXI_AWBURST),
    .M_AXI_AWVALID    (M_AXI_AWVALID),
    .M_AXI_AWREADY    (M_AXI_AWREADY),
    .M_AXI_WDATA      (M_AXI_WDATA),
    .M_AXI_WSTRB      (M_AXI_WSTRB),
    .M_AXI_WLAST      (M_AXI_WLAST),
    .M_AXI_WVALID     (M_AXI_WVALID),
    .M_AXI_WREADY     (M_AXI_WREADY),
    .M_AXI_BRESP      (M_AXI_BRESP),
    .M_AXI_BVALID     (M_AXI_BVALID),
    .M_AXI_BREADY     (M_AXI_BREADY),
    .M_AXI_ARADDR     (M_AXI_ARADDR),
    .M_AXI_ARLEN      (M_AXI_ARLEN),
    .M_AXI_ARSIZE     (M_AXI_ARSIZE),
    .M_AXI_ARBURST    (M_AXI_ARBURST),
    .M_AXI_ARVALID    (M_AXI_ARVALID),
    .M_AXI_ARREADY    (M_AXI_ARREADY),
    .M_AXI_RDATA      (M_AXI_RDATA),
    .M_AXI_RRESP      (M_AXI_RRESP),
    .M_AXI_RLAST      (M_AXI_RLAST),
    .M_AXI_RVALID     (M_AXI_RVALID),
    .M_AXI_RREADY     (M_AXI_RREADY),
    .audio_sample_ce  (pcm_tick),
    .audio_errors     (4'b0),
    .audio_pcm_tdata  (audio_pcm_tdata),
    .audio_pcm_tvalid (audio_pcm_tvalid),
    .audio_pcm_tready (1'b1),
    .btns             (4'b0000),
    .sws              (4'b0000),
    .leds             (leds),
    .irq              (irq)
  );

  // 初始化 ROM A、ROM B 与 EWRAM
  initial begin
    for (int i = 0; i < ROM_WORDS; i++) begin
      rom_a_mem[i] = 32'h0000_0000;
      rom_b_mem[i] = 32'h0000_0000;
    end
    for (int i = 0; i < EWRAM_WORDS; i++) begin
      ewram_mem[i] = 32'h0000_0000;
    end
    rom_a_mem[0] = 32'hEA00003E;
    rom_a_mem[1] = 32'h00000000;
    rom_a_mem[2] = 32'h00000000;
    rom_a_mem[3] = 32'h00000000;
    rom_a_mem[4] = 32'h00000000;
    rom_a_mem[5] = 32'h00000000;
    rom_a_mem[6] = 32'h00000000;
    rom_a_mem[7] = 32'h00000000;
    rom_a_mem[8] = 32'h00000000;
    rom_a_mem[9] = 32'h00000000;
    rom_a_mem[10] = 32'h00000000;
    rom_a_mem[11] = 32'h00000000;
    rom_a_mem[12] = 32'h00000000;
    rom_a_mem[13] = 32'h00000000;
    rom_a_mem[14] = 32'h00000000;
    rom_a_mem[15] = 32'h00000000;
    rom_a_mem[16] = 32'h00000000;
    rom_a_mem[17] = 32'h00000000;
    rom_a_mem[18] = 32'h00000000;
    rom_a_mem[19] = 32'h00000000;
    rom_a_mem[20] = 32'h00000000;
    rom_a_mem[21] = 32'h00000000;
    rom_a_mem[22] = 32'h00000000;
    rom_a_mem[23] = 32'h00000000;
    rom_a_mem[24] = 32'h00000000;
    rom_a_mem[25] = 32'h00000000;
    rom_a_mem[26] = 32'h00000000;
    rom_a_mem[27] = 32'h00000000;
    rom_a_mem[28] = 32'h00000000;
    rom_a_mem[29] = 32'h00000000;
    rom_a_mem[30] = 32'h00000000;
    rom_a_mem[31] = 32'h00000000;
    rom_a_mem[32] = 32'h00000000;
    rom_a_mem[33] = 32'h00000000;
    rom_a_mem[34] = 32'h00000000;
    rom_a_mem[35] = 32'h00000000;
    rom_a_mem[36] = 32'h00000000;
    rom_a_mem[37] = 32'h00000000;
    rom_a_mem[38] = 32'h00000000;
    rom_a_mem[39] = 32'h00000000;
    rom_a_mem[40] = 32'h00000000;
    rom_a_mem[41] = 32'h00000000;
    rom_a_mem[42] = 32'h00000000;
    rom_a_mem[43] = 32'h00000000;
    rom_a_mem[44] = 32'h00000000;
    rom_a_mem[45] = 32'h00000000;
    rom_a_mem[46] = 32'h00000000;
    rom_a_mem[47] = 32'h00000000;
    rom_a_mem[48] = 32'h00000000;
    rom_a_mem[49] = 32'h00000000;
    rom_a_mem[50] = 32'h00000000;
    rom_a_mem[51] = 32'h00000000;
    rom_a_mem[52] = 32'h00000000;
    rom_a_mem[53] = 32'h00000000;
    rom_a_mem[54] = 32'h00000000;
    rom_a_mem[55] = 32'h00000000;
    rom_a_mem[56] = 32'h00000000;
    rom_a_mem[57] = 32'h00000000;
    rom_a_mem[58] = 32'h00000000;
    rom_a_mem[59] = 32'h00000000;
    rom_a_mem[60] = 32'h00000000;
    rom_a_mem[61] = 32'h00000000;
    rom_a_mem[62] = 32'h00000000;
    rom_a_mem[63] = 32'h00000000;
    rom_a_mem[64] = 32'hE59FD0D4;
    rom_a_mem[65] = 32'hE3A0A402;
    rom_a_mem[66] = 32'hE3A0B301;
    rom_a_mem[67] = 32'hE3A01405;
    rom_a_mem[68] = 32'hE3A0001F;
    rom_a_mem[69] = 32'hE1C100B0;
    rom_a_mem[70] = 32'hE3A00000;
    rom_a_mem[71] = 32'hE1CB00B0;
    rom_a_mem[72] = 32'hE28B2E13;
    rom_a_mem[73] = 32'hE1D200B0;
    rom_a_mem[74] = 32'hE59F30B0;
    rom_a_mem[75] = 32'hE0000003;
    rom_a_mem[76] = 32'hE58A0000;
    rom_a_mem[77] = 32'hE59F40A8;
    rom_a_mem[78] = 32'hE5940000;
    rom_a_mem[79] = 32'hE58A0004;
    rom_a_mem[80] = 32'hE59F00A0;
    rom_a_mem[81] = 32'hE5840000;
    rom_a_mem[82] = 32'hE5941000;
    rom_a_mem[83] = 32'hE58A1008;
    rom_a_mem[84] = 32'hE3A05403;
    rom_a_mem[85] = 32'hE59F0090;
    rom_a_mem[86] = 32'hE5850000;
    rom_a_mem[87] = 32'hE3A00080;
    rom_a_mem[88] = 32'hE1CB08B4;
    rom_a_mem[89] = 32'hE59F0084;
    rom_a_mem[90] = 32'hE1CB08B0;
    rom_a_mem[91] = 32'hE59F0080;
    rom_a_mem[92] = 32'hE1CB08B2;
    rom_a_mem[93] = 32'hE3A00000;
    rom_a_mem[94] = 32'hE1CB06B0;
    rom_a_mem[95] = 32'hE59F0074;
    rom_a_mem[96] = 32'hE1CB06B2;
    rom_a_mem[97] = 32'hE3A00B21;
    rom_a_mem[98] = 32'hE1CB06B4;
    rom_a_mem[99] = 32'hE59F0068;
    rom_a_mem[100] = 32'hE58B00A0;
    rom_a_mem[101] = 32'hE58B00A0;
    rom_a_mem[102] = 32'hE58B00A0;
    rom_a_mem[103] = 32'hE58B00A0;
    rom_a_mem[104] = 32'hE28B2C01;
    rom_a_mem[105] = 32'hE3A00B3F;
    rom_a_mem[106] = 32'hE1C200B0;
    rom_a_mem[107] = 32'hE3A00080;
    rom_a_mem[108] = 32'hE1C200B2;
    rom_a_mem[109] = 32'hE59F0044;
    rom_a_mem[110] = 32'hE58A001C;
    rom_a_mem[111] = 32'hE2856C01;
    rom_a_mem[112] = 32'hE59F003C;
    rom_a_mem[113] = 32'hE5860000;
    rom_a_mem[114] = 32'hE5860004;
    rom_a_mem[115] = 32'hE5860008;
    rom_a_mem[116] = 32'hE59F0030;
    rom_a_mem[117] = 32'hE586000C;
    rom_a_mem[118] = 32'hE12FFF16;
    rom_a_mem[119] = 32'h03007F00;
    rom_a_mem[120] = 32'h000003FF;
    rom_a_mem[121] = 32'h03007FF8;
    rom_a_mem[122] = 32'hCAFEBEEF;
    rom_a_mem[123] = 32'hDEADBEEF;
    rom_a_mem[124] = 32'h0000FF77;
    rom_a_mem[125] = 32'h00000B0E;
    rom_a_mem[126] = 32'h0000F780;
    rom_a_mem[127] = 32'h7F407F40;
    rom_a_mem[128] = 32'h50415341;
    rom_a_mem[129] = 32'hE1A00000;
    rom_a_mem[130] = 32'hEAFFFFFB;
    rom_b_mem[0] = 32'hEA00003E;
    rom_b_mem[1] = 32'h00000000;
    rom_b_mem[2] = 32'h00000000;
    rom_b_mem[3] = 32'h00000000;
    rom_b_mem[4] = 32'h00000000;
    rom_b_mem[5] = 32'h00000000;
    rom_b_mem[6] = 32'h00000000;
    rom_b_mem[7] = 32'h00000000;
    rom_b_mem[8] = 32'h00000000;
    rom_b_mem[9] = 32'h00000000;
    rom_b_mem[10] = 32'h00000000;
    rom_b_mem[11] = 32'h00000000;
    rom_b_mem[12] = 32'h00000000;
    rom_b_mem[13] = 32'h00000000;
    rom_b_mem[14] = 32'h00000000;
    rom_b_mem[15] = 32'h00000000;
    rom_b_mem[16] = 32'h00000000;
    rom_b_mem[17] = 32'h00000000;
    rom_b_mem[18] = 32'h00000000;
    rom_b_mem[19] = 32'h00000000;
    rom_b_mem[20] = 32'h00000000;
    rom_b_mem[21] = 32'h00000000;
    rom_b_mem[22] = 32'h00000000;
    rom_b_mem[23] = 32'h00000000;
    rom_b_mem[24] = 32'h00000000;
    rom_b_mem[25] = 32'h00000000;
    rom_b_mem[26] = 32'h00000000;
    rom_b_mem[27] = 32'h00000000;
    rom_b_mem[28] = 32'h00000000;
    rom_b_mem[29] = 32'h00000000;
    rom_b_mem[30] = 32'h00000000;
    rom_b_mem[31] = 32'h00000000;
    rom_b_mem[32] = 32'h00000000;
    rom_b_mem[33] = 32'h00000000;
    rom_b_mem[34] = 32'h00000000;
    rom_b_mem[35] = 32'h00000000;
    rom_b_mem[36] = 32'h00000000;
    rom_b_mem[37] = 32'h00000000;
    rom_b_mem[38] = 32'h00000000;
    rom_b_mem[39] = 32'h00000000;
    rom_b_mem[40] = 32'h00000000;
    rom_b_mem[41] = 32'h00000000;
    rom_b_mem[42] = 32'h00000000;
    rom_b_mem[43] = 32'h00000000;
    rom_b_mem[44] = 32'h00000000;
    rom_b_mem[45] = 32'h00000000;
    rom_b_mem[46] = 32'h00000000;
    rom_b_mem[47] = 32'h00000000;
    rom_b_mem[48] = 32'h00000000;
    rom_b_mem[49] = 32'h00000000;
    rom_b_mem[50] = 32'h00000000;
    rom_b_mem[51] = 32'h00000000;
    rom_b_mem[52] = 32'h00000000;
    rom_b_mem[53] = 32'h00000000;
    rom_b_mem[54] = 32'h00000000;
    rom_b_mem[55] = 32'h00000000;
    rom_b_mem[56] = 32'h00000000;
    rom_b_mem[57] = 32'h00000000;
    rom_b_mem[58] = 32'h00000000;
    rom_b_mem[59] = 32'h00000000;
    rom_b_mem[60] = 32'h00000000;
    rom_b_mem[61] = 32'h00000000;
    rom_b_mem[62] = 32'h00000000;
    rom_b_mem[63] = 32'h00000000;
    rom_b_mem[64] = 32'hE59FD06C;
    rom_b_mem[65] = 32'hE3A0A402;
    rom_b_mem[66] = 32'hE3A0B301;
    rom_b_mem[67] = 32'hE3A01405;
    rom_b_mem[68] = 32'hE3A00B1F;
    rom_b_mem[69] = 32'hE1C100B0;
    rom_b_mem[70] = 32'hE3A00000;
    rom_b_mem[71] = 32'hE1CB00B0;
    rom_b_mem[72] = 32'hE59F4050;
    rom_b_mem[73] = 32'hE5940000;
    rom_b_mem[74] = 32'hE58A0020;
    rom_b_mem[75] = 32'hE3A05403;
    rom_b_mem[76] = 32'hE5950000;
    rom_b_mem[77] = 32'hE58A0024;
    rom_b_mem[78] = 32'hE28B2E13;
    rom_b_mem[79] = 32'hE1D200B0;
    rom_b_mem[80] = 32'hE59F3034;
    rom_b_mem[81] = 32'hE0000003;
    rom_b_mem[82] = 32'hE58A0028;
    rom_b_mem[83] = 32'hE59F002C;
    rom_b_mem[84] = 32'hE58A002C;
    rom_b_mem[85] = 32'hE2856C01;
    rom_b_mem[86] = 32'hE59F0024;
    rom_b_mem[87] = 32'hE5860000;
    rom_b_mem[88] = 32'hE5860004;
    rom_b_mem[89] = 32'hE5860008;
    rom_b_mem[90] = 32'hE59F0018;
    rom_b_mem[91] = 32'hE586000C;
    rom_b_mem[92] = 32'hE12FFF16;
    rom_b_mem[93] = 32'h03007F00;
    rom_b_mem[94] = 32'h03007FF8;
    rom_b_mem[95] = 32'h000003FF;
    rom_b_mem[96] = 32'h50415342;
    rom_b_mem[97] = 32'hE1A00000;
    rom_b_mem[98] = 32'hEAFFFFFB;
  end

  // 从 DDR 字节地址读取 64-bit 字
  function automatic logic [63:0] ddr_read64(input logic [31:0] byte_addr);
    logic [31:0] off;
    int idx;
    logic [31:0] lo_w, hi_w;
  begin
    off = byte_addr - DDR_BASE;
    lo_w = 32'd0;
    hi_w = 32'd0;
    if (off >= 32'h000C_0000 && off < 32'h000C_0000 + (ROM_WORDS * 4)) begin
      idx = (off - 32'h000C_0000) >> 2;
      lo_w = rom_bank_sel ? rom_b_mem[idx] : rom_a_mem[idx];
      if ((idx + 1) < ROM_WORDS)
        hi_w = rom_bank_sel ? rom_b_mem[idx + 1] : rom_a_mem[idx + 1];
    end else if (off >= 32'h0008_0000 && off < 32'h0008_0000 + (EWRAM_WORDS * 4)) begin
      idx = (off - 32'h0008_0000) >> 2;
      lo_w = ewram_mem[idx];
      if ((idx + 1) < EWRAM_WORDS)
        hi_w = ewram_mem[idx + 1];
    end
    ddr_read64 = {hi_w, lo_w};
  end
  endfunction

  // 轻量 AXI4 64-bit 从机响应引擎
  logic        rd_active = 1'b0;
  logic [31:0] rd_addr   = 32'd0;
  logic [7:0]  rd_rem    = 8'd0;
  logic        wr_aw_got = 1'b0;
  logic        wr_w_got  = 1'b0;
  logic [31:0] wr_addr   = 32'd0;
  logic [63:0] wr_data   = 64'd0;
  logic [7:0]  wr_strb   = 8'd0;

  always_ff @(posedge clk_100) begin
    logic [31:0] w_eff_addr;
    logic [63:0] w_eff_data;
    logic [7:0]  w_eff_strb;
    logic [31:0] w_off;
    int          w_idx;

    if (!rst_n) begin
      M_AXI_ARREADY <= 1'b0;
      M_AXI_RVALID  <= 1'b0;
      M_AXI_RLAST   <= 1'b0;
      M_AXI_RDATA   <= 64'd0;
      M_AXI_RRESP   <= 2'b00;
      rd_active     <= 1'b0;

      M_AXI_AWREADY <= 1'b0;
      M_AXI_WREADY  <= 1'b0;
      M_AXI_BVALID  <= 1'b0;
      M_AXI_BRESP   <= 2'b00;
      wr_aw_got     <= 1'b0;
      wr_w_got      <= 1'b0;
    end else begin
      // 读通道
      M_AXI_ARREADY <= !rd_active;
      if (!rd_active && M_AXI_ARVALID && M_AXI_ARREADY) begin
        rd_active     <= 1'b1;
        rd_addr       <= M_AXI_ARADDR + 32'd8;
        rd_rem        <= M_AXI_ARLEN;
        M_AXI_ARREADY <= 1'b0;
        M_AXI_RVALID  <= 1'b1;
        M_AXI_RDATA   <= ddr_read64(M_AXI_ARADDR);
        M_AXI_RLAST   <= (M_AXI_ARLEN == 8'd0);
        M_AXI_RRESP   <= 2'b00;
      end else if (rd_active && M_AXI_RVALID && M_AXI_RREADY) begin
        if (rd_rem == 8'd0) begin
          rd_active    <= 1'b0;
          M_AXI_RVALID <= 1'b0;
          M_AXI_RLAST  <= 1'b0;
        end else begin
          rd_rem       <= rd_rem - 8'd1;
          rd_addr      <= rd_addr + 32'd8;
          M_AXI_RDATA  <= ddr_read64(rd_addr);
          M_AXI_RLAST  <= (rd_rem == 8'd1);
        end
      end

      // 写通道
      M_AXI_AWREADY <= !wr_aw_got && !M_AXI_BVALID;
      M_AXI_WREADY  <= !wr_w_got  && !M_AXI_BVALID;

      if (M_AXI_AWVALID && M_AXI_AWREADY) begin
        wr_aw_got     <= 1'b1;
        wr_addr       <= M_AXI_AWADDR;
        M_AXI_AWREADY <= 1'b0;
      end
      if (M_AXI_WVALID && M_AXI_WREADY) begin
        wr_w_got     <= 1'b1;
        wr_data      <= M_AXI_WDATA;
        wr_strb      <= M_AXI_WSTRB;
        M_AXI_WREADY <= 1'b0;
      end

      if ((wr_aw_got || (M_AXI_AWVALID && M_AXI_AWREADY)) &&
          (wr_w_got  || (M_AXI_WVALID  && M_AXI_WREADY)) &&
          !M_AXI_BVALID) begin
        w_eff_addr = wr_aw_got ? wr_addr : M_AXI_AWADDR;
        w_eff_data = wr_w_got  ? wr_data : M_AXI_WDATA;
        w_eff_strb = wr_w_got  ? wr_strb : M_AXI_WSTRB;
        w_off = w_eff_addr - DDR_BASE;
        if (w_off >= 32'h0008_0000 && w_off < 32'h0008_0000 + (EWRAM_WORDS * 4)) begin
          w_idx = (w_off - 32'h0008_0000) >> 2;
          if (w_eff_strb[3:0] != 4'h0) begin
            for (int b = 0; b < 4; b++)
              if (w_eff_strb[b]) ewram_mem[w_idx][b*8 +: 8] <= w_eff_data[b*8 +: 8];
          end
          if (w_eff_strb[7:4] != 4'h0 && (w_idx + 1) < EWRAM_WORDS) begin
            for (int b = 0; b < 4; b++)
              if (w_eff_strb[4+b]) ewram_mem[w_idx+1][b*8 +: 8] <= w_eff_data[32 + b*8 +: 8];
          end
        end
        wr_aw_got    <= 1'b0;
        wr_w_got     <= 1'b0;
        M_AXI_BVALID <= 1'b1;
        M_AXI_BRESP  <= 2'b00;
      end else if (M_AXI_BVALID && M_AXI_BREADY) begin
        M_AXI_BVALID <= 1'b0;
      end
    end
  end

  // 监测非零音频样本输出
  always_ff @(posedge clk_100) begin
    if (!rst_n) begin
      audio_nz_cnt <= 0;
    end else if (audio_pcm_tvalid && (audio_pcm_tdata != 48'd0) && (audio_nz_cnt < 1000)) begin
      audio_nz_cnt <= audio_nz_cnt + 1;
    end
  end

  // AXI4-Lite Master 辅助任务
  task automatic axi_wr(input logic [11:0] addr, input logic [31:0] data);
    bit aw_done, w_done;
  begin
    @(posedge s_axi_aclk);
    s_axi_awaddr  <= addr;
    s_axi_awvalid <= 1'b1;
    s_axi_wdata   <= data;
    s_axi_wstrb   <= 4'hF;
    s_axi_wvalid  <= 1'b1;
    s_axi_bready  <= 1'b1;
    aw_done = 0;
    w_done  = 0;
    while (!aw_done || !w_done) begin
      @(posedge s_axi_aclk);
      if (s_axi_awvalid && s_axi_awready) begin
        s_axi_awvalid <= 1'b0;
        aw_done = 1;
      end
      if (s_axi_wvalid && s_axi_wready) begin
        s_axi_wvalid <= 1'b0;
        w_done = 1;
      end
    end
    while (!s_axi_bvalid) @(posedge s_axi_aclk);
    if (s_axi_bresp != 2'b00) $fatal(1, "FAIL: AXI write error bresp=%0d at %h", s_axi_bresp, addr);
    @(posedge s_axi_aclk);
    s_axi_bready <= 1'b0;
  end
  endtask

  task automatic axi_rd(input logic [11:0] addr, output logic [31:0] data);
  begin
    @(posedge s_axi_aclk);
    s_axi_araddr  <= addr;
    s_axi_arvalid <= 1'b1;
    s_axi_rready  <= 1'b1;
    do @(posedge s_axi_aclk); while (!(s_axi_arvalid && s_axi_arready));
    s_axi_arvalid <= 1'b0;
    while (!s_axi_rvalid) @(posedge s_axi_aclk);
    data = s_axi_rdata;
    @(posedge s_axi_aclk);
    s_axi_rready <= 1'b0;
  end
  endtask

  task automatic send_mem_cmd(input logic [31:0] cmd, input logic [31:0] seq);
    logic [31:0] tog, ack;
    int guard;
  begin
    axi_rd(`PS_PL_REG_MEM_CMD_REQ_TOGGLE, tog);
    axi_wr(`PS_PL_REG_MEM_CMD, cmd);
    axi_wr(`PS_PL_REG_MEM_CMD_SEQ, seq);
    axi_wr(`PS_PL_REG_MEM_CMD_REQ_TOGGLE, {31'd0, ~tog[0]});
    guard = 0;
    do begin
      axi_rd(`PS_PL_REG_MEM_CMD_ACK_SEQ, ack);
      guard++;
      if (guard > 2000) $fatal(1, "FAIL: MEM_CMD timeout cmd=%h seq=%0d ack=%0d", cmd, seq, ack);
    end while (ack != seq);
  end
  endtask

  task automatic snap_frame(input logic [31:0] seq, output logic [31:0] st, output logic [31:0] fseq, output logic [31:0] epoch);
    logic [31:0] tog, ack;
    int guard;
  begin
    axi_rd(`PS_PL_REG_FRAME_SNAP_REQ_TOGGLE, tog);
    axi_wr(`PS_PL_REG_FRAME_SNAP_REQ_SEQ, seq);
    axi_wr(`PS_PL_REG_FRAME_SNAP_REQ_TOGGLE, {31'd0, ~tog[0]});
    guard = 0;
    do begin
      axi_rd(`PS_PL_REG_FRAME_SNAP_ACK_SEQ, ack);
      guard++;
      if (guard > 2000) $fatal(1, "FAIL: FRAME_SNAP timeout seq=%0d", seq);
    end while (ack != seq);
    axi_rd(`PS_PL_REG_SNAP_FRAME_STATUS, st);
    axi_rd(`PS_PL_REG_SNAP_FRAME_SEQ, fseq);
    axi_rd(`PS_PL_REG_SNAP_FRAME_ROM_EPOCH, epoch);
  end
  endtask

  task automatic read_fb_pixel_pair(input logic bank_idx, input int unsigned px_pair_idx, output logic [31:0] word);
    logic [17:0] byte_addr;
  begin
    byte_addr = ((bank_idx ? 18'd19200 : 18'd0) + px_pair_idx[17:0]) << 2;
    @(posedge s_axi_aclk);
    fb_cap_bram_en   <= 1'b1;
    fb_cap_bram_addr <= byte_addr;
    @(posedge s_axi_aclk);
    @(posedge s_axi_aclk);
    word = fb_cap_bram_dout;
    fb_cap_bram_en   <= 1'b0;
  end
  endtask

  // 主测试序列
  initial begin
    logic [31:0] rdata, snap_st, snap_seq, snap_epoch, fb_word, atom_stat;
    int guard;

    rst_n         = 1'b0;
    s_axi_aresetn = 1'b0;
    rom_bank_sel  = 1'b0;
    repeat (20) @(posedge clk_100);
    rst_n         = 1'b1;
    s_axi_aresetn = 1'b1;
    repeat (20) @(posedge s_axi_aclk);

    // 1. 验证 PS-PL ABI 合约寄存器
    axi_rd(`PS_PL_REG_ABI_MAGIC, rdata);
    if (rdata !== `PS_PL_ABI_MAGIC) $fatal(1, "FAIL: ABI_MAGIC mismatch %h", rdata);
    axi_rd(`PS_PL_REG_ABI_BUILD_ID, rdata);
    if (rdata !== `PS_PL_ABI_BUILD_ID) $fatal(1, "FAIL: ABI_BUILD_ID mismatch %h", rdata);

    // 2. 通过 AXI->Core BIOS 写口覆盖 reset vector -> 0x08000000
    axi_wr(REG_BIOS_WR_ADDR, 32'h0000_0000);
    axi_wr(REG_BIOS_WR_DATA, 32'hE51F_F004);
    axi_wr(REG_BIOS_WR_REQ,  32'h0000_0001);
    guard = 0;
    do begin
      axi_rd(REG_BIOS_WR_ACK, rdata);
      guard++;
      if (guard > 500) $fatal(1, "FAIL: BIOS_WR_ACK 1 timeout, got %0d", rdata);
    end while (rdata != 32'd1);

    axi_wr(REG_BIOS_WR_ADDR, 32'h0000_0001);
    axi_wr(REG_BIOS_WR_DATA, 32'h0800_0000);
    axi_wr(REG_BIOS_WR_REQ,  32'h0000_0001);
    guard = 0;
    do begin
      axi_rd(REG_BIOS_WR_ACK, rdata);
      guard++;
      if (guard > 500) $fatal(1, "FAIL: BIOS_WR_ACK 2 timeout, got %0d", rdata);
    end while (rdata != 32'd2);

    // 3. 配置按键/光感/ROM 上限 并通过 REG_COMMIT 原子提交，启动 ROM A
    axi_wr(REG_MAX_PAK_ADDR,  32'h01FF_FFFC);
    axi_wr(REG_CYCLE_PRECALC, 32'd100);
    axi_wr(REG_KEYS,          32'h0000_0009); // KeyA | KeyStart
    axi_wr(REG_SENSOR_INPUT,  32'h0000_0005); // solar_in = 5
    axi_wr(REG_CTRL,          32'h0000_0411); // bit0=GBA_on, bit4=SramFlashEnable, bit10=specialmodule
    axi_wr(REG_COMMIT,        32'h0000_0001);

    guard = 0;
    while ((ewram_mem[7] !== 32'h5041_5341) && (guard < 3000)) begin
      #2000;
      guard++;
    end
    if (ewram_mem[7] !== 32'h5041_5341)
      $fatal(1, "FAIL: ROM A timeout waiting EWRAM[7]=PASA, got %h", ewram_mem[7]);

    guard = 0;
    do begin
      #20000;
      axi_rd(REG_FB_CAP_SEQ, rdata);
      guard++;
      if (guard > 450)
        $fatal(1, "FAIL: ROM A timeout FB_CAP_SEQ=%0d (exp_pix=%0d fpart=%b ferr=%b aud_l=%h nz=%0d)",
               rdata, dut.u_fb_capture.expected_pixel_addr, dut.u_fb_capture.frame_partial,
               dut.u_fb_capture.frame_error, dut.core_audio_l, audio_nz_cnt);
    end while (rdata < 32'd1);

    snap_frame(32'd1, snap_st, snap_seq, snap_epoch);
    read_fb_pixel_pair(snap_st[5], 12000, fb_word);
    axi_rd(REG_DDR_ATOM_STAT, atom_stat);

    $display("ROM_A_INFO: key=%h init_bif=%h dirty_bif=%h fb_seq=%0d st=%h ep=%0d px_word=%h audio_nz=%0d atom=%h",
             ewram_mem[0], ewram_mem[1], ewram_mem[2], snap_seq, snap_st, snap_epoch, fb_word, audio_nz_cnt, atom_stat);

    if (ewram_mem[0] !== 32'h0000_03F6) $fatal(1, "FAIL: ROM A KEYINPUT mismatch %h", ewram_mem[0]);
    if (ewram_mem[1] !== 32'h0000_0000) $fatal(1, "FAIL: ROM A init BIOS_IF not zero %h", ewram_mem[1]);
    if (ewram_mem[2] !== 32'hCAFE_BEEF) $fatal(1, "FAIL: ROM A BIOS_IF dirty writeback failed %h", ewram_mem[2]);
    if (snap_epoch !== 32'd0)            $fatal(1, "FAIL: ROM A snap epoch expected 0, got %0d", snap_epoch);
    if (fb_word !== 32'hF800_F800)       $fatal(1, "FAIL: ROM A Red frame mismatch %h", fb_word);
    if (audio_nz_cnt < 4)                $fatal(1, "FAIL: ROM A non-zero PCM audio count too low %0d", audio_nz_cnt);
    if (atom_stat[2] !== 1'b0)           $fatal(1, "FAIL: DDR 64-bit atomicity error %h", atom_stat);

    // 4. 执行热切卡生命周期：REG_SW_RESET=1 -> QUIESCE -> FLUSH_ROM -> RESUME -> 释放 SW_RESET
    axi_wr(REG_SW_RESET, 32'h0000_0001);
    repeat (40) @(posedge s_axi_aclk);

    send_mem_cmd(`PS_PL_MEM_CMD_QUIESCE, 32'd1);
    axi_rd(`PS_PL_REG_MEM_STATUS, rdata);
    if ((rdata & (`PS_PL_MEM_STATUS_QUIESCED | `PS_PL_MEM_STATUS_DRAINED)) !==
                 (`PS_PL_MEM_STATUS_QUIESCED | `PS_PL_MEM_STATUS_DRAINED))
      $fatal(1, "FAIL: MEM_STATUS after QUIESCE=%h", rdata);

    rom_bank_sel = 1'b1;
    send_mem_cmd(`PS_PL_MEM_CMD_FLUSH_ROM, 32'd2);
    axi_rd(`PS_PL_REG_ROM_EPOCH, rdata);
    if (rdata !== 32'd1) $fatal(1, "FAIL: ROM_EPOCH expected 1 after FLUSH_ROM, got %0d", rdata);

    axi_rd(REG_FB_CAP_SEQ, rdata);
    if (rdata !== 32'd0) $fatal(1, "FAIL: FB_CAP_SEQ not reset after SW_RESET, got %0d", rdata);

    send_mem_cmd(`PS_PL_MEM_CMD_RESUME, 32'd3);
    axi_wr(REG_SW_RESET, 32'h0000_0000);

    // 5. 等待 ROM B 从 DDR 启动并检查无 IWRAM/Cache/帧缓存残留
    guard = 0;
    while ((ewram_mem[11] !== 32'h5041_5342) && (guard < 3000)) begin
      #2000;
      guard++;
    end
    if (ewram_mem[11] !== 32'h5041_5342)
      $fatal(1, "FAIL: ROM B timeout waiting EWRAM[11]=PASB, got %h", ewram_mem[11]);

    guard = 0;
    do begin
      #20000;
      axi_rd(REG_FB_CAP_SEQ, rdata);
      guard++;
      if (guard > 450)
        $fatal(1, "FAIL: ROM B timeout FB_CAP_SEQ=%0d (exp_pix=%0d fpart=%b ferr=%b)",
               rdata, dut.u_fb_capture.expected_pixel_addr, dut.u_fb_capture.frame_partial,
               dut.u_fb_capture.frame_error);
    end while (rdata < 32'd1);

    snap_frame(32'd2, snap_st, snap_seq, snap_epoch);
    read_fb_pixel_pair(snap_st[5], 12000, fb_word);

    $display("ROM_B_INFO: bif=%h iwram0=%h key=%h fb_seq=%0d ep=%0d px_word=%h",
             ewram_mem[8], ewram_mem[9], ewram_mem[10], snap_seq, snap_epoch, fb_word);

    if (ewram_mem[8]  !== 32'h0000_0000) $fatal(1, "FAIL: stale BIOS_IF leaked into ROM B: %h", ewram_mem[8]);
    if (ewram_mem[9]  !== 32'h0000_0000) $fatal(1, "FAIL: stale IWRAM[0] leaked into ROM B: %h", ewram_mem[9]);
    if (ewram_mem[10] !== 32'h0000_03F6) $fatal(1, "FAIL: ROM B KEYINPUT mismatch %h", ewram_mem[10]);
    if (snap_epoch    !== 32'd1)         $fatal(1, "FAIL: ROM B snap epoch expected 1, got %0d", snap_epoch);
    if (fb_word       !== 32'h001F_001F) $fatal(1, "FAIL: ROM B Blue frame mismatch %h", fb_word);

    $display("TEST_PASS");
    test_done = 1'b1;
    $finish;
  end
endmodule
