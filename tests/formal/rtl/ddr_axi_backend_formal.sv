// ddr_axi_backend_sv 无界安全与可达性形式化验证 harness。
// 覆盖全部 7 条原 RTL SVA、完整 AXI4 主设备握手稳定性、故障排空与致命故障粘滞语义。
module ddr_axi_backend_formal #(
  parameter logic [19:0] WATCHDOG_LIMIT = 20'd100000,
  parameter logic [19:0] DRAIN_TIMEOUT  = 20'd100000
) (
  input logic        clk,
  input logic        rst_n,
  input logic [7:0]  DDRAM_BURSTCNT,
  input logic [28:0] DDRAM_ADDR,
  input logic        DDRAM_RD,
  input logic [63:0] DDRAM_DIN,
  input logic [7:0]  DDRAM_BE,
  input logic        DDRAM_WE,
  input logic        M_AXI_AWREADY,
  input logic        M_AXI_WREADY,
  input logic [1:0]  M_AXI_BRESP,
  input logic        M_AXI_BVALID,
  input logic        M_AXI_ARREADY,
  input logic [63:0] M_AXI_RDATA,
  input logic [1:0]  M_AXI_RRESP,
  input logic        M_AXI_RLAST,
  input logic        M_AXI_RVALID
);
  wire        DDRAM_BUSY;
  wire [63:0] DDRAM_DOUT;
  wire        DDRAM_DOUT_READY;
  wire        DDRAM_DONE;
  wire [31:0] M_AXI_AWADDR;
  wire [7:0]  M_AXI_AWLEN;
  wire [2:0]  M_AXI_AWSIZE;
  wire [1:0]  M_AXI_AWBURST;
  wire        M_AXI_AWVALID;
  wire [63:0] M_AXI_WDATA;
  wire [7:0]  M_AXI_WSTRB;
  wire        M_AXI_WLAST;
  wire        M_AXI_WVALID;
  wire        M_AXI_BREADY;
  wire [31:0] M_AXI_ARADDR;
  wire [7:0]  M_AXI_ARLEN;
  wire [2:0]  M_AXI_ARSIZE;
  wire [1:0]  M_AXI_ARBURST;
  wire        M_AXI_ARVALID;
  wire        M_AXI_RREADY;
  wire [31:0] ERR_VEC;
  wire        ERR_PULSE;
  wire        FATAL_FAULT;

  ddr_axi_backend_sv #(
    .G_DDR_BASE(32'h1000_0000),
    .G_WATCHDOG_LIMIT(WATCHDOG_LIMIT),
    .G_DRAIN_TIMEOUT(DRAIN_TIMEOUT)
  ) dut (
    .clk(clk), .rst_n(rst_n),
    .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
    .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT),
    .DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_DONE(DDRAM_DONE),
    .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE),
    .DDRAM_WE(DDRAM_WE),
    .M_AXI_AWADDR(M_AXI_AWADDR), .M_AXI_AWLEN(M_AXI_AWLEN),
    .M_AXI_AWSIZE(M_AXI_AWSIZE), .M_AXI_AWBURST(M_AXI_AWBURST),
    .M_AXI_AWVALID(M_AXI_AWVALID), .M_AXI_AWREADY(M_AXI_AWREADY),
    .M_AXI_WDATA(M_AXI_WDATA), .M_AXI_WSTRB(M_AXI_WSTRB),
    .M_AXI_WLAST(M_AXI_WLAST), .M_AXI_WVALID(M_AXI_WVALID),
    .M_AXI_WREADY(M_AXI_WREADY),
    .M_AXI_BRESP(M_AXI_BRESP), .M_AXI_BVALID(M_AXI_BVALID),
    .M_AXI_BREADY(M_AXI_BREADY),
    .M_AXI_ARADDR(M_AXI_ARADDR), .M_AXI_ARLEN(M_AXI_ARLEN),
    .M_AXI_ARSIZE(M_AXI_ARSIZE), .M_AXI_ARBURST(M_AXI_ARBURST),
    .M_AXI_ARVALID(M_AXI_ARVALID), .M_AXI_ARREADY(M_AXI_ARREADY),
    .M_AXI_RDATA(M_AXI_RDATA), .M_AXI_RRESP(M_AXI_RRESP),
    .M_AXI_RLAST(M_AXI_RLAST), .M_AXI_RVALID(M_AXI_RVALID),
    .M_AXI_RREADY(M_AXI_RREADY),
    .ERR_VEC(ERR_VEC), .ERR_PULSE(ERR_PULSE), .FATAL_FAULT(FATAL_FAULT)
  );

  localparam logic [2:0] S_IDLE         = 3'd0;
  localparam logic [2:0] S_RD_ADDR      = 3'd1;
  localparam logic [2:0] S_RD_DATA      = 3'd2;
  localparam logic [2:0] S_WR_ADDR_DATA = 3'd3;
  localparam logic [2:0] S_WR_RESP      = 3'd4;

  reg        f_past_valid = 1'b0;
  reg        prev_rst_n = 1'b0;
  reg [2:0]  prev_state = 3'd0;
  reg        prev_ar_blocked = 1'b0;
  reg [44:0] prev_ar_payload = 45'd0;
  reg        prev_aw_blocked = 1'b0;
  reg [44:0] prev_aw_payload = 45'd0;
  reg        prev_w_blocked = 1'b0;
  reg [72:0] prev_w_payload = 73'd0;
  reg        prev_r_fire = 1'b0;
  reg [63:0] prev_rdata = 64'd0;
  reg [1:0]  prev_rresp = 2'd0;
  reg        prev_rlast = 1'b0;
  reg        prev_expected_last = 1'b0;
  reg        prev_b_fire = 1'b0;
  reg [1:0]  prev_bresp = 2'd0;
  reg        prev_txn_faulted = 1'b0;
  reg        prev_timeout_now = 1'b0;
  reg        prev_done = 1'b0;
  reg        prev_fatal_fault = 1'b0;

  // cover 观察寄存器
  reg [2:0] cov_rd_beats = 3'd0;
  reg       cov_good_rd_done = 1'b0;
  reg       cov_good_wr_done = 1'b0;
  reg       cov_err_drained = 1'b0;
  reg       cov_saw_err_in_rd = 1'b0;

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_rst_n <= rst_n;
    prev_state <= dut.state;
    prev_ar_blocked <= (rst_n && M_AXI_ARVALID && !M_AXI_ARREADY);
    prev_ar_payload <= {M_AXI_ARADDR, M_AXI_ARLEN, M_AXI_ARSIZE, M_AXI_ARBURST};
    prev_aw_blocked <= (rst_n && M_AXI_AWVALID && !M_AXI_AWREADY);
    prev_aw_payload <= {M_AXI_AWADDR, M_AXI_AWLEN, M_AXI_AWSIZE, M_AXI_AWBURST};
    prev_w_blocked <= (rst_n && M_AXI_WVALID && !M_AXI_WREADY);
    prev_w_payload <= {M_AXI_WDATA, M_AXI_WSTRB, M_AXI_WLAST};
    prev_r_fire <= (rst_n && dut.r_fire);
    prev_rdata <= M_AXI_RDATA;
    prev_rresp <= M_AXI_RRESP;
    prev_rlast <= M_AXI_RLAST;
    prev_expected_last <= (dut.rd_remaining == 8'd0);
    prev_b_fire <= (rst_n && dut.b_fire);
    prev_bresp <= M_AXI_BRESP;
    prev_txn_faulted <= dut.txn_faulted;
    prev_timeout_now <= dut.timeout_now;
    prev_done <= DDRAM_DONE;
    prev_fatal_fault <= FATAL_FAULT;

    if (!f_past_valid) begin
      assume(!rst_n);
    end

    if (f_past_valid && rst_n) begin
      // ==================== 1. 状态编码与 AXI 通道互斥不变量 ====================
      assert(dut.state <= S_WR_RESP);
      assert(DDRAM_BUSY == (dut.state != S_IDLE));
      assert(M_AXI_AWSIZE == 3'b011);
      assert(M_AXI_AWBURST == 2'b01);
      assert(M_AXI_ARSIZE == 3'b011);
      assert(M_AXI_ARBURST == 2'b01);
      if (M_AXI_WVALID) assert(M_AXI_WLAST);

      case (dut.state)
        S_IDLE: begin
          assert(!M_AXI_ARVALID && !M_AXI_RREADY);
          assert(!M_AXI_AWVALID && !M_AXI_WVALID && !M_AXI_BREADY);
          assert(!dut.txn_faulted);
        end
        S_RD_ADDR: begin
          assert(M_AXI_ARVALID && !M_AXI_RREADY);
          assert(!M_AXI_AWVALID && !M_AXI_WVALID && !M_AXI_BREADY);
        end
        S_RD_DATA: begin
          assert(!M_AXI_ARVALID && M_AXI_RREADY);
          assert(!M_AXI_AWVALID && !M_AXI_WVALID && !M_AXI_BREADY);
        end
        S_WR_ADDR_DATA: begin
          assert(!M_AXI_ARVALID && !M_AXI_RREADY && !M_AXI_BREADY);
          assert(M_AXI_AWVALID == !dut.aw_done);
          assert(M_AXI_WVALID == !dut.w_done);
          assert(!dut.aw_done || !dut.w_done);
          assert(M_AXI_AWLEN == 8'd0);
        end
        default: begin // S_WR_RESP
          assert(!M_AXI_ARVALID && !M_AXI_RREADY);
          assert(!M_AXI_AWVALID && !M_AXI_WVALID && M_AXI_BREADY);
          assert(M_AXI_AWLEN == 8'd0);
        end
      endcase

      // ==================== 2. AXI4 VALID/载荷稳定与故障排空语义 ====================
      if (prev_rst_n) begin
        // 即使发生看门狗超时或致命故障，在途 AXI VALID/载荷在 READY 前绝不撤回或抖动
        if (prev_ar_blocked) begin
          assert(M_AXI_ARVALID);
          assert({M_AXI_ARADDR, M_AXI_ARLEN, M_AXI_ARSIZE, M_AXI_ARBURST} == prev_ar_payload);
        end
        if (prev_aw_blocked) begin
          assert(M_AXI_AWVALID);
          assert({M_AXI_AWADDR, M_AXI_AWLEN, M_AXI_AWSIZE, M_AXI_AWBURST} == prev_aw_payload);
        end
        if (prev_w_blocked) begin
          assert(M_AXI_WVALID);
          assert({M_AXI_WDATA, M_AXI_WSTRB, M_AXI_WLAST} == prev_w_payload);
        end

        // 坏读响应、错位 RLAST 或已故障/超时事务绝不向 ddram_mux 输出 DDRAM_DOUT_READY
        if (prev_r_fire &&
            ((prev_rresp != 2'b00) || (prev_rlast != prev_expected_last) ||
             prev_txn_faulted || prev_timeout_now)) begin
          assert(!DDRAM_DOUT_READY);
        end

        // DDRAM_DOUT_READY 只能来源于合法无故障的读数据握手，且数据无损传递
        if (DDRAM_DOUT_READY) begin
          assert(prev_state == S_RD_DATA);
          assert(prev_r_fire);
          assert(!prev_txn_faulted && !prev_timeout_now);
          assert(prev_rresp == 2'b00);
          assert(prev_rlast == prev_expected_last);
          assert(DDRAM_DOUT == prev_rdata);
        end

        // DDRAM_DONE 为单拍脉冲，仅且必在读末拍或写响应退休时置起并释放 DDRAM_BUSY
        if (DDRAM_DONE) begin
          assert((prev_state == S_WR_RESP && prev_b_fire) ||
                 (prev_state == S_RD_DATA && prev_r_fire && prev_rlast));
          assert(!DDRAM_BUSY);
        end
        if (prev_b_fire) begin
          assert(DDRAM_DONE && !DDRAM_BUSY);
        end
        if (prev_done) begin
          assert(!DDRAM_DONE);
        end

        // 读/写协议错误必触发 ERR_PULSE
        if (prev_r_fire && !prev_txn_faulted && !prev_timeout_now &&
            ((prev_rresp != 2'b00) || (prev_rlast != prev_expected_last))) begin
          assert(ERR_PULSE);
        end
        if (prev_b_fire && !prev_txn_faulted && !prev_timeout_now &&
            (prev_bresp != 2'b00)) begin
          assert(ERR_PULSE);
        end

        // 致命故障单调粘滞
        if (prev_fatal_fault) begin
          assert(FATAL_FAULT);
        end
      end

      // ==================== 3. 覆盖路径 ====================
      if (dut.state == S_RD_ADDR)
        cov_rd_beats <= 3'd0;
      else if (DDRAM_DOUT_READY && (cov_rd_beats < 3'd4))
        cov_rd_beats <= cov_rd_beats + 3'd1;

      if (DDRAM_DONE && (cov_rd_beats == 3'd3) && DDRAM_DOUT_READY)
        cov_good_rd_done <= 1'b1;
      if (prev_rst_n && (prev_state == S_WR_RESP) && prev_b_fire && (prev_bresp == 2'b00))
        cov_good_wr_done <= 1'b1;
      if ((dut.state == S_RD_DATA) && ERR_PULSE)
        cov_saw_err_in_rd <= 1'b1;
      if (cov_saw_err_in_rd && DDRAM_DONE && !DDRAM_BUSY)
        cov_err_drained <= 1'b1;

      cover(cov_good_rd_done);
      cover(cov_good_wr_done);
      cover(cov_err_drained);
      cover(FATAL_FAULT);
    end
  end
endmodule

// 短看门狗参数覆盖顶层，用于在有限深度内见证超时与排空致命故障路径
module ddr_axi_backend_cover (
  input logic        clk,
  input logic        rst_n,
  input logic [7:0]  DDRAM_BURSTCNT,
  input logic [28:0] DDRAM_ADDR,
  input logic        DDRAM_RD,
  input logic [63:0] DDRAM_DIN,
  input logic [7:0]  DDRAM_BE,
  input logic        DDRAM_WE,
  input logic        M_AXI_AWREADY,
  input logic        M_AXI_WREADY,
  input logic [1:0]  M_AXI_BRESP,
  input logic        M_AXI_BVALID,
  input logic        M_AXI_ARREADY,
  input logic [63:0] M_AXI_RDATA,
  input logic [1:0]  M_AXI_RRESP,
  input logic        M_AXI_RLAST,
  input logic        M_AXI_RVALID
);
  ddr_axi_backend_formal #(
    .WATCHDOG_LIMIT(20'd4),
    .DRAIN_TIMEOUT(20'd4)
  ) u_cov (.*);
endmodule
