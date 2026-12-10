`timescale 1ns/1ps
`include "../../../src/generated/rtl/ps_pl_contract_generated.vh"

// 描述符逻辑针对生产 RTL 证明；XPM 双口 RAM 显式作为黑盒，
// 本证明覆盖写使能/写地址/银行隔离与描述符发布契约，不覆盖 AMD BRAM 原语内部实现。
(* blackbox *)
module xpm_memory_tdpram #(
  parameter integer ADDR_WIDTH_A = 16,
  parameter integer ADDR_WIDTH_B = 16,
  parameter integer BYTE_WRITE_WIDTH_A = 32,
  parameter integer BYTE_WRITE_WIDTH_B = 8,
  parameter integer READ_DATA_WIDTH_A = 32,
  parameter integer READ_DATA_WIDTH_B = 32,
  parameter integer READ_LATENCY_A = 1,
  parameter integer READ_LATENCY_B = 1,
  parameter integer WRITE_DATA_WIDTH_A = 32,
  parameter integer WRITE_DATA_WIDTH_B = 32,
  parameter integer MEMORY_SIZE = 32,
  parameter integer AUTO_SLEEP_TIME = 0,
  parameter integer CASCADE_HEIGHT = 0,
  parameter integer MESSAGE_CONTROL = 0,
  parameter integer SIM_ASSERT_CHK = 0,
  parameter integer USE_EMBEDDED_CONSTRAINT = 0,
  parameter integer USE_MEM_INIT = 0,
  parameter string CLOCKING_MODE = "independent_clock",
  parameter string ECC_MODE = "no_ecc",
  parameter string MEMORY_INIT_FILE = "none",
  parameter string MEMORY_INIT_PARAM = "",
  parameter string MEMORY_OPTIMIZATION = "true",
  parameter string MEMORY_PRIMITIVE = "block",
  parameter string RAM_DECOMP = "power",
  parameter string READ_RESET_VALUE_A = "0",
  parameter string READ_RESET_VALUE_B = "0",
  parameter string RST_MODE_A = "SYNC",
  parameter string RST_MODE_B = "SYNC",
  parameter string WAKEUP_TIME = "disable_sleep",
  parameter string WRITE_MODE_A = "write_first",
  parameter string WRITE_MODE_B = "read_first"
) (
  input  wire [ADDR_WIDTH_A-1:0] addra,
  input  wire [ADDR_WIDTH_B-1:0] addrb,
  input  wire                    clka,
  input  wire                    clkb,
  input  wire [WRITE_DATA_WIDTH_A-1:0] dina,
  input  wire [WRITE_DATA_WIDTH_B-1:0] dinb,
  output wire [READ_DATA_WIDTH_A-1:0] douta,
  output wire [READ_DATA_WIDTH_B-1:0] doutb,
  input  wire                    ena,
  input  wire                    enb,
  input  wire [WRITE_DATA_WIDTH_A/BYTE_WRITE_WIDTH_A-1:0] wea,
  input  wire [WRITE_DATA_WIDTH_B/BYTE_WRITE_WIDTH_B-1:0] web,
  input  wire                    injectdbiterra,
  input  wire                    injectdbiterrb,
  input  wire                    injectsbiterra,
  input  wire                    injectsbiterrb,
  input  wire                    regcea,
  input  wire                    regceb,
  input  wire                    rsta,
  input  wire                    rstb,
  input  wire                    sleep,
  output wire                    dbiterra,
  output wire                    dbiterrb,
  output wire                    sbiterra,
  output wire                    sbiterrb
);
endmodule

