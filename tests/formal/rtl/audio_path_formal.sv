// 音频双通路无界形式化验证：
// 1) pcm_audio_axis_formal：验证 gba_pcm_audio_axis 的 16 项 FIFO 顺序、背压稳定、24-bit 左对齐与溢出粘滞。
// 2) i2s_transmitter_formal：验证 i2s_transmitter 的小数分频界限、MCLK/BCLK/LRCLK 比例、
//    原子双声道锁存、单拍 sample_ce 与 MSB 优先 16-bit 串行输出。
module pcm_audio_axis_formal (
  input wire        clk_100,
  input wire        rst_n,
  input wire        sample_ce,
  input wire [15:0] sample_left,
  input wire [15:0] sample_right,
  input wire        m_axis_tready
);
  localparam integer DEPTH = 16;
  wire [47:0] m_axis_tdata;
  wire        m_axis_tvalid;
  wire        overflow_sticky;

  gba_pcm_audio_axis #(
    .FIFO_DEPTH(DEPTH),
    .FIFO_ADDR_WIDTH(4)
  ) dut (
    .clk_100(clk_100), .rst_n(rst_n),
    .sample_ce(sample_ce), .sample_left(sample_left), .sample_right(sample_right),
    .m_axis_tdata(m_axis_tdata), .m_axis_tvalid(m_axis_tvalid),
    .m_axis_tready(m_axis_tready), .overflow_sticky(overflow_sticky)
  );

  // 独立 16 项参考 FIFO 模型（无损验证保序、满载同拍 push+pop 与溢出语义）
  reg        f_past_valid = 1'b0;
  reg        prev_rst_n = 1'b0;
  reg        prev_blocked = 1'b0;
  reg [47:0] prev_tdata = 48'd0;
  reg        prev_overflow = 1'b0;

  reg [47:0] ref_mem [0:DEPTH-1];
  reg [3:0]  ref_wr = 4'd0;
  reg [3:0]  ref_rd = 4'd0;
  reg [4:0]  ref_cnt = 5'd0;
  reg        ref_ovf = 1'b0;

  // 任意恒定观察槽位 idx ∈ [0..15]，使 16 项阵列等价性成为 1-归纳性质
  wire [47:0] packed_in = {sample_right, 8'h00, sample_left, 8'h00};
  wire ref_pop = (ref_cnt != 5'd0) && m_axis_tready;
  wire ref_space = (ref_cnt < 5'd16) || ref_pop;
  wire ref_push = sample_ce && ref_space;

  // cover 观察寄存器
  reg cov_seen_full_pushpop = 1'b0;
  reg cov_seen_overflow = 1'b0;

  integer i;
  always @(posedge clk_100) begin
    f_past_valid <= 1'b1;
    prev_rst_n <= rst_n;
    prev_blocked <= (rst_n && m_axis_tvalid && !m_axis_tready);
    prev_tdata <= m_axis_tdata;
    prev_overflow <= overflow_sticky;

    if (!f_past_valid)
      assume(!rst_n);

    if (!rst_n) begin
      ref_wr <= 4'd0;
      ref_rd <= 4'd0;
      ref_cnt <= 5'd0;
      ref_ovf <= 1'b0;
    end else begin
      if (sample_ce && !ref_space)
        ref_ovf <= 1'b1;
      if (ref_push) begin
        ref_mem[ref_wr] <= packed_in;
        ref_wr <= ref_wr + 4'd1;
      end
      if (ref_pop)
        ref_rd <= ref_rd + 4'd1;
      case ({ref_push, ref_pop})
        2'b10: ref_cnt <= ref_cnt + 5'd1;
        2'b01: ref_cnt <= ref_cnt - 5'd1;
        default: ref_cnt <= ref_cnt;
      endcase
    end

    if (f_past_valid && rst_n) begin
      // 1. 占用界限、指针与参考 FIFO 精确同步
      assert(dut.count <= 5'd16);
      assert(dut.count == ref_cnt);
      assert(dut.wr_ptr == ref_wr);
      assert(dut.rd_ptr == ref_rd);
      assert(overflow_sticky == ref_ovf);
      assert(m_axis_tvalid == (ref_cnt != 5'd0));
      assert(((ref_wr - ref_rd) & 4'hF) == ref_cnt[3:0]);

      // 2. 所有有效槽位数据严格保序且符合 24-bit 左对齐打包格式
      for (i = 0; i < DEPTH; i = i + 1) begin
        if (({1'b0, (i[3:0] - ref_rd)}) < ref_cnt) begin
          assert(dut.fifo_mem[i] == ref_mem[i]);
          assert(dut.fifo_mem[i][7:0] == 8'h00);
          assert(dut.fifo_mem[i][31:24] == 8'h00);
        end
      end
      if (m_axis_tvalid) begin
        assert(m_axis_tdata == ref_mem[ref_rd]);
        assert(m_axis_tdata[7:0] == 8'h00);
        assert(m_axis_tdata[31:24] == 8'h00);
      end

      // 3. AXI4-Stream 背压稳定性与溢出粘滞性
      if (prev_rst_n && prev_blocked) begin
        assert(m_axis_tvalid);
        assert(m_axis_tdata == prev_tdata);
      end
      if (prev_rst_n && prev_overflow)
        assert(overflow_sticky);

      // 4. 可达性 cover：满 16 项同时读写（无溢出），随后触发背压溢出
      if ((dut.count == 5'd16) && sample_ce && m_axis_tready && !overflow_sticky)
        cov_seen_full_pushpop <= 1'b1;
      if (cov_seen_full_pushpop && overflow_sticky)
        cov_seen_overflow <= 1'b1;
      cover(cov_seen_overflow);
    end
  end
endmodule

module i2s_transmitter_formal (
  input wire        clk_100,
  input wire        rst_n,
  input wire [15:0] audio_l,
  input wire [15:0] audio_r
);
  wire ac_mclk;
  wire ac_bclk;
  wire ac_pblrc;
  wire ac_pbdat;
  wire ac_muten;
  wire sample_ce;

  i2s_transmitter dut (
    .clk_100(clk_100), .rst_n(rst_n),
    .audio_l(audio_l), .audio_r(audio_r),
    .ac_mclk(ac_mclk), .ac_bclk(ac_bclk),
    .ac_pblrc(ac_pblrc), .ac_pbdat(ac_pbdat),
    .ac_muten(ac_muten), .sample_ce(sample_ce)
  );

  reg        f_past_valid = 1'b0;
  reg        prev_rst_n = 1'b0;
  reg        prev_mclk_edge = 1'b0;
  reg        prev_mclk = 1'b0;
  reg        prev_i2s_ce = 1'b0;
  reg        prev_msclk = 1'b0;
  reg        prev_bclk = 1'b0;
  reg        prev_lrclk = 1'b0;
  reg [4:0]  prev_bit_cnt = 5'd1;
  reg [15:0] prev_left_latched = 16'd0;
  reg [15:0] prev_right_latched = 16'd0;
  reg [15:0] prev_audio_l = 16'd0;
  reg [15:0] prev_audio_r = 16'd0;
  reg        prev_sample_ce = 1'b0;

  // cover 观察寄存器
  reg        cov_saw_sample_ce = 1'b0;

  always @(posedge clk_100) begin
    f_past_valid <= 1'b1;
    prev_rst_n <= rst_n;
    prev_mclk_edge <= dut.mclk_edge_ce;
    prev_mclk <= ac_mclk;
    prev_i2s_ce <= dut.i2s_ce;
    prev_msclk <= dut.msclk;
    prev_bclk <= ac_bclk;
    prev_lrclk <= ac_pblrc;
    prev_bit_cnt <= dut.bit_cnt;
    prev_left_latched <= dut.left_latched;
    prev_right_latched <= dut.right_latched;
    prev_audio_l <= audio_l;
    prev_audio_r <= audio_r;
    prev_sample_ce <= sample_ce;

    if (!f_past_valid)
      assume(!rst_n);

    if (f_past_valid && rst_n) begin
      // 1. 静态范围与时钟分频不变量
      assert(ac_muten == 1'b1);
      assert(dut.mclk_accum < 32'd100_000_000);
      assert(dut.mclk_to_bclk_div <= 3'd7);
      assert((dut.bit_cnt >= 5'd1) && (dut.bit_cnt <= 5'd16));

      if (prev_rst_n) begin
        // 2. MCLK 与 BCLK 边沿严格由对应分频使能驱动
        assert((ac_mclk != prev_mclk) == prev_mclk_edge);
        if (prev_i2s_ce) begin
          assert(ac_bclk == prev_msclk);
          assert(dut.msclk == ~prev_msclk);
        end else begin
          assert(ac_bclk == prev_bclk);
          assert(dut.msclk == prev_msclk);
        end

        // 3. LRCLK 仅在每声道第 16 位结束（bit_cnt==16 且 msclk==1 且 i2s_ce==1）翻转
        if (prev_i2s_ce && prev_msclk && (prev_bit_cnt == 5'd16)) begin
          assert(ac_pblrc == ~prev_lrclk);
          assert(dut.bit_cnt == 5'd1);
        end else begin
          assert(ac_pblrc == prev_lrclk);
          if (prev_i2s_ce && prev_msclk)
            assert(dut.bit_cnt == (prev_bit_cnt + 5'd1));
          else
            assert(dut.bit_cnt == prev_bit_cnt);
        end

        // 4. sample_ce 为单拍脉冲，仅在右声道末位边界触发并同拍原子锁存左右声道
        if (prev_sample_ce)
          assert(!sample_ce);
        if (prev_i2s_ce && prev_msclk && (prev_bit_cnt == 5'd16) && prev_lrclk) begin
          assert(sample_ce);
          assert(dut.left_latched == prev_audio_l);
          assert(dut.right_latched == prev_audio_r);
        end else begin
          assert(!sample_ce);
          assert(dut.left_latched == prev_left_latched);
          assert(dut.right_latched == prev_right_latched);
        end

        // 5. MSB 优先 16-bit 串行位精确对应当前声道锁存采样
        if (prev_i2s_ce && prev_msclk) begin
          assert(ac_pbdat == (prev_lrclk
            ? prev_right_latched[5'd16 - prev_bit_cnt]
            : prev_left_latched[5'd16 - prev_bit_cnt]));
        end
      end

      // 覆盖目标：复位后实际产生 sample_ce 并完成左声道翻转切换
      if (sample_ce)
        cov_saw_sample_ce <= 1'b1;
      cover(cov_saw_sample_ce && !ac_pblrc && (dut.bit_cnt == 5'd2));
    end
  end
endmodule

// 生产 100 MHz -> 48 kHz 分频覆盖顶层：第 0 拍复位后保持释放，使 BTOR2 在 ~1150 拍内直接见证 sample_ce 与声道切换
module i2s_transmitter_cover (
  input wire        clk_100,
  input wire        rst_n,
  input wire [15:0] audio_l,
  input wire [15:0] audio_r
);
  reg f_past_valid = 1'b0;
  always @(posedge clk_100) begin
    f_past_valid <= 1'b1;
    assume(rst_n == f_past_valid);
  end

  i2s_transmitter_formal u_cov (
    .clk_100(clk_100), .rst_n(rst_n),
    .audio_l(audio_l), .audio_r(audio_r)
  );
endmodule
