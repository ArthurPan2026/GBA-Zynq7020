// SyncRamDualByteEnable_core（确定性 behavioral 模式）无界形式化验证。
// 同时实例化 write_first 与 read_first 两种写模式，使用符号观察地址 watch_addr
// 证明：字节写使能精准掩码、非重叠字节合并保留、同地址重叠字节 Port B 严格胜出、
// 以及两种写模式的 1 拍读返回语义完全符合契约。
module sync_ram_be_formal (
  input wire        clk,
  input wire [5:0]  addr_a,
  input wire [31:0] datain_a,
  input wire        we_a,
  input wire [3:0]  be_a,
  input wire [5:0]  addr_b,
  input wire [31:0] datain_b,
  input wire        we_b,
  input wire [3:0]  be_b,
  input wire [5:0]  watch_addr
);
  localparam [8*11-1:0] PRIM_BEHAVIORAL =
      {8'b0, 8'h62, 8'h65, 8'h68, 8'h61, 8'h76, 8'h69, 8'h6f, 8'h72, 8'h61, 8'h6c};
  localparam [8*11-1:0] MODE_WRITE_FIRST =
      {8'h77, 8'h72, 8'h69, 8'h74, 8'h65, 8'h5f, 8'h66, 8'h69, 8'h72, 8'h73, 8'h74};
  localparam [8*11-1:0] MODE_READ_FIRST =
      {8'b0, 8'h72, 8'h65, 8'h61, 8'h64, 8'h5f, 8'h66, 8'h69, 8'h72, 8'h73, 8'h74};

  wire [31:0] dout_wf_a, dout_wf_b;
  wire [31:0] dout_rf_a, dout_rf_b;

  SyncRamDualByteEnable_core #(
    .BYTE_WIDTH(8), .ADDR_WIDTH(6), .BYTES(4),
    .MEMORY_PRIMITIVE(PRIM_BEHAVIORAL),
    .WRITE_MODE(MODE_WRITE_FIRST)
  ) u_wf (
    .clk(clk),
    .addr_a(addr_a), .datain_a(datain_a), .dataout_a(dout_wf_a), .we_a(we_a), .be_a(be_a),
    .addr_b(addr_b), .datain_b(datain_b), .dataout_b(dout_wf_b), .we_b(we_b), .be_b(be_b)
  );

  SyncRamDualByteEnable_core #(
    .BYTE_WIDTH(8), .ADDR_WIDTH(6), .BYTES(4),
    .MEMORY_PRIMITIVE(PRIM_BEHAVIORAL),
    .WRITE_MODE(MODE_READ_FIRST)
  ) u_rf (
    .clk(clk),
    .addr_a(addr_a), .datain_a(datain_a), .dataout_a(dout_rf_a), .we_a(we_a), .be_a(be_a),
    .addr_b(addr_b), .datain_b(datain_b), .dataout_b(dout_rf_b), .we_b(we_b), .be_b(be_b)
  );

  function automatic [31:0] apply_be(input [31:0] base, input [31:0] din, input [3:0] mask);
    integer k;
    begin
      apply_be = base;
      for (k = 0; k < 4; k = k + 1)
        if (mask[k]) apply_be[k*8 +: 8] = din[k*8 +: 8];
    end
  endfunction

  wire [3:0] eff_wea = we_a ? be_a : 4'b0000;
  wire [3:0] eff_web = we_b ? be_b : 4'b0000;

  reg        f_past_valid = 1'b0;
  reg [5:0]  prev_watch_addr = 6'd0;
  reg [31:0] prev_wf_watch = 32'd0;
  reg [31:0] prev_rf_watch = 32'd0;
  reg [31:0] prev_wf_old_a = 32'd0;
  reg [31:0] prev_wf_old_b = 32'd0;
  reg [31:0] prev_rf_old_a = 32'd0;
  reg [31:0] prev_rf_old_b = 32'd0;
  reg [5:0]  prev_addr_a = 6'd0;
  reg [5:0]  prev_addr_b = 6'd0;
  reg [3:0]  prev_wea = 4'd0;
  reg [3:0]  prev_web = 4'd0;
  reg [31:0] prev_din_a = 32'd0;
  reg [31:0] prev_din_b = 32'd0;

  // 独立参考计算：同地址双口冲突时先合入 Port A，再由 Port B 覆盖重叠字节
  wire [31:0] exp_wf_watch_a = (prev_addr_a == prev_watch_addr)
                               ? apply_be(prev_wf_watch, prev_din_a, prev_wea)
                               : prev_wf_watch;
  wire [31:0] exp_wf_watch   = (prev_addr_b == prev_watch_addr)
                               ? apply_be(exp_wf_watch_a, prev_din_b, prev_web)
                               : exp_wf_watch_a;

  wire [31:0] exp_rf_watch_a = (prev_addr_a == prev_watch_addr)
                               ? apply_be(prev_rf_watch, prev_din_a, prev_wea)
                               : prev_rf_watch;
  wire [31:0] exp_rf_watch   = (prev_addr_b == prev_watch_addr)
                               ? apply_be(exp_rf_watch_a, prev_din_b, prev_web)
                               : exp_rf_watch_a;

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_watch_addr <= watch_addr;
    prev_wf_watch <= u_wf.GEN_BEHAVIORAL.mem[watch_addr];
    prev_rf_watch <= u_rf.GEN_BEHAVIORAL.mem[watch_addr];
    prev_wf_old_a <= u_wf.GEN_BEHAVIORAL.mem[addr_a];
    prev_wf_old_b <= u_wf.GEN_BEHAVIORAL.mem[addr_b];
    prev_rf_old_a <= u_rf.GEN_BEHAVIORAL.mem[addr_a];
    prev_rf_old_b <= u_rf.GEN_BEHAVIORAL.mem[addr_b];
    prev_addr_a <= addr_a;
    prev_addr_b <= addr_b;
    prev_wea <= eff_wea;
    prev_web <= eff_web;
    prev_din_a <= datain_a;
    prev_din_b <= datain_b;

    if (f_past_valid) begin
      assume(watch_addr == prev_watch_addr);

      // 1. 观察地址存储内容精确符合字节掩码与 Port B 冲突胜出规则
      assert(u_wf.GEN_BEHAVIORAL.mem[watch_addr] == exp_wf_watch);
      assert(u_rf.GEN_BEHAVIORAL.mem[watch_addr] == exp_rf_watch);

      // 2. write_first 模式 1 拍读出契约（端口各自反映本口写入后的值）
      assert(dout_wf_a == ((|prev_wea) ? apply_be(prev_wf_old_a, prev_din_a, prev_wea) : prev_wf_old_a));
      assert(dout_wf_b == ((|prev_web) ? apply_be(prev_wf_old_b, prev_din_b, prev_web) : prev_wf_old_b));

      // 3. read_first 模式 1 拍读出契约（端口各自返回写入前旧值）
      assert(dout_rf_a == prev_rf_old_a);
      assert(dout_rf_b == prev_rf_old_b);

      // 覆盖目标：同地址双口部分重叠字节写入冲突（Port A 写 byte0/1，Port B 写 byte1/2，Port B 覆盖 byte1）
      cover((prev_addr_a == watch_addr) && (prev_addr_b == watch_addr) &&
            (prev_wea == 4'b0011) && (prev_web == 4'b0110) &&
            (prev_din_a[15:8] != prev_din_b[15:8]) &&
            (u_wf.GEN_BEHAVIORAL.mem[watch_addr][7:0] == prev_din_a[7:0]) &&
            (u_wf.GEN_BEHAVIORAL.mem[watch_addr][15:8] == prev_din_b[15:8]) &&
            (u_wf.GEN_BEHAVIORAL.mem[watch_addr][23:16] == prev_din_b[23:16]) &&
            (u_wf.GEN_BEHAVIORAL.mem[watch_addr][31:24] == prev_wf_watch[31:24]));
    end
  end
endmodule
