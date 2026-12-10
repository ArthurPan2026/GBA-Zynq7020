// CDC toggle mailbox 形式化 harness（multiclock 模式，1-归纳无界证明）。
// 两个时钟直接作为自由顶层输入，SBY 在每个全局步自由决定是否产生边沿；
// 共享复位：每个时钟域在复位为低时至少采样 2 个时钟沿后才同时释放，
// 对应 RTL 契约 "Reset both clock domains from the same system reset epoch"。
module cdc_mailbox_formal #(
  parameter bit ASSUME_DST_READY = 1'b0
) (
  input wire          src_clk,
  input wire          dst_clk,
  input wire          src_valid,
  input wire [2719:0] src_payload,
  input wire          dst_ready
);
  localparam integer WIDTH = 2720; // zynq_gba_top.v 中最大生产实例宽度

  reg [1:0] src_rst_edges = 2'd0;
  reg [1:0] dst_rst_edges = 2'd0;
  wire rst_n = (src_rst_edges == 2'd2) && (dst_rst_edges == 2'd2);

  always @(posedge src_clk)
    if (src_rst_edges != 2'd2) src_rst_edges <= src_rst_edges + 2'd1;
  always @(posedge dst_clk)
    if (dst_rst_edges != 2'd2) dst_rst_edges <= dst_rst_edges + 2'd1;

  wire src_ready;
  wire src_busy;
  wire src_req_toggle;
  wire src_ack_toggle;
  wire [WIDTH-1:0] src_ack_payload;
  wire dst_valid;
  wire [WIDTH-1:0] dst_payload;

  cdc_toggle_mailbox #(.WIDTH(WIDTH)) dut (
    .src_clk(src_clk), .src_rst_n(rst_n), .src_valid(src_valid),
    .src_payload(src_payload), .src_ready(src_ready), .src_busy(src_busy),
    .src_req_toggle(src_req_toggle), .src_ack_toggle(src_ack_toggle),
    .src_ack_payload(src_ack_payload), .dst_clk(dst_clk), .dst_rst_n(rst_n),
    .dst_valid(dst_valid), .dst_payload(dst_payload), .dst_ready(dst_ready)
  );

  wire s = dut.src_req_toggle;
  wire a = dut.dst_ack_toggle;
  wire [2:0] rs = dut.req_sync;
  wire [1:0] as = dut.ack_sync;

  // ==================== 独立期望状态模型（每域同拍更新、全局步即时比对，确保 1-归纳） ====================
  reg             exp_src_req = 1'b0;
  reg [WIDTH-1:0] exp_payload_hold = '0;
  reg             exp_dst_valid = 1'b0;
  reg             exp_dst_ack = 1'b0;
  reg [WIDTH-1:0] exp_dst_payload = '0;

  // 有界响应计数（各自按本域时钟沿计数）
  reg [2:0] dst_wait = 3'd0;
  reg [1:0] src_wait = 2'd0;

  // 完整往返 cover 观察寄存器
  reg cov_seen_src = 1'b0;
  reg cov_seen_dst = 1'b0;
  reg cov_roundtrip = 1'b0;

  always @(posedge src_clk) begin
    if (!rst_n) begin
      exp_src_req <= 1'b0;
      exp_payload_hold <= '0;
      src_wait <= 2'd0;
    end else begin
      // 仅且必在 src_valid && !src_busy 握手时翻转请求并锁存 payload；busy 期间绝不覆盖
      if (src_valid && !src_busy) begin
        exp_src_req <= ~exp_src_req;
        exp_payload_hold <= src_payload;
        if (src_payload[15:0] == 16'hA55A)
          cov_seen_src <= 1'b1;
      end
      if (src_busy && (s == a))
        src_wait <= src_wait + 2'd1;
      else
        src_wait <= 2'd0;
      if (cov_seen_dst && src_ready)
        cov_roundtrip <= 1'b1;
    end
  end

  always @(posedge dst_clk) begin
    if (!rst_n) begin
      exp_dst_valid <= 1'b0;
      exp_dst_ack <= 1'b0;
      exp_dst_payload <= '0;
      dst_wait <= 3'd0;
    end else begin
      // 接收端：无数据时收到翻转请求则锁存 payload 并置 valid；背压时保持不变；握手时翻转 ack 并清 valid
      if (!exp_dst_valid && (rs[2] != exp_dst_ack)) begin
        exp_dst_valid <= 1'b1;
        exp_dst_payload <= exp_payload_hold;
      end else if (exp_dst_valid && dst_ready) begin
        exp_dst_valid <= 1'b0;
        exp_dst_ack <= ~exp_dst_ack;
        if (cov_seen_src && (exp_dst_payload[15:0] == 16'hA55A))
          cov_seen_dst <= 1'b1;
      end
      if ((s != a) && !dst_valid)
        dst_wait <= dst_wait + 3'd1;
      else
        dst_wait <= 3'd0;
    end
  end

  // 下游就绪假设仅用于 liveness 变体
  always @* begin
    if (ASSUME_DST_READY)
      assume(dst_ready);
  end

  // ==================== 全局 1-归纳安全与有界响应断言（任意时钟交错逐步成立） ====================
  always @* begin
    assert(src_rst_edges <= 2'd2);
    assert(dst_rst_edges <= 2'd2);

    // 复位阶段各域采样复位沿后的归纳衔接不变量
    if ((src_rst_edges >= 2'd1) && !rst_n) begin
      assert(!s);
      assert(as == 2'b00);
      assert(dut.payload_hold == '0);
      assert(!exp_src_req);
      assert(exp_payload_hold == '0);
      assert(src_wait == 2'd0);
    end
    if ((dst_rst_edges >= 2'd1) && !rst_n) begin
      assert(!a);
      assert(rs == 3'b000);
      assert(!dst_valid);
      assert(dst_payload == '0);
      assert(!exp_dst_valid);
      assert(!exp_dst_ack);
      assert(exp_dst_payload == '0);
      assert(dst_wait == 3'd0);
    end

    if (rst_n) begin
      // 独立参考模型与 DUT 全 2720 位精确一致：
      // 直接等价证明：busy 时 payload_hold 不覆盖、背压时 dst_valid/dst_payload 稳定、
      // req/ack 翻转与握手严格一一对应且绝不重复交付
      assert(s == exp_src_req);
      assert(dut.payload_hold == exp_payload_hold);
      assert(dst_valid == exp_dst_valid);
      assert(a == exp_dst_ack);
      assert(dst_payload == exp_dst_payload);
      assert(src_ready == !src_busy);
      assert(src_ack_payload == dut.payload_hold);

      // 全局 4 相握手同步链单调推进与有界响应不变量
      if (s == a) begin
        assert(rs == {3{s}});
        assert(!dst_valid);
        assert(dst_wait == 3'd0);
        assert((as == {~s, ~s}) || (as == {~s, s}) || (as == {s, s}));
        if (as == {~s, ~s}) assert(src_wait == 2'd0);
        if (as == {~s, s})  assert(src_wait == 2'd1);
        if (as == {s, s})   assert((src_wait == 2'd0) || (src_wait == 2'd2));
      end else begin
        assert(as == {2{a}});
        assert(src_busy);
        assert(src_wait == 2'd0);
        assert((rs == {3{a}}) || (rs == {a, a, s}) ||
               (rs == {a, s, s}) || (rs == {3{s}}));
        if (rs == {3{a}})    assert(dst_wait == 3'd0);
        if (rs == {a, a, s}) assert(dst_wait == 3'd1);
        if (rs == {a, s, s}) assert(dst_wait == 3'd2);
        if ((rs == {3{s}}) && !dst_valid) assert(dst_wait == 3'd3);
        if (dst_valid) begin
          assert(rs == {3{s}});
          assert(dst_payload == dut.payload_hold);
          assert((dst_wait == 3'd4) || (dst_wait == 3'd0));
        end
      end

      // 有界响应上界（只要两时钟持续翻转，请求 <=4 dst 沿交付、确认 <=2 src 沿返回）
      assert(dst_wait <= 3'd4);
      assert(src_wait <= 2'd2);
    end

    // 完整往返 cover：共享复位释放 -> 源端发送 A55A -> 目标端收到 -> 确认回传源端恢复就绪
    cover(rst_n && cov_seen_src && cov_seen_dst && cov_roundtrip);
  end
endmodule

module cdc_mailbox_liveness_formal (
  input wire          src_clk,
  input wire          dst_clk,
  input wire          src_valid,
  input wire [2719:0] src_payload,
  input wire          dst_ready
);
  cdc_mailbox_formal #(.ASSUME_DST_READY(1'b1)) u_live (
    .src_clk(src_clk),
    .dst_clk(dst_clk),
    .src_valid(src_valid),
    .src_payload(src_payload),
    .dst_ready(dst_ready)
  );
endmodule
