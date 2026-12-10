`timescale 1ns/1ps
`include "../../../src/generated/rtl/ps_pl_contract_generated.vh"

// 单观察地址符号存储器模型（Symbolic Watchpoint BRAM Model）：
// 用 2 个 32-bit 寄存器精确建模双银行 38,400x32 bit XPM 双口 RAM 在任意恒定像素字地址
// watch_word_offset ∈ [0..19199] 处的写优先写入与 1 拍延迟端口 B 读出语义。
// 初始值加载自任意外部符号垃圾数据（模拟旧游戏残帧），且软件复位不清零 BRAM 内容。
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
  // 与顶层 harness 共享的观察字偏移（0..19199）；初始 BRAM 内容为无约束任意值（旧游戏残帧）
  reg [31:0] bank0_watch_word;
  reg [31:0] bank1_watch_word;
  reg [31:0] doutb_reg;

  assign douta = 32'd0;
  assign doutb = doutb_reg;
  assign dbiterra = 1'b0;
  assign dbiterrb = 1'b0;
  assign sbiterra = 1'b0;
  assign sbiterrb = 1'b0;

  wire [15:0] b0_addr = {1'b0, frame_capture_e2e_formal.watch_word_offset};
  wire [15:0] b1_addr = 16'd19200 + {1'b0, frame_capture_e2e_formal.watch_word_offset};

  always @(posedge clka) begin
    if (ena && wea[0]) begin
      if (addra == b0_addr)
        bank0_watch_word <= dina;
      if (addra == b1_addr)
        bank1_watch_word <= dina;
    end
  end

  always @(posedge clkb) begin
    if (rstb) begin
      doutb_reg <= 32'd0;
    end else if (enb) begin
      if (addrb == b0_addr)
        doutb_reg <= bank0_watch_word;
      else if (addrb == b1_addr)
        doutb_reg <= bank1_watch_word;
      else
        doutb_reg <= 32'd0;
    end
  end
endmodule

