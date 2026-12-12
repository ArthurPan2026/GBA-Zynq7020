module ddram_mux_formal (
  input logic         DDRAM_CLK,
  input logic         rst_n,
  input logic         DDRAM_BUSY,
  output logic [7:0]  DDRAM_BURSTCNT,
  output logic [28:0] DDRAM_ADDR,
  input logic [63:0]  DDRAM_DOUT,
  input logic         DDRAM_DOUT_READY,
  input logic         DDRAM_DONE,
  output logic        DDRAM_RD,
  output logic [63:0] DDRAM_DIN,
  output logic [7:0]  DDRAM_BE,
  output logic        DDRAM_WE,
  input logic         CFG_ROM_DDR_SAFE,
  input logic         MEM_CMD_VALID,
  input logic [63:0]  MEM_CMD_PAYLOAD,
  input logic         MEM_CMD_ACK_ENABLE,
  output logic        MEM_CMD_READY,
  output logic        ch4_write_done,
  output logic        MEM_ACCEPT_NEW,
  input logic         DDRAM_ERR_PULSE,
  input logic [31:0]  DDRAM_ERR_VEC,
  input logic         DDRAM_FATAL_FAULT,
  output logic [4:0]  MEM_STATUS,
  output logic [3:0]  MEM_ERROR,
  output logic [27:0] MEM_ERROR_ADDR,
  output logic [31:0] ROM_EPOCH,
  input logic [27:1]  ch1_addr,
  output logic [63:0] ch1_dout,
  input logic [15:0]  ch1_din,
  input logic         ch1_req,
  input logic         ch1_rnw,
  output logic        ch1_ready,
  input logic [27:1]  ch2_addr,
  output logic [31:0] ch2_dout,
  input logic [31:0]  ch2_din,
  input logic         ch2_req,
  input logic         ch2_rnw,
  output logic        ch2_ready,
  input logic [25:1]  ch3_addr,
  output logic [15:0] ch3_dout,
  input logic [15:0]  ch3_din,
  input logic         ch3_req,
  input logic         ch3_rnw,
  output logic        ch3_ready,
  input logic [27:1]  ch4_addr,
  output logic [63:0] ch4_dout,
  input logic [63:0]  ch4_din,
  input logic         ch4_req,
  input logic         ch4_rnw,
  input logic [7:0]   ch4_be,
  output logic        ch4_ready,
  input logic [27:1]  ch5_addr,
  output logic [63:0] ch5_dout,
  input logic [63:0]  ch5_din,
  input logic         ch5_req,
  input logic         ch5_rnw,
  output logic        ch5_ready,
  // 任意选定但恒定的目标通道（1..5），用于证明全子集轮转公平性
  input logic [2:0]   fair_ch
);
  ddram_mux dut (
    .DDRAM_CLK(DDRAM_CLK), .rst_n(rst_n), .DDRAM_BUSY(DDRAM_BUSY),
    .DDRAM_BURSTCNT(DDRAM_BURSTCNT), .DDRAM_ADDR(DDRAM_ADDR),
    .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
    .DDRAM_DONE(DDRAM_DONE), .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN),
    .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE),
    .CFG_ROM_DDR_SAFE(CFG_ROM_DDR_SAFE),
    .MEM_CMD_VALID(MEM_CMD_VALID), .MEM_CMD_PAYLOAD(MEM_CMD_PAYLOAD),
    .MEM_CMD_ACK_ENABLE(MEM_CMD_ACK_ENABLE), .MEM_CMD_READY(MEM_CMD_READY),
    .ch4_write_done(ch4_write_done), .MEM_ACCEPT_NEW(MEM_ACCEPT_NEW),
    .DDRAM_ERR_PULSE(DDRAM_ERR_PULSE), .DDRAM_ERR_VEC(DDRAM_ERR_VEC),
    .DDRAM_FATAL_FAULT(DDRAM_FATAL_FAULT), .MEM_STATUS(MEM_STATUS),
    .MEM_ERROR(MEM_ERROR), .MEM_ERROR_ADDR(MEM_ERROR_ADDR),
    .ROM_EPOCH(ROM_EPOCH),
    .ch1_addr(ch1_addr), .ch1_dout(ch1_dout), .ch1_din(ch1_din),
    .ch1_req(ch1_req), .ch1_rnw(ch1_rnw), .ch1_ready(ch1_ready),
    .ch2_addr(ch2_addr), .ch2_dout(ch2_dout), .ch2_din(ch2_din), .ch2_be(4'hf),
    .ch2_req(ch2_req), .ch2_rnw(ch2_rnw), .ch2_ready(ch2_ready),
    .ch3_addr(ch3_addr), .ch3_dout(ch3_dout), .ch3_din(ch3_din),
    .ch3_req(ch3_req), .ch3_rnw(ch3_rnw), .ch3_ready(ch3_ready),
    .ch4_addr(ch4_addr), .ch4_dout(ch4_dout), .ch4_din(ch4_din),
    .ch4_req(ch4_req), .ch4_rnw(ch4_rnw), .ch4_be(ch4_be),
    .ch4_ready(ch4_ready),
    .ch5_addr(ch5_addr), .ch5_dout(ch5_dout), .ch5_din(ch5_din),
    .ch5_req(ch5_req), .ch5_rnw(ch5_rnw), .ch5_ready(ch5_ready)
  );

  // 计算从 rr_last_grant 到目标通道 ch (1..5) 的轮转距离 (1..5; 1 表示下一顺位)
  function automatic logic [2:0] rr_dist(input logic [2:0] last, input logic [2:0] ch);
    logic [2:0] norm_last;
    begin
      norm_last = ((last >= 3'd1) && (last <= 3'd5)) ? last : 3'd5;
      if (ch > norm_last)
        rr_dist = ch - norm_last;
      else
        rr_dist = (3'd5 - norm_last) + ch;
    end
  endfunction

  reg f_past_valid = 1'b0;
  reg prev_rst_n = 1'b0;
  reg [2:0] prev_fair_ch = 3'd1;
  reg [2:0] grants_while_waiting = 3'd0;

  // 显式上一拍快照，用于无歧义的转移与地址/失效检查
  reg        prev_cmd_blocked = 1'b0;
  reg [63:0] prev_cmd_payload = 64'd0;
  reg [1:0]  prev_state = 2'd0;
  reg [2:0]  prev_active_ch = 3'd0;
  reg [27:1] prev_active_addr = '0;
  reg [7:0]  prev_read_beat = 8'd0;
  reg [31:0] prev_cache_epoch = 32'd0;
  reg [31:0] prev_active_epoch = 32'd0;
  reg        prev_active_faulted = 1'b0;
  reg        prev_rom_mode_change = 1'b0;
  reg        prev_cache_flush = 1'b0;
  reg        prev_err_pulse = 1'b0;
  reg        prev_dout_ready = 1'b0;
  reg        prev_ch4_inflight = 1'b0;
  reg        prev_ddram_done = 1'b0;
  reg [5:1]  prev_ch_rq = 5'd0;
  reg [5:1]  prev_new_req_accepted = 5'd0;
  reg        prev_grant_fire = 1'b0;
  reg [2:0]  prev_grant_ch = 3'd0;
  reg        prev_grant_rnw = 1'b0;
  reg [27:1] prev_grant_addr = '0;
  reg        prev_grant_hit = 1'b0;
  reg [2:1]  prev_cached = 2'd0;
  reg [2:0]  prev_pf_valid_1 = 3'd0;
  reg [2:0]  prev_pf_valid_2 = 3'd0;

  wire grant_fire = rst_n && (dut.state == 2'd0) && !DDRAM_BUSY &&
                    dut.grant_valid && !dut.rom_mode_change &&
                    !dut.cache_flush && !DDRAM_ERR_PULSE && !DDRAM_FATAL_FAULT;

  wire ch1_hit = dut.cur_rnw[1] && (
                   (dut.cached[1] && (dut.cache_addr[1][27:3] == dut.cur_addr[1][27:3])) ||
                   (!CFG_ROM_DDR_SAFE && dut.pf_valid[1][0] && (dut.pf_addr[1][0][27:3] == dut.cur_addr[1][27:3])) ||
                   (!CFG_ROM_DDR_SAFE && dut.pf_valid[1][1] && (dut.pf_addr[1][1][27:3] == dut.cur_addr[1][27:3])) ||
                   (!CFG_ROM_DDR_SAFE && dut.pf_valid[1][2] && (dut.pf_addr[1][2][27:3] == dut.cur_addr[1][27:3]))
                 );
  wire ch2_hit = dut.cur_rnw[2] && (
                   (dut.cached[2] && (dut.cache_addr[2][27:3] == dut.cur_addr[2][27:3])) ||
                   (!CFG_ROM_DDR_SAFE && dut.pf_valid[2][0] && (dut.pf_addr[2][0][27:3] == dut.cur_addr[2][27:3])) ||
                   (!CFG_ROM_DDR_SAFE && dut.pf_valid[2][1] && (dut.pf_addr[2][1][27:3] == dut.cur_addr[2][27:3])) ||
                   (!CFG_ROM_DDR_SAFE && dut.pf_valid[2][2] && (dut.pf_addr[2][2][27:3] == dut.cur_addr[2][27:3]))
                 );

  // cover 观察寄存器
  reg cov_seen_prefetch_fill = 1'b0;
  reg cov_seen_prefetch_hit = 1'b0;
  reg cov_seen_ch4_done = 1'b0;
  reg cov_seen_epoch_flush = 1'b0;

  // ==================== 组合仲裁器与全子集公平性检查 ====================
  always @* begin
    if (f_past_valid && rst_n) begin
      if (dut.grant_valid) begin
        assert((dut.grant_ch >= 3'd1) && (dut.grant_ch <= 3'd5));
        assert(dut.pending_req[dut.grant_ch]);
        // 当 fair_ch 同样挂起但本次授予给其他通道时，被授予通道的轮转距离必须严格更近
        if ((fair_ch >= 3'd1) && (fair_ch <= 3'd5) &&
            dut.pending_req[fair_ch] && (dut.grant_ch != fair_ch)) begin
          assert(rr_dist(dut.rr_last_grant, dut.grant_ch) <
                 rr_dist(dut.rr_last_grant, fair_ch));
        end
      end
      if (dut.pending_req == 5'b11111) begin
        assert(dut.grant_valid);
        case (dut.rr_last_grant)
          3'd1: assert(dut.grant_ch == 3'd2);
          3'd2: assert(dut.grant_ch == 3'd3);
          3'd3: assert(dut.grant_ch == 3'd4);
          3'd4: assert(dut.grant_ch == 3'd5);
          default: assert(dut.grant_ch == 3'd1);
        endcase
      end
    end
  end

  always @(posedge DDRAM_CLK) begin
    f_past_valid <= 1'b1;
    prev_rst_n <= rst_n;
    prev_fair_ch <= fair_ch;
    prev_cmd_blocked <= (rst_n && MEM_CMD_VALID && !MEM_CMD_READY);
    prev_cmd_payload <= MEM_CMD_PAYLOAD;
    prev_state <= dut.state;
    prev_active_ch <= dut.active_ch;
    prev_active_addr <= dut.active_addr;
    prev_read_beat <= dut.read_beat;
    prev_cache_epoch <= dut.cache_epoch;
    prev_active_epoch <= dut.active_epoch;
    prev_active_faulted <= dut.active_faulted;
    prev_rom_mode_change <= dut.rom_mode_change;
    prev_cache_flush <= dut.cache_flush;
    prev_err_pulse <= DDRAM_ERR_PULSE;
    prev_dout_ready <= DDRAM_DOUT_READY;
    prev_ch4_inflight <= dut.ch4_write_inflight;
    prev_ddram_done <= DDRAM_DONE;
    prev_ch_rq <= dut.ch_rq;
    prev_new_req_accepted <= dut.accept_new_requests ?
                             {ch5_req, ch4_req, ch3_req, ch2_req, ch1_req} : 5'd0;
    prev_grant_fire <= grant_fire;
    prev_grant_ch <= dut.grant_ch;
    prev_grant_rnw <= (dut.grant_ch == 3'd1) ? dut.cur_rnw[1] :
                      (dut.grant_ch == 3'd2) ? dut.cur_rnw[2] :
                      (dut.grant_ch == 3'd3) ? dut.cur_rnw[3] :
                      (dut.grant_ch == 3'd4) ? dut.cur_rnw[4] : dut.cur_rnw[5];
    prev_grant_addr <= (dut.grant_ch == 3'd1) ? dut.cur_addr[1] :
                       (dut.grant_ch == 3'd2) ? dut.cur_addr[2] :
                       (dut.grant_ch == 3'd3) ? dut.cur_addr[3] :
                       (dut.grant_ch == 3'd4) ? dut.cur_addr[4] : dut.cur_addr[5];
    prev_grant_hit <= (dut.grant_ch == 3'd1) ? ch1_hit :
                      (dut.grant_ch == 3'd2) ? ch2_hit : 1'b0;
    prev_cached <= dut.cached;
    prev_pf_valid_1 <= {dut.pf_valid[1][2], dut.pf_valid[1][1], dut.pf_valid[1][0]};
    prev_pf_valid_2 <= {dut.pf_valid[2][2], dut.pf_valid[2][1], dut.pf_valid[2][0]};

    if (!f_past_valid) begin
      assume(!rst_n);
    end
    // 选定任意恒定通道 fair_ch ∈ {1..5}
    assume((fair_ch >= 3'd1) && (fair_ch <= 3'd5));
    if (f_past_valid)
      assume(fair_ch == prev_fair_ch);

    if (f_past_valid && rst_n && prev_cmd_blocked) begin
      assume(MEM_CMD_VALID);
      assume(MEM_CMD_PAYLOAD == prev_cmd_payload);
    end

    // 有条件公平性计数器更新（按成功仲裁轮次计）
    if (!rst_n) begin
      grants_while_waiting <= 3'd0;
    end else if (!dut.pending_req[fair_ch]) begin
      grants_while_waiting <= 3'd0;
    end else if (grant_fire) begin
      if (dut.grant_ch == fair_ch)
        grants_while_waiting <= 3'd0;
      else
        grants_while_waiting <= grants_while_waiting + 3'd1;
    end

    if (f_past_valid && rst_n) begin
      // ==================== 基本状态与接口安全不变量 ====================
      assert((dut.state == 2'd0) || (dut.state == 2'd1));
      assert((dut.rr_last_grant >= 3'd1) && (dut.rr_last_grant <= 3'd5));
      assert($onehot0(dut.ready));
      assert(!(DDRAM_RD && DDRAM_WE));
      if (DDRAM_RD || DDRAM_WE) begin
        assert((DDRAM_BURSTCNT >= 8'd1) && (DDRAM_BURSTCNT <= 8'd4));
        assert(({1'b0, dut.ram_address[11:3]} + {2'b00, DDRAM_BURSTCNT}) <= 10'd512);
      end
      assert(ch4_write_done == (DDRAM_DONE && dut.ch4_write_inflight));
      if (dut.state == 2'd1) begin
        assert((dut.active_ch >= 3'd1) && (dut.active_ch <= 3'd5));
      end

      // 读返回数据总是按锁存的 resp_addr 对齐，不依赖实时 ch*_addr
      assert(ch1_dout == (dut.resp_addr[1][2] ?
                          {dut.ram_q[1][31:0], dut.ram_q[1][63:32]} : dut.ram_q[1]));
      assert(ch2_dout == (dut.resp_addr[2][2] ?
                          dut.ram_q[2][63:32] : dut.ram_q[2][31:0]));

      // ==================== 通用轮转公平性无界证明（全子集无饥饿） ====================
      // 若 fair_ch 持续挂起，在它获授前最多只能有 4 次其他通道获授
      assert(grants_while_waiting <= 3'd4);
      if (grants_while_waiting != 3'd0) begin
        assert({1'b0, grants_while_waiting} + {1'b0, rr_dist(dut.rr_last_grant, fair_ch)} <= 4'd5);
      end

      // ==================== 逐拍转移：不丢失、不重复、不错配、无失效预取 ====================
      if (prev_rst_n) begin
        // ch4_write_inflight 在 DDRAM_DONE 前绝不提前清除（恢复原 RTL SVA）
        if (prev_ch4_inflight && !prev_ddram_done)
          assert(dut.ch4_write_inflight);

        // 已接收的通道请求在获授前绝不丢失
        for (int c = 1; c <= 5; c++) begin
          if ((prev_ch_rq[c] || prev_new_req_accepted[c]) &&
              !(prev_grant_fire && (prev_grant_ch == c[2:0]))) begin
            assert(dut.ch_rq[c]);
          end
        end

        // epoch 刷新或 ROM 安全模式切换后，所有缓存与预取立即失效且 cache_epoch 递增
        if (prev_rom_mode_change || prev_cache_flush) begin
          assert(dut.cache_epoch == prev_cache_epoch + 32'd1);
          assert(dut.cached == 2'd0);
          assert(!dut.pf_valid[1][0] && !dut.pf_valid[1][1] && !dut.pf_valid[1][2]);
          assert(!dut.pf_valid[2][0] && !dut.pf_valid[2][1] && !dut.pf_valid[2][2]);
        end

        // 读等待阶段响应检查：仅 beat 0 响应 active_ch 且锁存地址；失效/故障时严禁交付或缓存
        if (prev_state == 2'd1) begin
          if (prev_active_faulted && !DDRAM_BUSY) begin
            // 故障排空：不向任何通道发 ready
            assert(dut.ready == 5'd0);
          end else if (prev_dout_ready) begin
            if ((prev_active_epoch != prev_cache_epoch) ||
                prev_rom_mode_change || prev_cache_flush ||
                prev_err_pulse || prev_active_faulted) begin
              // 失效代次/刷新/故障期间严禁返回 ready 或污染缓存/预取
              assert(dut.ready == 5'd0);
              if (!prev_rom_mode_change && !prev_cache_flush) begin
                assert((dut.cached & ~prev_cached) == 2'd0);
                assert(({dut.pf_valid[1][2], dut.pf_valid[1][1], dut.pf_valid[1][0]} &
                        ~prev_pf_valid_1) == 3'd0);
                assert(({dut.pf_valid[2][2], dut.pf_valid[2][1], dut.pf_valid[2][0]} &
                        ~prev_pf_valid_2) == 3'd0);
              end
            end else if ((prev_active_ch <= 3'd2) && (prev_read_beat != 8'd0)) begin
              // 预取 beat（beat > 0）绝不重复触发 ready
              assert(dut.ready == 5'd0);
            end else begin
              // 合法读完成：仅向 active_ch 发 ready，且锁存请求地址
              assert(dut.ready == (5'd1 << (prev_active_ch - 3'd1)));
              assert(dut.resp_addr[prev_active_ch] == prev_active_addr);
            end
          end else begin
            assert(dut.ready == 5'd0);
          end
        end

        // 空闲阶段仲裁授予检查
        if (prev_grant_fire) begin
          assert(dut.rr_last_grant == prev_grant_ch);
          if (!prev_grant_rnw) begin
            // 写操作立即回 ready 给授予通道，并失效对应通道缓存与预取
            assert(dut.ready == (5'd1 << (prev_grant_ch - 3'd1)));
            if (prev_grant_ch == 3'd1) begin
              assert(!dut.cached[1]);
              assert(!dut.pf_valid[1][0] && !dut.pf_valid[1][1] && !dut.pf_valid[1][2]);
            end else if ((prev_grant_ch == 3'd2) || (prev_grant_ch == 3'd3)) begin
              assert(!dut.cached[2]);
              assert(!dut.pf_valid[2][0] && !dut.pf_valid[2][1] && !dut.pf_valid[2][2]);
            end
          end else if (prev_grant_hit) begin
            // 缓存/预取命中：仅授予通道回 ready 且锁存请求地址
            assert(dut.ready == (5'd1 << (prev_grant_ch - 3'd1)));
            assert(dut.resp_addr[prev_grant_ch] == prev_grant_addr);
          end else begin
            // 读未命中：进入 S_WAIT_READ，不提前回 ready，记录 active_ch/active_addr
            assert(dut.ready == 5'd0);
            assert(dut.state == 2'd1);
            assert(dut.active_ch == prev_grant_ch);
            assert(dut.active_addr == prev_grant_addr);
          end
        end else if (prev_state == 2'd0) begin
          assert(dut.ready == 5'd0);
        end
      end

      // ==================== 可达性 Cover ====================
      if (dut.pf_valid[1][0])
        cov_seen_prefetch_fill <= 1'b1;
      if (cov_seen_prefetch_fill && grant_fire && (dut.grant_ch == 3'd1) && ch1_hit)
        cov_seen_prefetch_hit <= 1'b1;
      if (ch4_write_done)
        cov_seen_ch4_done <= 1'b1;
      if (ROM_EPOCH == 32'd1)
        cov_seen_epoch_flush <= 1'b1;
      cover(cov_seen_prefetch_hit);
      cover(cov_seen_ch4_done);
      cover(cov_seen_epoch_flush);
    end
  end
endmodule
