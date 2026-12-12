`timescale 1ns/1ps
`include "../../../src/generated/rtl/ps_pl_contract_generated.vh"

// axi_lite_ctrl_regs 无界安全与可达性形式化验证 harness。
// 覆盖完整 AXI4-Lite 从设备读写握手稳定性、全部 5 条原 RTL SVA（busy 期间 4 类邮箱
// payload 锁定与 BIOS 写就绪门控）、越权 busy 写置协议错、ACK 原子锁存应答序号与快照、
// 只读 ABI 常量保护、以及 REG_COMMIT / REG_SW_RESET 精确语义。
module axi_lite_ctrl_regs_formal (
  input logic        clk,
  input logic        rst_n,

  input logic [11:0] s_axi_awaddr,
  input logic        s_axi_awvalid,
  input logic [31:0] s_axi_wdata,
  input logic [3:0]  s_axi_wstrb,
  input logic        s_axi_wvalid,
  input logic        s_axi_bready,
  input logic [11:0] s_axi_araddr,
  input logic        s_axi_arvalid,
  input logic        s_axi_rready,

  input logic        irq_vsync_pulse,
  input logic        irq_error_pulse,
  input logic [31:0] sys_error_in,

  input logic        bios_wr_src_ready,
  input logic        bios_wr_src_req_toggle,
  input logic        bios_wr_src_ack_toggle,
  input logic [43:0] bios_wr_src_ack_payload,

  input logic [4:0]  stat_mem_status,
  input logic [3:0]  stat_mem_error,
  input logic [27:0] stat_mem_error_addr,
  input logic [31:0] stat_rom_epoch,
  input logic        mem_cmd_src_ready,
  input logic        mem_cmd_src_req_toggle,
  input logic        mem_cmd_src_ack_toggle,
  input logic [63:0] mem_cmd_src_ack_payload,

  input logic [255:0] stat_perf_snapshot,
  input logic        perf_snap_src_ready,
  input logic        perf_snap_src_req_toggle,
  input logic        perf_snap_src_ack_toggle,
  input logic [31:0] perf_snap_src_ack_payload,
  input logic        frame_snap_src_ready,
  input logic        frame_snap_src_req_toggle,
  input logic        frame_snap_src_ack_toggle,
  input logic [31:0] frame_snap_src_ack_payload,
  input logic [31:0] stat_frame_snap_status,
  input logic [31:0] stat_frame_snap_seq,
  input logic [31:0] stat_frame_snap_bank0_gen,
  input logic [31:0] stat_frame_snap_bank1_gen,
  input logic [31:0] stat_frame_snap_rom_epoch,

  input logic        save_snap_src_ready,
  input logic        save_snap_src_req_toggle,
  input logic        save_snap_src_ack_toggle,
  input logic [31:0] save_snap_src_ack_payload,
  input logic [31:0] stat_save_snap_counters,
  input logic [31:0] stat_save_snap_status,
  input logic [31:0] stat_save_snap_sram_gen,
  input logic [31:0] stat_save_snap_flash_gen,
  input logic [31:0] stat_save_snap_eeprom_gen,

  input logic        save_ack_src_ready,
  input logic        save_ack_src_req_toggle,
  input logic        save_ack_src_ack_toggle,
  input logic [65:0] save_ack_src_ack_payload
);
  wire        s_axi_awready;
  wire        s_axi_wready;
  wire [1:0]  s_axi_bresp;
  wire        s_axi_bvalid;
  wire        s_axi_arready;
  wire [31:0] s_axi_rdata;
  wire [1:0]  s_axi_rresp;
  wire        s_axi_rvalid;
  wire        irq_out;

  wire [31:0] cfg_ctrl;
  wire [9:0]  cfg_keys;
  wire [24:0] cfg_max_pak_addr;
  wire [15:0] cfg_cycle_precalc;
  wire [31:0] cfg_rtc_timestamp;
  wire [31:0] cfg_rtc_timestamp_saved;
  wire [1:0]  cfg_display_frame_idx;
  wire        cfg_sw_reset;
  wire        cfg_commit_toggle;
  wire [11:0] cfg_bios_wr_addr;
  wire [31:0] cfg_bios_wr_data;
  wire        cfg_bios_wr_req_toggle;
  wire        bios_wr_src_valid;
  wire [43:0] bios_wr_src_payload;

  wire [31:0] cfg_mem_cmd;
  wire [31:0] cfg_mem_cmd_seq;
  wire        mem_cmd_src_valid;
  wire [63:0] mem_cmd_src_payload;
  wire        perf_snap_src_valid;
  wire [31:0] perf_snap_src_payload;
  wire        frame_snap_src_valid;
  wire [31:0] frame_snap_src_payload;
  wire        save_snap_src_valid;
  wire [31:0] save_snap_src_payload;
  wire        save_ack_src_valid;
  wire [65:0] save_ack_src_payload;

  wire [5:0]  cfg_feature_ctrl;
  wire        cfg_feature_action_save_toggle;
  wire        cfg_feature_action_load_toggle;
  wire        cfg_feature_action_cheat_push_toggle;
  wire        cfg_feature_action_cheat_clear_toggle;
  wire        cfg_feature_action_rtc_new_toggle;
  wire [2:0]  cfg_savestate_slot;
  wire [31:0] cfg_cheat_flags;
  wire [31:0] cfg_cheat_addr;
  wire [31:0] cfg_cheat_compare;
  wire [31:0] cfg_cheat_replace;
  wire [23:0] cfg_sensor_input;
  wire [31:0] cfg_rtc_in_savedtime_lo;
  wire [31:0] cfg_rtc_in_savedtime_hi;

  axi_lite_ctrl_regs dut (
    .clk(clk), .rst_n(rst_n),
    .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
    .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
    .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
    .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
    .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
    .stat_cycles_missing(14'd0), .stat_cycles_vsync_speed(16'd0), .stat_fb_frame_idx(2'd0),
    .stat_physical_keys(10'd0),
    .stat_debug_cpu_pc(32'd0), .stat_debug_cpu_mixed(32'd0),
    .stat_debug_cpu_r0(32'd0), .stat_debug_cpu_r1(32'd0), .stat_debug_cpu_r2(32'd0),
    .stat_debug_cpu_r4(32'd0), .stat_debug_cpu_cpuset(32'd0),
    .stat_ddr_atom_word0(32'd0), .stat_ddr_atom_word1(32'd0),
    .stat_ddr_atom_next0(32'd0), .stat_ddr_atom_next1(32'd0), .stat_ddr_atom_stat(32'd0),
    .stat_debug_irq(32'd0), .stat_debug_irq_ext(32'd0), .stat_debug_dma(32'd0), .stat_debug_mem(32'd0),
    .stat_debug_vram_regs0(32'd0), .stat_debug_vram_regs1(32'd0), .stat_debug_vram_regs2(32'd0),
    .stat_debug_vram_regs3(32'd0), .stat_debug_vram_regs4(32'd0), .stat_debug_vram_hits(32'd0),
    .stat_debug_vram_ring0(32'd0), .stat_debug_vram_ring1(32'd0), .stat_debug_vram_ring2(32'd0),
    .stat_debug_vram_ring3(32'd0), .stat_debug_vram_dist0(32'd0), .stat_debug_vram_dist1(32'd0),
    .stat_debug_dma_tr0(32'd0), .stat_debug_dma_tr1(32'd0), .stat_debug_dma_tr2(32'd0),
    .stat_debug_dma_tr3(32'd0), .stat_debug_dma_tr4(32'd0), .stat_debug_dma_tr5(32'd0),
    .stat_debug_dma_tr6(32'd0), .stat_debug_dma_tr7(32'd0), .stat_debug_dma_tr8(32'd0),
    .stat_debug_wait0(32'd0), .stat_debug_wait1(32'd0), .stat_debug_wait2(32'd0), .stat_debug_wait3(32'd0),
    .stat_debug_audio_status(32'd0),
    .stat_dbg_chain_flags(32'd0), .stat_dbg_chain_counts0(32'd0), .stat_dbg_chain_counts1(32'd0),
    .stat_dbg_ch1_first_addr(32'd0), .stat_dbg_ch1_first_meta(32'd0),
    .stat_dbg_ch1_last_addr(32'd0), .stat_dbg_ch1_last_meta(32'd0),
    .stat_dbg_ddr_first_addr(32'd0), .stat_dbg_ddr_first_meta(32'd0),
    .stat_dbg_ddr_last_addr(32'd0), .stat_dbg_ddr_last_meta(32'd0),
    .stat_dbg_axi_ar_first_addr(32'd0), .stat_dbg_axi_ar_first_meta(32'd0),
    .stat_dbg_axi_ar_last_addr(32'd0), .stat_dbg_axi_ar_last_meta(32'd0),
    .stat_dbg_axi_r_first_addr(32'd0), .stat_dbg_axi_r_first_meta(32'd0),
    .stat_dbg_axi_r_last_addr(32'd0), .stat_dbg_axi_r_last_meta(32'd0),
    .stat_dbg_done_first_addr(32'd0), .stat_dbg_done_first_meta(32'd0),
    .stat_dbg_done_last_addr(32'd0), .stat_dbg_done_last_meta(32'd0),
    .sys_rom_loading(1'b0), .sys_error_in(sys_error_in),
    .irq_vsync_pulse(irq_vsync_pulse), .irq_error_pulse(irq_error_pulse), .irq_out(irq_out),
    .stat_feature_savestate_busy(1'b0), .stat_feature_load_done_pulse(1'b0),
    .stat_feature_rewind_active(1'b0), .stat_feature_rumble_out(1'b0),
    .stat_feature_cheats_active(1'b0), .stat_feature_rtc_inuse(1'b0),
    .stat_feature_slot_echo(3'd0), .stat_feature_solar_echo(3'd0),
    .stat_rtc_out_timestamp(32'd0), .stat_rtc_out_savedtime_lo(32'd0), .stat_rtc_out_savedtime_hi(32'd0),
    .cfg_ctrl(cfg_ctrl), .cfg_keys(cfg_keys), .cfg_max_pak_addr(cfg_max_pak_addr),
    .cfg_cycle_precalc(cfg_cycle_precalc), .cfg_rtc_timestamp(cfg_rtc_timestamp),
    .cfg_rtc_timestamp_saved(cfg_rtc_timestamp_saved), .cfg_display_frame_idx(cfg_display_frame_idx),
    .cfg_sw_reset(cfg_sw_reset), .cfg_commit_toggle(cfg_commit_toggle),
    .stat_fbcap_frame_seq(32'd0), .stat_fbcap_frame_buf_idx(1'b0), .stat_save_status(32'd0),
    .cfg_bios_wr_addr(cfg_bios_wr_addr), .cfg_bios_wr_data(cfg_bios_wr_data),
    .cfg_bios_wr_req_toggle(cfg_bios_wr_req_toggle), .stat_bios_wr_ack_seq(32'd0),
    .bios_wr_src_valid(bios_wr_src_valid), .bios_wr_src_payload(bios_wr_src_payload),
    .bios_wr_src_ready(bios_wr_src_ready), .bios_wr_src_req_toggle(bios_wr_src_req_toggle),
    .bios_wr_src_ack_toggle(bios_wr_src_ack_toggle), .bios_wr_src_ack_payload(bios_wr_src_ack_payload),
    .stat_mem_status(stat_mem_status), .stat_mem_error(stat_mem_error),
    .stat_mem_error_addr(stat_mem_error_addr), .stat_rom_epoch(stat_rom_epoch),
    .cfg_mem_cmd(cfg_mem_cmd), .cfg_mem_cmd_seq(cfg_mem_cmd_seq),
    .mem_cmd_src_valid(mem_cmd_src_valid), .mem_cmd_src_payload(mem_cmd_src_payload),
    .mem_cmd_src_ready(mem_cmd_src_ready), .mem_cmd_src_req_toggle(mem_cmd_src_req_toggle),
    .mem_cmd_src_ack_toggle(mem_cmd_src_ack_toggle), .mem_cmd_src_ack_payload(mem_cmd_src_ack_payload),
    .stat_perf_snapshot(stat_perf_snapshot),
    .perf_snap_src_valid(perf_snap_src_valid), .perf_snap_src_payload(perf_snap_src_payload),
    .perf_snap_src_ready(perf_snap_src_ready), .perf_snap_src_req_toggle(perf_snap_src_req_toggle),
    .perf_snap_src_ack_toggle(perf_snap_src_ack_toggle), .perf_snap_src_ack_payload(perf_snap_src_ack_payload),
    .frame_snap_src_valid(frame_snap_src_valid), .frame_snap_src_payload(frame_snap_src_payload),
    .frame_snap_src_ready(frame_snap_src_ready), .frame_snap_src_req_toggle(frame_snap_src_req_toggle),
    .frame_snap_src_ack_toggle(frame_snap_src_ack_toggle), .frame_snap_src_ack_payload(frame_snap_src_ack_payload),
    .stat_frame_snap_status(stat_frame_snap_status), .stat_frame_snap_seq(stat_frame_snap_seq),
    .stat_frame_snap_bank0_gen(stat_frame_snap_bank0_gen),
    .stat_frame_snap_bank1_gen(stat_frame_snap_bank1_gen),
    .stat_frame_snap_rom_epoch(stat_frame_snap_rom_epoch),
    .save_snap_src_valid(save_snap_src_valid), .save_snap_src_payload(save_snap_src_payload),
    .save_snap_src_ready(save_snap_src_ready), .save_snap_src_req_toggle(save_snap_src_req_toggle),
    .save_snap_src_ack_toggle(save_snap_src_ack_toggle), .save_snap_src_ack_payload(save_snap_src_ack_payload),
    .stat_save_snap_counters(stat_save_snap_counters), .stat_save_snap_status(stat_save_snap_status),
    .stat_save_snap_sram_gen(stat_save_snap_sram_gen),
    .stat_save_snap_flash_gen(stat_save_snap_flash_gen),
    .stat_save_snap_eeprom_gen(stat_save_snap_eeprom_gen),
    .save_ack_src_valid(save_ack_src_valid), .save_ack_src_payload(save_ack_src_payload),
    .save_ack_src_ready(save_ack_src_ready), .save_ack_src_req_toggle(save_ack_src_req_toggle),
    .save_ack_src_ack_toggle(save_ack_src_ack_toggle), .save_ack_src_ack_payload(save_ack_src_ack_payload),
    .cfg_feature_ctrl(cfg_feature_ctrl),
    .cfg_feature_action_save_toggle(cfg_feature_action_save_toggle),
    .cfg_feature_action_load_toggle(cfg_feature_action_load_toggle),
    .cfg_feature_action_cheat_push_toggle(cfg_feature_action_cheat_push_toggle),
    .cfg_feature_action_cheat_clear_toggle(cfg_feature_action_cheat_clear_toggle),
    .cfg_feature_action_rtc_new_toggle(cfg_feature_action_rtc_new_toggle),
    .cfg_savestate_slot(cfg_savestate_slot), .cfg_cheat_flags(cfg_cheat_flags),
    .cfg_cheat_addr(cfg_cheat_addr), .cfg_cheat_compare(cfg_cheat_compare),
    .cfg_cheat_replace(cfg_cheat_replace), .cfg_sensor_input(cfg_sensor_input),
    .cfg_rtc_in_savedtime_lo(cfg_rtc_in_savedtime_lo), .cfg_rtc_in_savedtime_hi(cfg_rtc_in_savedtime_hi)
  );

  reg        f_past_valid = 1'b0;
  reg        prev_rst_n = 1'b0;
  reg        prev_b_blocked = 1'b0;
  reg [1:0]  prev_bresp = 2'd0;
  reg        prev_b_fire = 1'b0;
  reg        prev_r_blocked = 1'b0;
  reg [1:0]  prev_rresp = 2'd0;
  reg [31:0] prev_rdata = 32'd0;
  reg        prev_r_fire = 1'b0;
  reg        prev_write_fire = 1'b0;
  reg [11:0] prev_waddr = 12'd0;
  reg [31:0] prev_wdata = 32'd0;
  reg [3:0]  prev_wstrb = 4'd0;
  reg        prev_read_fire = 1'b0;
  reg [11:0] prev_raddr = 12'd0;

  reg        prev_mem_cmd_ready = 1'b0;
  reg [63:0] prev_mem_cmd_payload = 64'd0;
  reg        prev_frame_snap_ready = 1'b0;
  reg [31:0] prev_frame_snap_seq = 32'd0;
  reg        prev_save_snap_ready = 1'b0;
  reg [31:0] prev_save_snap_seq = 32'd0;
  reg        prev_save_ack_ready = 1'b0;
  reg [65:0] prev_save_ack_payload = 66'd0;

  reg        prev_mem_ack_changed = 1'b0;
  reg [31:0] prev_mem_ack_seq_in = 32'd0;
  reg        prev_frame_ack_changed = 1'b0;
  reg [31:0] prev_frame_ack_seq_in = 32'd0;
  reg [31:0] prev_fs_status = 32'd0;
  reg [31:0] prev_fs_seq = 32'd0;
  reg [31:0] prev_fs_b0 = 32'd0;
  reg [31:0] prev_fs_b1 = 32'd0;
  reg [31:0] prev_fs_epoch = 32'd0;
  reg [31:0] prev_latched_fs_status = 32'd0;
  reg [31:0] prev_latched_fs_seq = 32'd0;
  reg [31:0] prev_latched_fs_b0 = 32'd0;
  reg [31:0] prev_latched_fs_b1 = 32'd0;
  reg [31:0] prev_latched_fs_epoch = 32'd0;
  reg        prev_sw_reset = 1'b0;
  reg        prev_commit_toggle = 1'b0;
  reg [31:0] prev_shadow_ctrl = 32'd0;
  reg [9:0]  prev_shadow_keys = 10'd0;

  // cover 观察寄存器
  reg cov_mem_cmd_sent = 1'b0;
  reg cov_mem_cmd_acked = 1'b0;
  reg cov_busy_proto_err = 1'b0;
  reg cov_frame_snap_latched = 1'b0;

  always @(posedge clk) begin
    if (f_past_valid && rst_n && prev_rst_n) begin
      if (perf_snap_src_valid) assert(perf_snap_src_ready);
      if (!$past(perf_snap_src_ready))
        assert(dut.perf_snap_req_seq == $past(dut.perf_snap_req_seq));
      if ($past(perf_snap_src_ack_toggle != dut.perf_snap_ack_seen)) begin
        assert(dut.perf_snapshot_axi == $past(stat_perf_snapshot));
        assert(dut.perf_snap_ack_seq_axi == $past(perf_snap_src_ack_payload));
      end else assert(dut.perf_snapshot_axi == $past(dut.perf_snapshot_axi));
    end
    f_past_valid <= 1'b1;
    prev_rst_n <= rst_n;
    prev_b_blocked <= (rst_n && s_axi_bvalid && !s_axi_bready);
    prev_bresp <= s_axi_bresp;
    prev_b_fire <= (rst_n && s_axi_bvalid && s_axi_bready);
    prev_r_blocked <= (rst_n && s_axi_rvalid && !s_axi_rready);
    prev_rresp <= s_axi_rresp;
    prev_rdata <= s_axi_rdata;
    prev_r_fire <= (rst_n && s_axi_rvalid && s_axi_rready);
    prev_write_fire <= (rst_n && dut.write_fire);
    prev_waddr <= dut.awaddr_latched;
    prev_wdata <= s_axi_wdata;
    prev_wstrb <= s_axi_wstrb;
    prev_read_fire <= (rst_n && dut.read_fire);
    prev_raddr <= s_axi_araddr;

    prev_mem_cmd_ready <= mem_cmd_src_ready;
    prev_mem_cmd_payload <= {cfg_mem_cmd_seq, cfg_mem_cmd};
    prev_frame_snap_ready <= frame_snap_src_ready;
    prev_frame_snap_seq <= dut.frame_snap_req_seq;
    prev_save_snap_ready <= save_snap_src_ready;
    prev_save_snap_seq <= dut.save_snap_req_seq;
    prev_save_ack_ready <= save_ack_src_ready;
    prev_save_ack_payload <= {dut.save_ack_kind, dut.save_ack_gen, dut.save_ack_seq};

    prev_mem_ack_changed <= (mem_cmd_src_ack_toggle != dut.mem_cmd_ack_seen);
    prev_mem_ack_seq_in <= mem_cmd_src_ack_payload[63:32];
    prev_frame_ack_changed <= (frame_snap_src_ack_toggle != dut.frame_snap_ack_seen);
    prev_frame_ack_seq_in <= frame_snap_src_ack_payload[31:0];
    prev_fs_status <= stat_frame_snap_status;
    prev_fs_seq <= stat_frame_snap_seq;
    prev_fs_b0 <= stat_frame_snap_bank0_gen;
    prev_fs_b1 <= stat_frame_snap_bank1_gen;
    prev_fs_epoch <= stat_frame_snap_rom_epoch;
    prev_latched_fs_status <= dut.snap_frame_status_axi;
    prev_latched_fs_seq <= dut.snap_frame_seq_axi;
    prev_latched_fs_b0 <= dut.snap_frame_bank0_gen_axi;
    prev_latched_fs_b1 <= dut.snap_frame_bank1_gen_axi;
    prev_latched_fs_epoch <= dut.snap_frame_rom_epoch_axi;
    prev_sw_reset <= cfg_sw_reset;
    prev_commit_toggle <= cfg_commit_toggle;
    prev_shadow_ctrl <= dut.shadow_ctrl;
    prev_shadow_keys <= dut.shadow_keys;

    if (!f_past_valid)
      assume(!rst_n);

    if (f_past_valid && rst_n) begin
      // ==================== 1. AXI4-Lite 协议与邮箱发射门控不变量 ====================
      assert(!(dut.awaddr_valid && s_axi_bvalid));
      assert(irq_out == |(dut.irq_sts & dut.irq_en[1:0]));

      // 所有 5 个邮箱发射 valid 必须严格以对应 src_ready 为前提（含原 SVA p_bios_payload_held_until_accept）
      if (bios_wr_src_valid) assert(bios_wr_src_ready);
      if (mem_cmd_src_valid) assert(mem_cmd_src_ready);
      if (frame_snap_src_valid) assert(frame_snap_src_ready);
      if (save_snap_src_valid) assert(save_snap_src_ready);
      if (save_ack_src_valid) assert(save_ack_src_ready);

      if (prev_rst_n) begin
        // BVALID / RVALID 背压稳定性
        if (prev_b_blocked) begin
          assert(s_axi_bvalid);
          assert(s_axi_bresp == prev_bresp);
        end
        if (prev_r_blocked) begin
          assert(s_axi_rvalid);
          assert(s_axi_rresp == prev_rresp);
          assert(s_axi_rdata == prev_rdata);
        end

        // 写/读响应单拍建立与完成清除，绝不丢单或重复响应
        if (prev_write_fire) begin
          assert(s_axi_bvalid);
          assert(s_axi_bresp == 2'b00);
          assert(!dut.awaddr_valid);
        end
        if (prev_b_fire)
          assert(!s_axi_bvalid);
        if (prev_read_fire) begin
          assert(s_axi_rvalid);
          assert(s_axi_rresp == 2'b00);
        end
        if (prev_r_fire)
          assert(!s_axi_rvalid);

        // ==================== 2. 全部 4 类邮箱 busy 期间 payload 锁定（恢复原 RTL SVA） ====================
        if (!prev_mem_cmd_ready)
          assert({cfg_mem_cmd_seq, cfg_mem_cmd} == prev_mem_cmd_payload);
        if (!prev_frame_snap_ready)
          assert(dut.frame_snap_req_seq == prev_frame_snap_seq);
        if (!prev_save_snap_ready)
          assert(dut.save_snap_req_seq == prev_save_snap_seq);
        if (!prev_save_ack_ready)
          assert({dut.save_ack_kind, dut.save_ack_gen, dut.save_ack_seq} == prev_save_ack_payload);

        // busy 期间软件非法写 MEM_CMD/MEM_CMD_SEQ 必置协议错误并拉高 FAULTED 位
        if (prev_write_fire && !prev_mem_cmd_ready && !prev_mem_ack_changed &&
            ((prev_waddr == `PS_PL_REG_MEM_CMD) || (prev_waddr == `PS_PL_REG_MEM_CMD_SEQ))) begin
          assert(dut.mem_proto_error_axi == 4'h1);
          assert((dut.mem_status_axi & `PS_PL_MEM_STATUS_FAULTED) != 0);
        end

        // ==================== 3. ACK 原子锁存与防快照撕裂 ====================
        if (prev_mem_ack_changed) begin
          assert(dut.mem_cmd_ack_seq_axi == prev_mem_ack_seq_in);
        end
        if (prev_frame_ack_changed) begin
          assert(dut.frame_snap_ack_seq_axi == prev_frame_ack_seq_in);
          assert(dut.snap_frame_status_axi == prev_fs_status);
          assert(dut.snap_frame_seq_axi == prev_fs_seq);
          assert(dut.snap_frame_bank0_gen_axi == prev_fs_b0);
          assert(dut.snap_frame_bank1_gen_axi == prev_fs_b1);
          assert(dut.snap_frame_rom_epoch_axi == prev_fs_epoch);
        end else begin
          // 无新快照 ACK 时，5 个帧快照寄存器完全冻结，PS 多拍读回绝不撕裂
          assert(dut.snap_frame_status_axi == prev_latched_fs_status);
          assert(dut.snap_frame_seq_axi == prev_latched_fs_seq);
          assert(dut.snap_frame_bank0_gen_axi == prev_latched_fs_b0);
          assert(dut.snap_frame_bank1_gen_axi == prev_latched_fs_b1);
          assert(dut.snap_frame_rom_epoch_axi == prev_latched_fs_epoch);
        end

        // ==================== 4. 只读 ABI 常量与关键控制寄存器写保护 ====================
        if (prev_read_fire && (prev_raddr == `PS_PL_REG_ABI_MAGIC))
          assert(s_axi_rdata == `PS_PL_ABI_MAGIC);
        if (prev_read_fire && (prev_raddr == `PS_PL_REG_ABI_VERSION))
          assert(s_axi_rdata == `PS_PL_ABI_VERSION);
        if (prev_read_fire && (prev_raddr == `PS_PL_REG_ABI_BUILD_ID))
          assert(s_axi_rdata == `PS_PL_ABI_BUILD_ID);

        if (cfg_sw_reset != prev_sw_reset) begin
          assert(prev_write_fire && (prev_waddr == 12'h020));
          assert(cfg_sw_reset == prev_wdata[0]);
        end

        if (prev_write_fire && (prev_waddr == 12'h014)) begin
          assert(cfg_ctrl == prev_shadow_ctrl);
          assert(cfg_keys == prev_shadow_keys);
          assert(cfg_commit_toggle == ~prev_commit_toggle);
        end
      end

      // ==================== 5. 覆盖路径 ====================
      if (mem_cmd_src_valid && (cfg_mem_cmd_seq == 32'h0000_0007))
        cov_mem_cmd_sent <= 1'b1;
      if (cov_mem_cmd_sent && (dut.mem_cmd_ack_seq_axi == 32'h0000_0007))
        cov_mem_cmd_acked <= 1'b1;
      if (dut.mem_proto_error_axi == 4'h1)
        cov_busy_proto_err <= 1'b1;
      if (dut.snap_frame_seq_axi == 32'h0000_002A)
        cov_frame_snap_latched <= 1'b1;

      cover(cov_mem_cmd_acked && s_axi_rvalid && (s_axi_rdata == 32'h0000_0007));
      cover(cov_busy_proto_err);
      cover(cov_frame_snap_latched && s_axi_rvalid && (s_axi_rdata == 32'h0000_002A));
      cover(cfg_sw_reset);
    end
  end
endmodule