module frame_capture_e2e_formal (
  input wire        clk,
  input wire        sys_rst_n,
  input wire        sw_reset_axi,
  input wire        pixel_we,
  input wire [15:0] pixel_addr,
  input wire [17:0] pixel_data,
  input wire        bram_en_b,
  input wire [17:0] bram_addr_b,
  // 任意恒定观察像素字索引（0..19199，对应偶数像素 2*w 与奇数像素 2*w+1，覆盖全部 38400 像素）
  input wire [14:0] watch_word_offset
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
    .bram_clk_b(clk), .bram_rst_b(1'b0), .bram_en_b(bram_en_b),
    .bram_we_b(4'b0), .bram_addr_b(bram_addr_b), .bram_din_b(32'b0),
    .bram_dout_b(bram_dout_b)
  );

  function automatic [15:0] pack_pixel_ref(input [17:0] p);
    pack_pixel_ref = {p[17:13], p[11:6], p[5:1]};
  endfunction

  wire [15:0] watch_even_px = {watch_word_offset, 1'b0};
  wire [15:0] watch_odd_px  = {watch_word_offset, 1'b1};
  wire [15:0] b0_addr = {1'b0, watch_word_offset};
  wire [15:0] b1_addr = 16'd19200 + {1'b0, watch_word_offset};
  wire [15:0] pub_watch_addr = frame_buf_idx ? b1_addr : b0_addr;

  reg        f_past_valid = 1'b0;
  reg [14:0] prev_watch_offset = 15'd0;

  // 幽灵端到端数据追踪：记录当前帧为观察字写入的新游戏像素，以及两银行已发布的新游戏像素
  reg [15:0] ghost_even_px = 16'd0;
  reg [31:0] ghost_cur_word = 32'd0;
  reg        ghost_cur_written_pending = 1'b0; // mem_wea 本拍正准备写入 BRAM
  reg        ghost_cur_in_bram = 1'b0;         // 已落盘到当前 write_buf_idx 银行的 BRAM

  reg        pub_b0_fresh = 1'b0;
  reg [31:0] pub_b0_word = 32'd0;
  reg        pub_b1_fresh = 1'b0;
  reg [31:0] pub_b1_word = 32'd0;

  // 上一拍端口 B 对已发布银行观察字的读请求
  reg        prev_read_pub_watch = 1'b0;
  reg [31:0] prev_expected_read_word = 32'd0;

  wire [31:0] ram_b0 = u_capture.i_framebuf_ram.bank0_watch_word;
  wire [31:0] ram_b1 = u_capture.i_framebuf_ram.bank1_watch_word;

  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    prev_watch_offset <= watch_word_offset;

    // 观察像素字固定在合法 GBA 帧范围 [0..19199]（覆盖 0..38399 全部像素）
    assume(watch_word_offset < 15'd19200);
    if (f_past_valid)
      assume(watch_word_offset == prev_watch_offset);
    if (!f_past_valid)
      assume(!sys_rst_n);

    // 跟踪端口 B 对已发布银行观察字的读取（仅在 VALID 有效时发起）
    if (f_past_valid && capture_rst_n &&
        ((frame_status & `PS_PL_FRAME_STATUS_VALID) != 0) &&
        bram_en_b && (bram_addr_b[17:2] == pub_watch_addr)) begin
      prev_read_pub_watch <= 1'b1;
      prev_expected_read_word <= frame_buf_idx ? pub_b1_word : pub_b0_word;
    end else begin
      prev_read_pub_watch <= 1'b0;
    end

    // 幽灵写追踪与发布追踪（完全跟随软件复位，不清零 BRAM 本体）
    if (!capture_rst_n) begin
      ghost_even_px <= 16'd0;
      ghost_cur_word <= 32'd0;
      ghost_cur_written_pending <= 1'b0;
      ghost_cur_in_bram <= 1'b0;
      pub_b0_fresh <= 1'b0;
      pub_b0_word <= 32'd0;
      pub_b1_fresh <= 1'b0;
      pub_b1_word <= 32'd0;
    end else begin
      if (ghost_cur_written_pending) begin
        ghost_cur_written_pending <= 1'b0;
        ghost_cur_in_bram <= 1'b1;
      end

      if (u_capture.frame_publish_pending) begin
        if (u_capture.publish_buf_idx) begin
          pub_b1_fresh <= 1'b1;
          pub_b1_word <= ghost_cur_word;
        end else begin
          pub_b0_fresh <= 1'b1;
          pub_b0_word <= ghost_cur_word;
        end
        ghost_cur_in_bram <= 1'b0;
        ghost_cur_written_pending <= 1'b0;
        if (pixel_we && (pixel_addr == 16'd0)) begin
          if (watch_even_px == 16'd0)
            ghost_even_px <= pack_pixel_ref(pixel_data);
        end
      end else if (pixel_we && (pixel_addr == 16'd0)) begin
        ghost_cur_in_bram <= 1'b0;
        ghost_cur_written_pending <= 1'b0;
        if (watch_even_px == 16'd0)
          ghost_even_px <= pack_pixel_ref(pixel_data);
      end else if (pixel_we) begin
        if (u_capture.frame_active &&
            (pixel_addr == u_capture.expected_pixel_addr) &&
            (pixel_addr < 16'd38400)) begin
          if (pixel_addr == watch_even_px) begin
            ghost_even_px <= pack_pixel_ref(pixel_data);
          end else if (pixel_addr == watch_odd_px) begin
            ghost_cur_word <= {pack_pixel_ref(pixel_data), ghost_even_px};
            ghost_cur_written_pending <= 1'b1;
          end
        end else begin
          ghost_cur_in_bram <= 1'b0;
          ghost_cur_written_pending <= 1'b0;
        end
      end
    end

    // ==================== 无界端到端像素一致性定理（1-归纳） ====================
    if (f_past_valid) begin
      // 1. 复用基础状态与银行互斥不变量
      assert(u_capture.expected_pixel_addr <= 16'd38399);
      if (u_capture.frame_active)
        assert(u_capture.expected_pixel_addr >= 16'd1);
      if (u_capture.frame_publish_pending) begin
        assert(u_capture.frame_active);
        assert(u_capture.expected_pixel_addr == 16'd38399);
        assert(u_capture.mem_wea);
        assert(u_capture.publish_buf_idx == u_capture.write_buf_idx);
      end
      if (frame_seq != 32'd0)
        assert(u_capture.write_buf_idx == ~frame_buf_idx);
      if (u_capture.mem_wea) begin
        assert(u_capture.frame_active);
        assert(u_capture.mem_addra < 16'd38400);
        if (u_capture.write_buf_idx == 1'b0)
          assert(u_capture.mem_addra < 16'd19200);
        else
          assert(u_capture.mem_addra >= 16'd19200);
        if (u_capture.frame_publish_pending) begin
          assert(u_capture.mem_addra == (u_capture.write_buf_idx ? 16'd38399 : 16'd19199));
        end else begin
          assert(u_capture.expected_pixel_addr >= 16'd2);
          assert(!u_capture.expected_pixel_addr[0]);
          assert(u_capture.mem_addra == ((u_capture.write_buf_idx ? 16'd19200 : 16'd0) +
                                         {1'b0, (u_capture.expected_pixel_addr - 16'd1) >> 1}));
        end
      end

      // 2. 正在捕获的当前帧：跨过观察字后，新游戏像素必已写入当前写银行 BRAM
      assert(!(ghost_cur_written_pending && ghost_cur_in_bram));
      if (u_capture.frame_active && (u_capture.expected_pixel_addr == watch_odd_px)) begin
        assert(u_capture.even_pixel_latched == ghost_even_px);
      end
      if (ghost_cur_written_pending) begin
        assert(u_capture.frame_active);
        assert(u_capture.mem_wea);
        assert(u_capture.mem_addra == (u_capture.write_buf_idx ? b1_addr : b0_addr));
        assert(u_capture.mem_dina == ghost_cur_word);
        assert((u_capture.expected_pixel_addr == (watch_odd_px + 16'd1)) ||
               ((watch_odd_px == 16'd38399) && u_capture.frame_publish_pending));
      end
      if (u_capture.frame_active && (u_capture.expected_pixel_addr > watch_odd_px)) begin
        assert(ghost_cur_written_pending || ghost_cur_in_bram);
      end
      if (u_capture.frame_publish_pending) begin
        if (watch_odd_px == 16'd38399)
          assert(ghost_cur_written_pending);
        else
          assert(ghost_cur_in_bram);
      end
      if (ghost_cur_in_bram) begin
        assert(u_capture.frame_active);
        assert(u_capture.expected_pixel_addr > watch_odd_px);
        assert(!u_capture.mem_wea ||
               (u_capture.mem_addra != (u_capture.write_buf_idx ? b1_addr : b0_addr)));
        if (u_capture.write_buf_idx == 1'b0)
          assert(ram_b0 == ghost_cur_word);
        else
          assert(ram_b1 == ghost_cur_word);
      end

      // 3. 已发布帧绝无旧游戏残帧：VALID 有效时，已发布银行观察字必等于本游戏新帧像素，
      //    且在写入对侧银行期间保持不变
      if (frame_seq != 32'd0) begin
        if (frame_buf_idx == 1'b0) begin
          assert(pub_b0_fresh);
          assert(ram_b0 == pub_b0_word);
        end else begin
          assert(pub_b1_fresh);
          assert(ram_b1 == pub_b1_word);
        end
      end

      // 4. 端口 B 端到端读出定理：PS 读取已发布银行任意像素字，1 拍后必得到新帧打包像素
      if (prev_read_pub_watch) begin
        assert(bram_dout_b == prev_expected_read_word);
      end

      // 覆盖目标：在任意非零像素位置完成写入并通过 BRAM 观察寄存器落盘
      cover(capture_rst_n && (watch_word_offset == 15'd1) &&
            ghost_cur_in_bram && (ghost_cur_word == 32'hA5A5_5A5A));
    end
  end
endmodule