module frame_capture_formal #(
  parameter bit COVER_FULL_FRAME = 1'b0
) (
  input wire        clk,
  input wire        sys_rst_n,
  input wire        sw_reset_axi,
  input wire        pixel_we,
  input wire [15:0] pixel_addr,
  input wire [17:0] pixel_data
);
  wire sw_reset_core;
  wire capture_rst_n = sys_rst_n && !sw_reset_core;
  wire [31:0] frame_seq;
  wire frame_buf_idx;
  wire [31:0] frame_status;
  wire [31:0] bank0_gen;
  wire [31:0] bank1_gen;
  wire [31:0] bram_dout_b;

  gba_sw_reset_sync u_reset_sync (
    .clk(clk),
    .rst_n(sys_rst_n),
    .reset_async(sw_reset_axi),
    .reset_sync(sw_reset_core)
  );

  gba_frame_capture_bram u_capture (
    .wr_clk(clk), .wr_rst_n(capture_rst_n),
    .pixel_addr(pixel_addr), .pixel_data(pixel_data), .pixel_we(pixel_we),
    .frame_seq(frame_seq), .frame_buf_idx(frame_buf_idx),
    .frame_status(frame_status), .bank0_gen(bank0_gen), .bank1_gen(bank1_gen),
    .bram_clk_b(clk), .bram_rst_b(1'b0), .bram_en_b(1'b0),
    .bram_we_b(4'b0), .bram_addr_b(18'b0), .bram_din_b(32'b0),
    .bram_dout_b(bram_dout_b)
  );

  // 显式记录历史状态，避免多拍 $past 引入未初始化隐式寄存器
  reg f_past_valid = 1'b0;
  reg prev_valid = 1'b0;
  reg [2:0] sys_rst_h = 3'b000;
  reg [2:0] sw_rst_h = 3'b000;

  reg        prev_capture_rst_n = 1'b0;
  reg [31:0] prev_frame_seq = 32'd0;
  reg        prev_frame_buf_idx = 1'b0;
  reg [31:0] prev_bank0_gen = 32'd0;
  reg [31:0] prev_bank1_gen = 32'd0;
  reg        prev_frame_active = 1'b0;
  reg [15:0] prev_expected_addr = 16'd0;
  reg        prev_publish_pending = 1'b0;
  reg        prev_publish_buf_idx = 1'b0;
  reg        prev_pixel_we = 1'b0;
  reg [15:0] prev_pixel_addr = 16'd0;

  // 仅用于恢复路径 cover 的幽灵标记（不参与任何 assume）
  reg        cov_saw_sw_rst = 1'b0;
  reg        cov_saw_err = 1'b0;
  reg [15:0] cov_stream_addr = 16'd0;

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_valid <= f_past_valid;
    sys_rst_h <= {sys_rst_h[1:0], sys_rst_n};
    sw_rst_h <= {sw_rst_h[1:0], sw_reset_axi};

    prev_capture_rst_n <= capture_rst_n;
    prev_frame_seq <= frame_seq;
    prev_frame_buf_idx <= frame_buf_idx;
    prev_bank0_gen <= bank0_gen;
    prev_bank1_gen <= bank1_gen;
    prev_frame_active <= u_capture.frame_active;
    prev_expected_addr <= u_capture.expected_pixel_addr;
    prev_publish_pending <= u_capture.frame_publish_pending;
    prev_publish_buf_idx <= u_capture.publish_buf_idx;
    prev_pixel_we <= pixel_we;
    prev_pixel_addr <= pixel_addr;

    if (!f_past_valid) begin
      assume(!sys_rst_n);
    end

    // 仅在完整帧可达性 cover 顶层下驱动合法顺序像素流（不影响安全证明）
    if (COVER_FULL_FRAME && f_past_valid) begin
      assume(sys_rst_n);
      assume(!sw_reset_axi);
      if (capture_rst_n) begin
        assume(pixel_we);
        assume(pixel_addr == cov_stream_addr);
        if (cov_stream_addr == 16'd38399)
          cov_stream_addr <= 16'd0;
        else
          cov_stream_addr <= cov_stream_addr + 16'd1;
      end
    end

    // ==================== 两级软件复位同步器与端到端清零证明 ====================
    if (f_past_valid) begin
      if (!sys_rst_h[0]) begin
        assert(!u_reset_sync.reset_meta);
        assert(!sw_reset_core);
      end else begin
        assert(u_reset_sync.reset_meta == sw_rst_h[0]);
      end

      if (sys_rst_h[1:0] == 2'b11) begin
        assert(sw_reset_core == sw_rst_h[1]);
      end

      // AXI 软件复位拉高且系统复位保持释放时，3 拍后必清零描述符有效位与代次
      if ((sys_rst_h[2:1] == 2'b11) && sw_rst_h[2]) begin
        assert(frame_seq == 32'd0);
        assert(frame_buf_idx == 1'b0);
        assert(bank0_gen == 32'd0);
        assert(bank1_gen == 32'd0);
        assert((frame_status & `PS_PL_FRAME_STATUS_VALID) == 0);
      end

      // ==================== 复位后状态不变量（1-归纳辅助断言） ====================
      assert(((frame_status & `PS_PL_FRAME_STATUS_VALID) != 0) ==
             (frame_seq != 32'd0));
      assert(u_capture.expected_pixel_addr <= 16'd38399);
      if (u_capture.frame_active)
        assert(u_capture.expected_pixel_addr >= 16'd1);

      if (u_capture.frame_publish_pending) begin
        assert(u_capture.frame_active);
        assert(u_capture.expected_pixel_addr == 16'd38399);
        assert(u_capture.mem_wea);
        assert(u_capture.publish_buf_idx == u_capture.write_buf_idx);
      end

      // 一旦发布过有效帧，当前写入银行永远与已发布银行互斥
      if (frame_seq != 32'd0)
        assert(u_capture.write_buf_idx == ~frame_buf_idx);

      // BRAM 写地址范围及非发布银行隔离证明
      if (u_capture.mem_wea) begin
        assert(u_capture.mem_addra < 16'd38400);
        if (u_capture.write_buf_idx == 1'b0)
          assert(u_capture.mem_addra < 16'd19200);
        else
          assert(u_capture.mem_addra >= 16'd19200);

        if (frame_seq != 32'd0) begin
          if (frame_buf_idx == 1'b0)
            assert(u_capture.mem_addra >= 16'd19200);
          else
            assert(u_capture.mem_addra < 16'd19200);
        end
      end

      // 复位生效后的下一拍所有描述符状态归零
      if (!prev_capture_rst_n) begin
        assert(frame_seq == 32'd0);
        assert(frame_buf_idx == 1'b0);
        assert(bank0_gen == 32'd0);
        assert(bank1_gen == 32'd0);
        assert((frame_status & `PS_PL_FRAME_STATUS_VALID) == 0);
        assert(!u_capture.frame_active);
        assert(!u_capture.frame_publish_pending);
        assert(!u_capture.mem_wea);
      end
    end

    // ==================== 逐拍状态转移与完整帧 0..38399 发布契约 ====================
    if (prev_valid && prev_capture_rst_n) begin
      if (prev_publish_pending) begin
        // 完成帧发布时序、银行轮换与代次递增
        assert(frame_seq == prev_frame_seq + 32'd1);
        assert(frame_buf_idx == prev_publish_buf_idx);
        assert(u_capture.write_buf_idx == ~prev_publish_buf_idx);
        assert(!u_capture.frame_publish_pending);
        assert(!u_capture.mem_wea);
        if (frame_buf_idx) begin
          assert(bank1_gen == prev_bank1_gen + 32'd1);
          assert(bank0_gen == prev_bank0_gen);
        end else begin
          assert(bank0_gen == prev_bank0_gen + 32'd1);
          assert(bank1_gen == prev_bank1_gen);
        end
      end else begin
        // 非发布待提交周期绝不改变帧序号、发布银行或任何银行代次
        assert(frame_seq == prev_frame_seq);
        assert(frame_buf_idx == prev_frame_buf_idx);
        assert(bank0_gen == prev_bank0_gen);
        assert(bank1_gen == prev_bank1_gen);

        // 只有顺序到达末像素 38399 才能置起 frame_publish_pending（且同时写入 BRAM）
        if (u_capture.frame_publish_pending) begin
          assert(prev_pixel_we);
          assert(prev_pixel_addr == 16'd38399);
          assert(prev_frame_active);
          assert(prev_expected_addr == 16'd38399);
          assert(u_capture.mem_wea);
        end

        // 帧激活起点必须是 SOF (pixel_addr == 0)
        if (u_capture.frame_active && !prev_frame_active) begin
          assert(prev_pixel_we);
          assert(prev_pixel_addr == 16'd0);
          assert(u_capture.expected_pixel_addr == 16'd1);
        end

        // 期望像素地址只能通过新 SOF 重置为 1，或按精确顺序 +1 推进
        if (u_capture.frame_active && prev_frame_active &&
            (u_capture.expected_pixel_addr != prev_expected_addr)) begin
          assert(
            (prev_pixel_we && (prev_pixel_addr == 16'd0) &&
             (u_capture.expected_pixel_addr == 16'd1) &&
             u_capture.frame_partial) ||
            (prev_pixel_we && (prev_pixel_addr == prev_expected_addr) &&
             (prev_expected_addr < 16'd38399) &&
             (u_capture.expected_pixel_addr == prev_expected_addr + 16'd1))
          );
        end

        // 乱序、重复、跳过、越界或未同步写必须中止当前帧且置 ERROR/PARTIAL
        if (prev_pixel_we && (prev_pixel_addr != 16'd0) &&
            (!prev_frame_active ||
             (prev_pixel_addr != prev_expected_addr) ||
             (prev_pixel_addr >= 16'd38400))) begin
          assert(!u_capture.frame_active);
          assert(!u_capture.frame_publish_pending);
          assert(!u_capture.mem_wea);
          assert((frame_status & `PS_PL_FRAME_STATUS_ERROR) != 0);
          assert((frame_status & `PS_PL_FRAME_STATUS_PARTIAL) != 0);
        end
      end
    end

    // ==================== 可达性 Cover（严格限定在复位之后） ====================
    if (f_past_valid) begin
      if (sw_reset_core)
        cov_saw_sw_rst <= 1'b1;
      if (cov_saw_sw_rst && capture_rst_n && u_capture.frame_error)
        cov_saw_err <= 1'b1;

      if (COVER_FULL_FRAME) begin
        cover(capture_rst_n && (frame_seq == 32'd1) &&
              (frame_buf_idx == 1'b0) && (bank0_gen == 32'd1) &&
              (bank1_gen == 32'd0) &&
              ((frame_status & `PS_PL_FRAME_STATUS_VALID) != 0));
      end else begin
        // 覆盖软件复位清除 -> 异常像素置错 -> 新 SOF 顺序写入恢复完整路径
        cover(cov_saw_sw_rst && cov_saw_err && capture_rst_n &&
              u_capture.frame_active && !u_capture.frame_error &&
              (u_capture.expected_pixel_addr == 16'd4) && u_capture.mem_wea);
      end
    end
  end
endmodule

module frame_capture_full_frame_cover (
  input wire        clk,
  input wire        sys_rst_n,
  input wire        sw_reset_axi,
  input wire        pixel_we,
  input wire [15:0] pixel_addr,
  input wire [17:0] pixel_data
);
  frame_capture_formal #(.COVER_FULL_FRAME(1'b1)) u_cov (
    .clk(clk),
    .sys_rst_n(sys_rst_n),
    .sw_reset_axi(sw_reset_axi),
    .pixel_we(pixel_we),
    .pixel_addr(pixel_addr),
    .pixel_data(pixel_data)
  );
endmodule
