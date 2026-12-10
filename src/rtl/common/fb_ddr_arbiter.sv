//------------------------------------------------------------------------------
// @file fb_ddr_arbiter.sv
// @module-contract
// 职责: 帧缓存桥接层；帧缓存写入、BRAM 抓帧与大图像桥接逻辑，连接核心像素流和外部显示/调试通路。
// 上游: GBA core 像素/largeimg 写请求和 PS BRAM 读口。
// 下游: BRAM 抓帧、DDR framebuffer 写通道、显示帧序号。
// 时钟域: clk100/clk_core/clk_100/s_axi_aclk 等，具体以端口命名为准。
// 复位: 低有效复位 rst_n 或 core 内部复位信号，按模块端口定义生效。
// 关键协议: 内部 DDRAM 请求/ready、读数据有效、突发长度和预取命中共同决定一次访问何时完成。
// 设计注意点: 把 core 的原始帧写入可被 PS/显示侧读取的缓冲区，并维护帧开始、双缓冲索引和缩放写地址；本注释只解释设计意图，不改变 RTL/XDC 功能。
//------------------------------------------------------------------------------
`include "../../generated/rtl/ps_pl_contract_generated.vh"

module fb_ddr_arbiter (
  input  logic         clk,
  input  logic         rst_n,

  input  logic [27:1]  wr_addr,
  input  logic [63:0]  wr_data,
  input  logic         wr_req,
  output logic         wr_ack,

  output logic [27:1]  ch5_addr,
  output logic [63:0]  ch5_din,
  output logic         ch5_req,
  output logic         ch5_rnw,
  input  logic         ch5_ready
);

  typedef enum logic [1:0] {
    IDLE,
    WAIT_DONE
  } state_t;

  state_t state;

  // @process-purpose: 在 clk 时钟域处理帧缓存桥接层的请求、事件或计数条件，并把结果锁存为下游可采样的控制/状态信号。
  // @process-mechanism: !rst_n 时先回到初始/安全状态；wr_req 作为有效时选择对应处理分支；默认分支清除单拍脉冲并保持寄存器，触发条件满足时在时钟沿锁存 state、ch5_addr、ch5_din、ch5_rnw、ch5_req、wr_ack，形成下游可采样的同步状态、单拍脉冲或握手响应。
  // @process-result: 结果是 state、ch5_addr、ch5_din、ch5_rnw、ch5_req、wr_ack 等信号只在明确时钟沿变化，下游可以把它们视为同步有效的控制或数据边界。
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state            <= IDLE;
      ch5_addr         <= '0;
      ch5_din          <= '0;
      ch5_rnw          <= 1'b0;
      ch5_req          <= 1'b0;
      wr_ack           <= 1'b0;
    end else begin
      ch5_req <= 1'b0;
      wr_ack  <= 1'b0;

      case (state)
        IDLE: begin
          if (wr_req) begin
            ch5_addr        <= wr_addr;
            ch5_din         <= wr_data;
            ch5_rnw         <= 1'b0;
            ch5_req         <= 1'b1;
            state           <= WAIT_DONE;
          end
        end

        WAIT_DONE: begin
          if (ch5_ready) begin
            wr_ack <= 1'b1;
            state <= IDLE;
          end
        end

        default: begin
          state <= IDLE;
        end
      endcase
    end
  end

endmodule

// Two-flop synchronizer shared by the GBA software-reset path and its formal
// frame-capture cut. Keeping this module separate avoids elaborating the full
// Zynq system when proving reset-to-descriptor behavior.
module gba_sw_reset_sync (
  input  wire clk,
  input  wire rst_n,
  input  wire reset_async,
  output wire reset_sync
);
  (* ASYNC_REG = "TRUE" *) reg reset_meta;
  (* ASYNC_REG = "TRUE" *) reg reset_sync_reg;

  assign reset_sync = reset_sync_reg;

  always @(posedge clk) begin
    if (!rst_n) begin
      reset_meta <= 1'b0;
      reset_sync_reg <= 1'b0;
    end else begin
      reset_meta <= reset_async;
      reset_sync_reg <= reset_meta;
    end
  end
endmodule

module gba_frame_capture_bram (
  input  logic         wr_clk,
  input  logic         wr_rst_n,
  input  logic [15:0]  pixel_addr,
  input  logic [17:0]  pixel_data,
  input  logic         pixel_we,
  output logic [31:0]  frame_seq,
  output logic         frame_buf_idx,
  output logic [31:0]  frame_status,
  output logic [31:0]  bank0_gen,
  output logic [31:0]  bank1_gen,
  input  logic         bram_clk_b,
  input  logic         bram_rst_b,
  input  logic         bram_en_b,
  input  logic [3:0]   bram_we_b,
  input  logic [17:0]  bram_addr_b,
  input  logic [31:0]  bram_din_b,
  output logic [31:0]  bram_dout_b
);

  localparam int unsigned FRAME_PIXELS = 240 * 160;
  localparam int unsigned FRAME_WORDS  = FRAME_PIXELS / 2;
  localparam int unsigned MEM_WORDS    = FRAME_WORDS * 2;
  localparam int unsigned MEM_ADDR_W   = 16;

  logic        write_buf_idx;
  logic [15:0] even_pixel_latched;
  logic [MEM_ADDR_W-1:0] mem_addra;
  logic [MEM_ADDR_W-1:0] mem_addrb;
  logic [31:0] mem_dina;
  logic        mem_wea;
  logic        frame_active;
  logic [15:0] expected_pixel_addr;
  logic        frame_publish_pending;
  logic        publish_buf_idx;
  logic        frame_partial;
  logic        frame_error;
  logic [31:0] bank0_generation;
  logic [31:0] bank1_generation;

  always_comb begin
    frame_status = 32'd0;
    if (frame_seq != 32'd0) frame_status |= `PS_PL_FRAME_STATUS_VALID;
    if (frame_active && !write_buf_idx)
      frame_status |= `PS_PL_FRAME_STATUS_BANK0_WRITING;
    if (frame_active && write_buf_idx)
      frame_status |= `PS_PL_FRAME_STATUS_BANK1_WRITING;
    if (frame_partial) frame_status |= `PS_PL_FRAME_STATUS_PARTIAL;
    if (frame_error) frame_status |= `PS_PL_FRAME_STATUS_ERROR;
    if (frame_buf_idx) frame_status |= `PS_PL_FRAME_STATUS_PUBLISHED_BANK1;
  end

  assign bank0_gen = bank0_generation;
  assign bank1_gen = bank1_generation;

  // @process-purpose: 封装帧缓存桥接层中重复使用的纯组合换算规则，避免地址/位域规则散落在调用点。
  // @process-mechanism: 从 18-bit RGB666 输入中截取 R[5:1]、G[5:0]、B[4:0]，压成帧缓存使用的 RGB565 半字。
  // @process-result: 结果是调用点或后级逻辑得到无状态的组合返回/选择值，不引入额外寄存器、握手或跨时钟域副作用。
  function automatic logic [15:0] pack_pixel(input logic [17:0] pixel);
    pack_pixel = {pixel[17:13], pixel[11:6], pixel[5:1]};
  endfunction

  assign mem_addrb = bram_addr_b[17:2];

  xpm_memory_tdpram #(
    .ADDR_WIDTH_A            (MEM_ADDR_W),
    .ADDR_WIDTH_B            (MEM_ADDR_W),
    .AUTO_SLEEP_TIME         (0),
    .BYTE_WRITE_WIDTH_A      (32),
    .BYTE_WRITE_WIDTH_B      (8),
    .CASCADE_HEIGHT          (0),
    .CLOCKING_MODE           ("independent_clock"),
    .ECC_MODE                ("no_ecc"),
    .MEMORY_INIT_FILE        ("none"),
    .MEMORY_INIT_PARAM       (""),
    .MEMORY_OPTIMIZATION     ("true"),
    .MEMORY_PRIMITIVE        ("block"),
    .RAM_DECOMP              ("power"),
    .MEMORY_SIZE             (MEM_WORDS * 32),
    .MESSAGE_CONTROL         (0),
    .READ_DATA_WIDTH_A       (32),
    .READ_DATA_WIDTH_B       (32),
    .READ_LATENCY_A          (1),
    .READ_LATENCY_B          (1),
    .READ_RESET_VALUE_A      ("0"),
    .READ_RESET_VALUE_B      ("0"),
    .RST_MODE_A              ("SYNC"),
    .RST_MODE_B              ("SYNC"),
    .SIM_ASSERT_CHK          (0),
    .USE_EMBEDDED_CONSTRAINT (0),
    .USE_MEM_INIT            (0),
    .WAKEUP_TIME             ("disable_sleep"),
    .WRITE_DATA_WIDTH_A      (32),
    .WRITE_DATA_WIDTH_B      (32),
    .WRITE_MODE_A            ("write_first"),
    .WRITE_MODE_B            ("read_first")
  ) i_framebuf_ram (
    .addra          (mem_addra),
    .addrb          (mem_addrb),
    .clka           (wr_clk),
    .clkb           (bram_clk_b),
    .dina           (mem_dina),
    .dinb           (bram_din_b),
    .douta          (),
    .doutb          (bram_dout_b),
    .ena            (mem_wea),
    .enb            (bram_en_b),
    .injectdbiterra (1'b0),
    .injectdbiterrb (1'b0),
    .injectsbiterra (1'b0),
    .injectsbiterrb (1'b0),
    .regcea         (1'b1),
    .regceb         (1'b1),
    .rsta           (1'b0),
    .rstb           (bram_rst_b),
    .sleep          (1'b0),
    .wea            (mem_wea),
    .web            (bram_we_b),
    .dbiterra       (),
    .dbiterrb       (),
    .sbiterra       (),
    .sbiterrb       ()
  );

  // @process-purpose: 在 wr_clk 时钟域处理帧缓存桥接层的请求、事件或计数条件，并把结果锁存为下游可采样的控制/状态信号。
  // @process-mechanism: !wr_rst_n、pixel_we、pixel_addr == 16'd0 作为有效时选择对应处理分支；默认分支清除单拍脉冲并保持寄存器，触发条件满足时在时钟沿锁存 write_buf_idx、even_pixel_latched、mem_addra、mem_dina、mem_wea、frame_seq，形成下游可采样的同步状态、单拍脉冲或握手响应。
  // @process-result: 结果是 write_buf_idx、even_pixel_latched、mem_addra、mem_dina、mem_wea、frame_seq 等信号只在明确时钟沿变化，下游可以把它们视为同步有效的控制或数据边界。
  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      write_buf_idx       <= 1'b0;
      even_pixel_latched  <= 16'd0;
      mem_addra           <= '0;
      mem_dina            <= 32'd0;
      mem_wea             <= 1'b0;
      frame_seq           <= 32'd0;
      frame_buf_idx       <= 1'b0;
      frame_active        <= 1'b0;
      expected_pixel_addr <= 16'd0;
      frame_publish_pending <= 1'b0;
      publish_buf_idx     <= 1'b0;
      frame_partial       <= 1'b0;
      frame_error         <= 1'b0;
      bank0_generation    <= 32'd0;
      bank1_generation    <= 32'd0;
    end else begin
      mem_wea <= 1'b0;

      // Publish one cycle after the final registered BRAM write. The reset
      // input is also asserted for each ROM software reset, invalidating the
      // old descriptor without wasting cycles clearing the dual-bank RAM.
      if (frame_publish_pending) begin
        frame_publish_pending <= 1'b0;
        frame_buf_idx         <= publish_buf_idx;
        frame_seq             <= frame_seq + 32'd1;
        write_buf_idx         <= ~publish_buf_idx;
        frame_active          <= 1'b0;
        frame_partial         <= 1'b0;
        frame_error           <= 1'b0;
        if (publish_buf_idx)
          bank1_generation <= bank1_generation + 32'd1;
        else
          bank0_generation <= bank0_generation + 32'd1;

        // Normally there are many cycles between the last source pixel and
        // the next SOF. Still accept an immediate SOF on the publication edge;
        // the next odd pixel will use the newly selected write bank.
        if (pixel_we && (pixel_addr == 16'd0)) begin
          frame_active        <= 1'b1;
          expected_pixel_addr <= 16'd1;
          even_pixel_latched  <= pack_pixel(pixel_data);
        end else if (pixel_we) begin
          frame_partial <= 1'b1;
          frame_error   <= 1'b1;
        end
      end else if (pixel_we && (pixel_addr == 16'd0)) begin
        // A new SOF is the only resynchronization point. If it interrupts an
        // active frame, keep the diagnostic bit set until a valid full frame
        // has subsequently been published.
        frame_partial         <= frame_active;
        frame_error           <= 1'b0;
        frame_active          <= 1'b1;
        expected_pixel_addr   <= 16'd1;
        even_pixel_latched    <= pack_pixel(pixel_data);
      end else if (pixel_we) begin
        if (frame_active && (pixel_addr == expected_pixel_addr) &&
            (pixel_addr < FRAME_PIXELS)) begin
          if (!pixel_addr[0]) begin
            even_pixel_latched <= pack_pixel(pixel_data);
          end else begin
            mem_addra <= (write_buf_idx ? MEM_ADDR_W'(FRAME_WORDS) : MEM_ADDR_W'(0))
                       + {{(MEM_ADDR_W-15){1'b0}}, pixel_addr[15:1]};
            mem_dina <= {pack_pixel(pixel_data), even_pixel_latched};
            mem_wea  <= 1'b1;
          end

          if (pixel_addr == (FRAME_PIXELS - 1)) begin
            frame_publish_pending <= 1'b1;
            publish_buf_idx       <= write_buf_idx;
          end else begin
            expected_pixel_addr <= pixel_addr + 16'd1;
          end
        end else begin
          // Never publish a frame assembled from a skipped/repeated pixel or
          // from a tail address left over from an earlier ROM generation.
          frame_active  <= 1'b0;
          frame_partial <= 1'b1;
          frame_error   <= 1'b1;
        end
      end
    end
  end

endmodule

module fb_largeimg_bridge (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   display_frame_idx,
  input  logic [25:0]  largeimg_addr,
  input  logic [63:0]  largeimg_data,
  input  logic         largeimg_req,
  output logic [27:1]  wr_addr,
  output logic [63:0]  wr_data,
  output logic         wr_req
);

  localparam logic [25:0] FB_REGION_BASE  = 26'h2000000;
  localparam logic [25:0] FB_FRAME_STRIDE = 26'h0080000;
  localparam logic [25:0] FB_LINE_STRIDE  = 26'd640;
  localparam logic [25:0] FB_X_OFFSET     = 26'd80;
  localparam logic [25:0] FB_Y_OFFSET     = 26'd51200;

  logic [1:0] active_frame_idx;
  logic [1:0] target_frame_idx;
  logic       frame_start;
  logic [10:0] src_row;
  logic [8:0]  src_x;
  logic [25:0] write_addr_core;

  // @process-purpose: 封装帧缓存桥接层中重复使用的纯组合换算规则，避免地址/位域规则散落在调用点。
  // @process-mechanism: 根据当前显示 frame_idx 选择不被扫描输出占用的后备帧：显示 0 写 2，显示 1 写 0，其余写 1。
  // @process-result: 结果是调用点或后级逻辑得到无状态的组合返回/选择值，不引入额外寄存器、握手或跨时钟域副作用。
  function automatic logic [1:0] backbuffer_frame_idx(input logic [1:0] frame_idx);
    case (frame_idx)
      2'd0:    backbuffer_frame_idx = 2'd2;
      2'd1:    backbuffer_frame_idx = 2'd0;
      default: backbuffer_frame_idx = 2'd1;
    endcase
  endfunction

  function automatic logic [25:0] frame_offset(input logic [1:0] frame_idx);
    case (frame_idx)
      2'd0:    frame_offset = 26'h0000000;
      2'd1:    frame_offset = FB_FRAME_STRIDE;
      default: frame_offset = (FB_FRAME_STRIDE << 1);
    endcase
  endfunction

  assign frame_start = largeimg_req && (largeimg_addr[19:0] == 20'd0);
  assign src_row = largeimg_addr[19:9];
  assign src_x = largeimg_addr[8:0];
  assign target_frame_idx = frame_start ? backbuffer_frame_idx(display_frame_idx)
                                        : active_frame_idx;
  assign write_addr_core =
    FB_REGION_BASE
    + frame_offset(target_frame_idx)
    + FB_Y_OFFSET
    + ({15'd0, src_row} * FB_LINE_STRIDE)
    + FB_X_OFFSET
    + {17'd0, src_x};

  assign wr_addr = {write_addr_core, 1'b0};
  assign wr_data = largeimg_data;
  assign wr_req  = largeimg_req;

  // @process-purpose: 在 clk 时钟域处理帧缓存桥接层的请求、事件或计数条件，并把结果锁存为下游可采样的控制/状态信号。
  // @process-mechanism: !rst_n 时先回到初始/安全状态；frame_start 作为有效时选择对应处理分支；默认分支清除单拍脉冲并保持寄存器，触发条件满足时在时钟沿锁存 active_frame_idx，形成下游可采样的同步状态、单拍脉冲或握手响应。
  // @process-result: 结果是 active_frame_idx 等信号只在明确时钟沿变化，下游可以把它们视为同步有效的控制或数据边界。
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      active_frame_idx <= 2'd2;
    end else if (frame_start) begin
      active_frame_idx <= backbuffer_frame_idx(display_frame_idx);
    end
  end

endmodule

module fb_native_scale_writer (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   display_frame_idx,
  input  logic [15:0]  pixel_addr,
  input  logic [17:0]  pixel_data,
  input  logic         pixel_we,
  output logic [27:1]  wr_addr,
  output logic [63:0]  wr_data,
  output logic         wr_req,
  input  logic         wr_ack
);

  localparam logic [25:0] FB_REGION_BASE  = 26'h2000000;
  localparam logic [25:0] FB_FRAME_STRIDE = 26'h0080000;
  localparam logic [25:0] FB_LINE_STRIDE  = 26'd640;
  localparam logic [25:0] FB_FIELD_STRIDE = 26'd1280;
  localparam logic [25:0] FB_X_OFFSET     = 26'd80;
  localparam logic [25:0] FB_Y_OFFSET     = 26'd51200;
  localparam int unsigned LINE_PIXELS     = 240;
  localparam int unsigned NUM_LINE_BUFS   = 8;
  localparam int unsigned BUF_IDX_W       = $clog2(NUM_LINE_BUFS);
  localparam logic [BUF_IDX_W-1:0] LAST_BUF_IDX = NUM_LINE_BUFS - 1;
  localparam int unsigned LINEBUF_DEPTH   = NUM_LINE_BUFS * LINE_PIXELS;
  localparam int unsigned LINEBUF_ADDR_W  = $clog2(LINEBUF_DEPTH);

  typedef enum logic [1:0] {
    W_IDLE,
    W_FETCH,
    W_SEND,
    W_WAIT_ACK
  } wr_state_t;

  // Each completed source line expands into 480 single-beat DDR writes.
  // A 2-line ping-pong buffer is not enough once ch1 traffic and AXI response
  // latency are present, because capture can wrap back and overwrite the line
  // that the writer is still draining. Keep a small FIFO of completed lines so
  // the GPU's bursty line output is decoupled from the DDR write latency.
  logic [7:0]  queued_y     [0:NUM_LINE_BUFS-1];
  logic [1:0]  queued_frame [0:NUM_LINE_BUFS-1];
  logic [LINEBUF_ADDR_W-1:0] linebuf_wr_addr;
  logic [LINEBUF_ADDR_W-1:0] linebuf_rd_addr;
  logic [17:0] linebuf_rd_data;
  logic        frame_start;
  logic        capture_accept;
  logic        capture_seq_ok;

  wr_state_t wr_state;

  logic [BUF_IDX_W-1:0] capture_buf_idx;
  logic [7:0]  capture_x;
  logic [7:0]  capture_y;
  logic [1:0]  capture_frame;
  logic        capture_synced;
  logic [15:0] last_pixel_addr;

  logic [BUF_IDX_W-1:0] fifo_head_idx;
  logic [BUF_IDX_W:0]   queued_line_count;
  logic [BUF_IDX_W-1:0] active_buf_idx;
  logic [7:0]  active_y;
  logic [1:0]  active_frame;
  logic [7:0]  write_x;
  logic        write_stage;

  logic [17:0] write_pixel;
  logic [31:0] write_pixel_rgb;
  logic [25:0] write_addr_core;

  // @process-purpose: 封装帧缓存桥接层中重复使用的纯组合换算规则，避免地址/位域规则散落在调用点。
  // @process-mechanism: 根据当前显示 frame_idx 选择不被扫描输出占用的后备帧：显示 0 写 2，显示 1 写 0，其余写 1。
  // @process-result: 结果是调用点或后级逻辑得到无状态的组合返回/选择值，不引入额外寄存器、握手或跨时钟域副作用。
  function automatic logic [1:0] backbuffer_frame_idx(input logic [1:0] frame_idx);
    case (frame_idx)
      2'd0:    backbuffer_frame_idx = 2'd2;
      2'd1:    backbuffer_frame_idx = 2'd0;
      default: backbuffer_frame_idx = 2'd1;
    endcase
  endfunction

  function automatic logic [25:0] frame_offset(input logic [1:0] frame_idx);
    case (frame_idx)
      2'd0:    frame_offset = 26'h0000000;
      2'd1:    frame_offset = FB_FRAME_STRIDE;
      default: frame_offset = (FB_FRAME_STRIDE << 1);
    endcase
  endfunction

  function automatic logic [31:0] expand_pixel(input logic [17:0] pixel);
    expand_pixel = {
      8'h00,
      pixel[5:0],   pixel[5:4],
      pixel[11:6],  pixel[11:10],
      pixel[17:12], pixel[17:16]
    };
  endfunction

  function automatic logic [BUF_IDX_W-1:0] next_buf_idx(input logic [BUF_IDX_W-1:0] idx);
    if (idx == LAST_BUF_IDX) begin
      next_buf_idx = '0;
    end else begin
      next_buf_idx = idx + {{BUF_IDX_W-1{1'b0}}, 1'b1};
    end
  endfunction

  function automatic logic [LINEBUF_ADDR_W-1:0] linebuf_base_addr(input logic [BUF_IDX_W-1:0] idx);
    case (idx)
      3'd0:    linebuf_base_addr = LINEBUF_ADDR_W'(0);
      3'd1:    linebuf_base_addr = LINEBUF_ADDR_W'(240);
      3'd2:    linebuf_base_addr = LINEBUF_ADDR_W'(480);
      3'd3:    linebuf_base_addr = LINEBUF_ADDR_W'(720);
      3'd4:    linebuf_base_addr = LINEBUF_ADDR_W'(960);
      3'd5:    linebuf_base_addr = LINEBUF_ADDR_W'(1200);
      3'd6:    linebuf_base_addr = LINEBUF_ADDR_W'(1440);
      default: linebuf_base_addr = LINEBUF_ADDR_W'(1680);
    endcase
  endfunction

  function automatic logic [LINEBUF_ADDR_W-1:0] linebuf_addr(
    input logic [BUF_IDX_W-1:0] buf_idx,
    input logic [7:0]           pixel_x
  );
    linebuf_addr = linebuf_base_addr(buf_idx) + {{(LINEBUF_ADDR_W-8){1'b0}}, pixel_x};
  endfunction

  xpm_memory_tdpram #(
    .ADDR_WIDTH_A            (LINEBUF_ADDR_W),
    .ADDR_WIDTH_B            (LINEBUF_ADDR_W),
    .AUTO_SLEEP_TIME         (0),
    .BYTE_WRITE_WIDTH_A      (18),
    .BYTE_WRITE_WIDTH_B      (18),
    .CASCADE_HEIGHT          (0),
    .CLOCKING_MODE           ("common_clock"),
    .ECC_MODE                ("no_ecc"),
    .MEMORY_INIT_FILE        ("none"),
    .MEMORY_INIT_PARAM       (""),
    .MEMORY_OPTIMIZATION     ("true"),
    .MEMORY_PRIMITIVE        ("block"),
    .MEMORY_SIZE             (LINEBUF_DEPTH * 18),
    .MESSAGE_CONTROL         (0),
    .READ_DATA_WIDTH_A       (18),
    .READ_DATA_WIDTH_B       (18),
    .READ_LATENCY_A          (1),
    .READ_LATENCY_B          (1),
    .READ_RESET_VALUE_A      ("0"),
    .READ_RESET_VALUE_B      ("0"),
    .RST_MODE_A              ("SYNC"),
    .RST_MODE_B              ("SYNC"),
    .SIM_ASSERT_CHK          (0),
    .USE_EMBEDDED_CONSTRAINT (0),
    .USE_MEM_INIT            (0),
    .WAKEUP_TIME             ("disable_sleep"),
    .WRITE_DATA_WIDTH_A      (18),
    .WRITE_DATA_WIDTH_B      (18),
    .WRITE_MODE_A            ("write_first"),
    .WRITE_MODE_B            ("read_first")
  ) i_linebuf_ram (
    .addra          (linebuf_wr_addr),
    .addrb          (linebuf_rd_addr),
    .clka           (clk),
    .clkb           (clk),
    .dina           (pixel_data),
    .dinb           (18'd0),
    .douta          (),
    .doutb          (linebuf_rd_data),
    .ena            (capture_accept),
    .enb            (1'b1),
    .injectdbiterra (1'b0),
    .injectdbiterrb (1'b0),
    .injectsbiterra (1'b0),
    .injectsbiterrb (1'b0),
    .regcea         (1'b1),
    .regceb         (1'b1),
    .rsta           (1'b0),
    .rstb           (1'b0),
    .sleep          (1'b0),
    .wea            (capture_accept),
    .web            (1'b0),
    .dbiterra       (),
    .dbiterrb       (),
    .sbiterra       (),
    .sbiterrb       ()
  );

  // @process-purpose: 为帧缓存桥接层生成本拍组合选择，供后级时序块或输出端口立即使用。
  // @process-mechanism: 先给组合输出默认值，再按当前状态和请求覆盖下一拍要采样的地址、数据、写使能或队列控制信号。
  // @process-result: 结果是调用点或后级逻辑得到无状态的组合返回/选择值，不引入额外寄存器、握手或跨时钟域副作用。
  always_comb begin
    frame_start = pixel_we && (pixel_addr == 16'd0);
    capture_seq_ok = pixel_we && capture_synced && (pixel_addr == (last_pixel_addr + 16'd1));
    capture_accept = frame_start || capture_seq_ok;
    linebuf_wr_addr = frame_start ? linebuf_addr(capture_buf_idx, 8'd0)
                                  : linebuf_addr(capture_buf_idx, capture_x);
    write_pixel = linebuf_rd_data;
    write_pixel_rgb = expand_pixel(write_pixel);
    write_addr_core =
      FB_REGION_BASE
      + frame_offset(active_frame)
      + FB_Y_OFFSET
      + ({18'd0, active_y} * FB_FIELD_STRIDE)
      + (write_stage ? FB_LINE_STRIDE : 26'd0)
      + FB_X_OFFSET
      + {17'd0, write_x, 1'b0};

    wr_addr = {write_addr_core, 1'b0};
    wr_data = {write_pixel_rgb, write_pixel_rgb};
  end

  // @process-purpose: 在 clk 时钟域处理帧缓存桥接层的请求、事件或计数条件，并把结果锁存为下游可采样的控制/状态信号。
  // @process-mechanism: !rst_n 时先回到初始/安全状态；pixel_we、frame_start 作为有效时选择对应处理分支；默认分支清除单拍脉冲并保持寄存器，触发条件满足时在时钟沿锁存 wr_state、wr_req、capture_buf_idx、capture_x、capture_y、capture_frame，形成下游可采样的同步状态、单拍脉冲或握手响应。
  // @process-result: 结果是 wr_state、wr_req、capture_buf_idx、capture_x、capture_y、capture_frame 等信号只在明确时钟沿变化，下游可以把它们视为同步有效的控制或数据边界。
  always_ff @(posedge clk) begin
    logic line_done;
    logic [7:0] line_y;
    logic [1:0] line_frame;
    logic [BUF_IDX_W-1:0] line_buf_idx;
    logic queue_push;
    logic queue_pop;
    logic push_allowed;
    logic [BUF_IDX_W:0] queue_count_after_pop;

    if (!rst_n) begin
      wr_state       <= W_IDLE;
      wr_req         <= 1'b0;
      capture_buf_idx <= '0;
      capture_x      <= 8'd0;
      capture_y      <= 8'd0;
      capture_frame  <= 2'd2;
      capture_synced <= 1'b0;
      last_pixel_addr <= 16'd0;
      fifo_head_idx  <= '0;
      queued_line_count <= '0;
      active_buf_idx <= '0;
      active_y       <= 8'd0;
      active_frame   <= 2'd2;
      write_x        <= 8'd0;
      write_stage    <= 1'b0;
      linebuf_rd_addr <= '0;
    end else begin
      wr_req         <= 1'b0;
      line_done      = 1'b0;
      line_y         = 8'd0;
      line_frame     = 2'd0;
      line_buf_idx   = capture_buf_idx;
      queue_push     = 1'b0;
      queue_pop      = 1'b0;
      queue_count_after_pop = queued_line_count;

      if (pixel_we) begin
        if (frame_start) begin
          capture_synced <= 1'b1;
          last_pixel_addr <= 16'd0;
          capture_x <= 8'd1;
          capture_y <= 8'd0;
          capture_frame <= backbuffer_frame_idx(display_frame_idx);
        end else if (!capture_synced || !capture_seq_ok) begin
          capture_synced <= 1'b0;
          capture_x <= 8'd0;
          capture_y <= 8'd0;
        end else if (capture_x == 8'd239) begin
          last_pixel_addr <= pixel_addr;
          line_done  = 1'b1;
          line_y     = capture_y;
          line_frame = capture_frame;
          line_buf_idx = capture_buf_idx;
          queue_push = 1'b1;

          capture_x <= 8'd0;
          if (capture_y == 8'd159) begin
            capture_y     <= 8'd0;
            capture_frame <= backbuffer_frame_idx(display_frame_idx);
          end else begin
            capture_y <= capture_y + 8'd1;
          end
        end else begin
          last_pixel_addr <= pixel_addr;
          capture_x <= capture_x + 8'd1;
        end
      end

      case (wr_state)
        W_IDLE: begin
          if (queued_line_count != 0) begin
            active_buf_idx <= fifo_head_idx;
            active_y       <= queued_y[fifo_head_idx];
            active_frame   <= queued_frame[fifo_head_idx];
            write_x      <= 8'd0;
            write_stage  <= 1'b0;
            linebuf_rd_addr <= linebuf_addr(fifo_head_idx, 8'd0);
            wr_state     <= W_FETCH;
          end
        end

        W_FETCH: begin
          wr_state <= W_SEND;
        end

        W_SEND: begin
          wr_req   <= 1'b1;
          wr_state <= W_WAIT_ACK;
        end

        W_WAIT_ACK: begin
          if (wr_ack) begin
            if (!write_stage) begin
              write_stage <= 1'b1;
              wr_state    <= W_SEND;
            end else if (write_x == 8'd239) begin
              queue_pop = 1'b1;
              wr_state  <= W_IDLE;
            end else begin
              write_x        <= write_x + 8'd1;
              write_stage    <= 1'b0;
              linebuf_rd_addr <= linebuf_addr(active_buf_idx, write_x + 8'd1);
              wr_state       <= W_FETCH;
            end
          end
        end

        default: begin
          wr_state <= W_IDLE;
        end
      endcase

      if (queue_pop) begin
        fifo_head_idx <= next_buf_idx(fifo_head_idx);
        queue_count_after_pop = queued_line_count - {{BUF_IDX_W{1'b0}}, 1'b1};
      end

      push_allowed = (queue_count_after_pop < (NUM_LINE_BUFS - 1));
      if (queue_push && push_allowed) begin
        queued_y[line_buf_idx]     <= line_y;
        queued_frame[line_buf_idx] <= line_frame;
        capture_buf_idx            <= next_buf_idx(capture_buf_idx);

        if (!queue_pop && (queued_line_count == 0)) begin
          fifo_head_idx <= line_buf_idx;
        end

        queued_line_count <= queue_count_after_pop + {{BUF_IDX_W{1'b0}}, 1'b1};
      end else begin
        queued_line_count <= queue_count_after_pop;
      end
    end
  end

endmodule
