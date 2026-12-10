`include "../../../src/generated/rtl/ps_pl_contract_generated.vh"

module ddr_lifecycle_formal (
  input wire        clk,
  input wire        cmd_valid,
  input wire [63:0] cmd_payload,
  input wire        ack_enable,
  input wire        drained,
  input wire        backend_error_pulse,
  input wire [31:0] backend_error_vec,
  input wire        backend_fatal
);
  reg rst_n = 1'b0;
  always @(posedge clk) rst_n <= 1'b1;

  wire cmd_ready;
  wire accept_new_requests;
  wire cache_flush;
  wire [4:0] mem_status;
  wire [3:0] mem_error;
  wire [27:0] mem_error_addr;
  wire [31:0] rom_epoch;

  ddram_lifecycle_ctrl dut (
    .clk(clk), .rst_n(rst_n), .cmd_valid(cmd_valid),
    .cmd_payload(cmd_payload), .ack_enable(ack_enable),
    .cmd_ready(cmd_ready), .drained(drained),
    .backend_error_pulse(backend_error_pulse),
    .backend_error_vec(backend_error_vec), .backend_fatal(backend_fatal),
    .accept_new_requests(accept_new_requests), .cache_flush(cache_flush),
    .mem_status(mem_status), .mem_error(mem_error),
    .mem_error_addr(mem_error_addr), .rom_epoch(rom_epoch)
  );

  reg f_past_valid = 1'b0;
  reg prev_rst_n = 1'b0;
  reg prev_cmd_blocked = 1'b0;
  reg [63:0] prev_cmd_payload = 64'd0;
  reg [31:0] prev_rom_epoch = 32'd0;
  reg prev_cache_flush = 1'b0;
  reg prev_fatal_fault = 1'b0;
  // FLUSH 发出拍（cache_flush 的前一拍）的判定条件快照
  reg prev_flush_issue_ok = 1'b0;

  // cover 观察寄存器
  reg cov_quiesced = 1'b0;
  reg cov_flushed = 1'b0;
  reg cov_resumed = 1'b0;

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_rst_n <= rst_n;
    prev_cmd_blocked <= (rst_n && cmd_valid && !cmd_ready);
    prev_cmd_payload <= cmd_payload;
    prev_rom_epoch <= rom_epoch;
    prev_cache_flush <= cache_flush;
    prev_fatal_fault <= dut.fatal_fault;
    prev_flush_issue_ok <= dut.quiesced && drained && !dut.fatal_fault &&
                           !backend_fatal && !backend_error_pulse;

    // 协议假设：命令邮箱在 cmd_ready 握手前保持 cmd_valid 与 cmd_payload 稳定
    if (f_past_valid && rst_n && prev_cmd_blocked) begin
      assume(cmd_valid);
      assume(cmd_payload == prev_cmd_payload);
    end

    if (f_past_valid && rst_n) begin
      // 状态编码合法性与粘滞致命故障归纳不变量
      assert(dut.cmd_state <= 3'd5);
      if (dut.fatal_fault)
        assert(dut.faulted && !accept_new_requests);
      if (dut.cmd_state != 3'd0) begin
        assert(cmd_valid);
        assert(cmd_payload[63:32] == dut.cmd_seq);
        assert(cmd_payload[31:0] == dut.cmd_word);
      end

      // 故障阻断新请求接收
      if (accept_new_requests)
        assert(!dut.faulted && !dut.fatal_fault &&
               !dut.quiesce_requested && !dut.quiesced);

      // 致命故障单调粘滞且永不自动清除
      if (prev_rst_n && prev_fatal_fault)
        assert(dut.fatal_fault && dut.faulted && !accept_new_requests);

      // 应答必须等待有效命令且保持原始命令序号
      if (cmd_ready) begin
        assert(cmd_valid);
        assert(cmd_payload[63:32] == dut.cmd_seq);
      end

      // cache_flush 仅在发出拍已静默、已排空、无致命/软故障时产生，
      // 且脉冲当拍仍保持静默、无致命故障（对应修订后的 RTL SVA）
      if (cache_flush)
        assert(prev_rst_n && prev_flush_issue_ok &&
               dut.quiesced && !dut.fatal_fault);

      // rom_epoch 仅随单拍 cache_flush 递增 1
      if (prev_rst_n) begin
        if (rom_epoch != prev_rom_epoch) begin
          assert(rom_epoch == prev_rom_epoch + 32'd1);
          assert(cache_flush);
          assert(dut.flush_since_quiesce);
        end
        if (prev_cache_flush)
          assert(rom_epoch == prev_rom_epoch);
      end

      // 覆盖完整 QUIESCE -> FLUSH_ROM -> RESUME 生命周期
      if (dut.quiesced && drained)
        cov_quiesced <= 1'b1;
      if (cov_quiesced && (rom_epoch == 32'd1))
        cov_flushed <= 1'b1;
      if (cov_flushed && accept_new_requests)
        cov_resumed <= 1'b1;
      cover(cov_resumed);
    end
  end
endmodule
