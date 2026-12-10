// gba_config_mgr 与 gba_physical_key_mapper 形式化验证 harness。
// 1) gba_config_mgr_formal（multiclock）：联合验证真实 gba_config_mgr 与其内部
//    374-bit cdc_toggle_mailbox，证明全部 18 个配置字段同拍原子更新无撕裂、
//    在途提交合并为最新完整快照、5 路动作 toggle 单拍脉冲以及按键位合并。
// 2) gba_physical_key_mapper_formal（单时钟）：按生产参数 DEBOUNCE_CYCLES=1_000_000
//    无界证明两级同步、短毛刺绝不误触发、满周期必切换以及 GBA 10 位键位映射。
module gba_config_mgr_formal (
  input wire        clk_axi,
  input wire        clk_core,
  input wire [31:0] cfg_ctrl_axi,
  input wire [9:0]  cfg_keys_axi,
  input wire [24:0] cfg_max_pak_addr_axi,
  input wire [15:0] cfg_cycle_precalc_axi,
  input wire [31:0] cfg_rtc_timestamp_axi,
  input wire [31:0] cfg_rtc_timestamp_saved_axi,
  input wire [1:0]  cfg_display_frame_idx_axi,
  input wire        cfg_commit_toggle_axi,
  input wire [5:0]  cfg_feature_ctrl_axi,
  input wire [2:0]  cfg_savestate_slot_axi,
  input wire [31:0] cfg_cheat_flags_axi,
  input wire [31:0] cfg_cheat_addr_axi,
  input wire [31:0] cfg_cheat_compare_axi,
  input wire [31:0] cfg_cheat_replace_axi,
  input wire [23:0] cfg_sensor_input_axi,
  input wire [31:0] cfg_rtc_savedtime_lo_axi,
  input wire [31:0] cfg_rtc_savedtime_hi_axi,
  input wire        cfg_action_save_toggle_axi,
  input wire        cfg_action_load_toggle_axi,
  input wire        cfg_action_cheat_push_toggle_axi,
  input wire        cfg_action_cheat_clear_toggle_axi,
  input wire        cfg_action_rtc_new_toggle_axi,
  input wire [3:0]  btns,
  input wire [3:0]  sws
);
  localparam integer W = 374;
  localparam [W-1:0] DEFAULT_BUNDLE = {
    32'h0000_1612, 10'd0, 25'd0, 16'd100,
    32'd0, 32'd0, 6'h1C, 3'd0,
    128'd0, 24'h000003, 32'd0, 32'd0, 2'd0
  };

  // 共享复位：双时钟域各自至少采样 2 个复位沿后同时释放复位
  reg [1:0] axi_rst_edges = 2'd0;
  reg [1:0] core_rst_edges = 2'd0;
  wire rst_n = (axi_rst_edges == 2'd2) && (core_rst_edges == 2'd2);

  always @(posedge clk_axi)
    if (axi_rst_edges != 2'd2) axi_rst_edges <= axi_rst_edges + 2'd1;
  always @(posedge clk_core)
    if (core_rst_edges != 2'd2) core_rst_edges <= core_rst_edges + 2'd1;

  wire [31:0] cfg_ctrl_core;
  wire [9:0]  cfg_keys_core;
  wire [9:0]  physical_keys_core;
  wire [24:0] cfg_max_pak_addr_core;
  wire [15:0] cfg_cycle_precalc_core;
  wire [31:0] cfg_rtc_timestamp_core;
  wire [31:0] cfg_rtc_timestamp_saved_core;
  wire [1:0]  cfg_display_frame_idx_core;
  wire [5:0]  cfg_feature_ctrl_core;
  wire [2:0]  cfg_savestate_slot_core;
  wire [31:0] cfg_cheat_flags_core;
  wire [31:0] cfg_cheat_addr_core;
  wire [31:0] cfg_cheat_compare_core;
  wire [31:0] cfg_cheat_replace_core;
  wire [2:0]  cfg_sensor_solar_core;
  wire signed [7:0] cfg_sensor_tilt_x_core;
  wire signed [7:0] cfg_sensor_tilt_y_core;
  wire [41:0] cfg_rtc_savedtime_core;
  wire        cfg_rtc_save_loaded_core;
  wire        pulse_save_state_core;
  wire        pulse_load_state_core;
  wire        pulse_cheat_push_core;
  wire        pulse_cheat_clear_core;
  wire        pulse_rtc_new_core;

  gba_config_mgr dut (
    .clk_axi(clk_axi), .clk_core(clk_core),
    .rst_axi_n(rst_n), .rst_core_n(rst_n),
    .cfg_ctrl_axi(cfg_ctrl_axi), .cfg_keys_axi(cfg_keys_axi),
    .cfg_max_pak_addr_axi(cfg_max_pak_addr_axi),
    .cfg_cycle_precalc_axi(cfg_cycle_precalc_axi),
    .cfg_rtc_timestamp_axi(cfg_rtc_timestamp_axi),
    .cfg_rtc_timestamp_saved_axi(cfg_rtc_timestamp_saved_axi),
    .cfg_display_frame_idx_axi(cfg_display_frame_idx_axi),
    .cfg_commit_toggle_axi(cfg_commit_toggle_axi),
    .cfg_feature_ctrl_axi(cfg_feature_ctrl_axi),
    .cfg_savestate_slot_axi(cfg_savestate_slot_axi),
    .cfg_cheat_flags_axi(cfg_cheat_flags_axi),
    .cfg_cheat_addr_axi(cfg_cheat_addr_axi),
    .cfg_cheat_compare_axi(cfg_cheat_compare_axi),
    .cfg_cheat_replace_axi(cfg_cheat_replace_axi),
    .cfg_sensor_input_axi(cfg_sensor_input_axi),
    .cfg_rtc_savedtime_lo_axi(cfg_rtc_savedtime_lo_axi),
    .cfg_rtc_savedtime_hi_axi(cfg_rtc_savedtime_hi_axi),
    .cfg_action_save_toggle_axi(cfg_action_save_toggle_axi),
    .cfg_action_load_toggle_axi(cfg_action_load_toggle_axi),
    .cfg_action_cheat_push_toggle_axi(cfg_action_cheat_push_toggle_axi),
    .cfg_action_cheat_clear_toggle_axi(cfg_action_cheat_clear_toggle_axi),
    .cfg_action_rtc_new_toggle_axi(cfg_action_rtc_new_toggle_axi),
    .btns(btns), .sws(sws),
    .cfg_ctrl_core(cfg_ctrl_core), .cfg_keys_core(cfg_keys_core),
    .physical_keys_core(physical_keys_core),
    .cfg_max_pak_addr_core(cfg_max_pak_addr_core),
    .cfg_cycle_precalc_core(cfg_cycle_precalc_core),
    .cfg_rtc_timestamp_core(cfg_rtc_timestamp_core),
    .cfg_rtc_timestamp_saved_core(cfg_rtc_timestamp_saved_core),
    .cfg_display_frame_idx_core(cfg_display_frame_idx_core),
    .cfg_feature_ctrl_core(cfg_feature_ctrl_core),
    .cfg_savestate_slot_core(cfg_savestate_slot_core),
    .cfg_cheat_flags_core(cfg_cheat_flags_core),
    .cfg_cheat_addr_core(cfg_cheat_addr_core),
    .cfg_cheat_compare_core(cfg_cheat_compare_core),
    .cfg_cheat_replace_core(cfg_cheat_replace_core),
    .cfg_sensor_solar_core(cfg_sensor_solar_core),
    .cfg_sensor_tilt_x_core(cfg_sensor_tilt_x_core),
    .cfg_sensor_tilt_y_core(cfg_sensor_tilt_y_core),
    .cfg_rtc_savedtime_core(cfg_rtc_savedtime_core),
    .cfg_rtc_save_loaded_core(cfg_rtc_save_loaded_core),
    .pulse_save_state_core(pulse_save_state_core),
    .pulse_load_state_core(pulse_load_state_core),
    .pulse_cheat_push_core(pulse_cheat_push_core),
    .pulse_cheat_clear_core(pulse_cheat_clear_core),
    .pulse_rtc_new_core(pulse_rtc_new_core)
  );

  // 幽灵原子快照：跟踪最近一次完整送入核心域的 374-bit 配置镜像
  reg [W-1:0] core_atomic_img = DEFAULT_BUNDLE;
  reg         cov_seen_coalesce = 1'b0;
  reg         cov_delivered = 1'b0;

  always @(posedge clk_axi) begin
    if (!rst_n) begin
      cov_seen_coalesce <= 1'b0;
    end else if (dut.cfg_commit_event_axi && dut.cfg_mailbox_src_busy &&
                 (cfg_ctrl_axi == 32'h0000_BEEF)) begin
      cov_seen_coalesce <= 1'b1;
    end
  end

  always @(posedge clk_core) begin
    if (!rst_n) begin
      core_atomic_img <= DEFAULT_BUNDLE;
      cov_delivered <= 1'b0;
    end else if (dut.cfg_mailbox_dst_valid) begin
      core_atomic_img <= dut.cfg_mailbox_dst_payload;
      if (cov_seen_coalesce && (dut.cfg_mailbox_dst_payload[373:342] == 32'h0000_BEEF))
        cov_delivered <= 1'b1;
    end
  end

  wire s = dut.u_cfg_mailbox.src_req_toggle;
  wire a = dut.u_cfg_mailbox.dst_ack_toggle;
  wire [2:0] rs = dut.u_cfg_mailbox.req_sync;
  wire [1:0] as = dut.u_cfg_mailbox.ack_sync;

  always @* begin
    assert(axi_rst_edges <= 2'd2);
    assert(core_rst_edges <= 2'd2);

    // 复位阶段同步衔接不变量
    if ((axi_rst_edges >= 2'd1) && !rst_n) begin
      assert(!s && (as == 2'b00));
      assert(!dut.cfg_commit_pending_axi);
    end
    if ((core_rst_edges >= 2'd1) && !rst_n) begin
      assert(!a && (rs == 3'b000) && !dut.cfg_mailbox_dst_valid);
      assert(core_atomic_img == DEFAULT_BUNDLE);
      assert(cfg_ctrl_core == 32'h0000_1612);
      assert(dut.cfg_keys_core_reg == 10'd0);
      assert(cfg_max_pak_addr_core == 25'd0);
      assert(cfg_cycle_precalc_core == 16'd100);
      assert(cfg_rtc_timestamp_core == 32'd0);
      assert(cfg_rtc_timestamp_saved_core == 32'd0);
      assert(cfg_feature_ctrl_core == 6'h1C);
      assert(cfg_savestate_slot_core == 3'd0);
      assert(cfg_cheat_flags_core == 32'd0);
      assert(cfg_cheat_addr_core == 32'd0);
      assert(cfg_cheat_compare_core == 32'd0);
      assert(cfg_cheat_replace_core == 32'd0);
      assert(cfg_sensor_solar_core == 3'd3);
      assert(cfg_sensor_tilt_x_core == 8'sd0);
      assert(cfg_sensor_tilt_y_core == 8'sd0);
      assert(cfg_rtc_savedtime_core == 42'd0);
      assert(cfg_rtc_save_loaded_core == 1'b0);
      assert(cfg_display_frame_idx_core == 2'd0);
    end

    if (rst_n) begin
      // 1. 内部 374-bit CDC 邮箱 4 相安全不变量
      if (s == a) begin
        assert(rs == {3{s}});
        assert(!dut.cfg_mailbox_dst_valid);
        assert((as == {~s, ~s}) || (as == {~s, s}) || (as == {s, s}));
      end else begin
        assert(as == {2{a}});
        assert((rs == {3{a}}) || (rs == {a, a, s}) ||
               (rs == {a, s, s}) || (rs == {3{s}}));
        if (dut.cfg_mailbox_dst_valid) begin
          assert(rs == {3{s}});
          assert(dut.cfg_mailbox_dst_payload == dut.u_cfg_mailbox.payload_hold);
        end
      end

      // 2. 全部 18 个核心配置字段永远同拍一致，绝无半更新撕裂
      assert(cfg_ctrl_core                == core_atomic_img[373:342]);
      assert(dut.cfg_keys_core_reg        == core_atomic_img[341:332]);
      assert(cfg_max_pak_addr_core        == core_atomic_img[331:307]);
      assert(cfg_cycle_precalc_core       == core_atomic_img[306:291]);
      assert(cfg_rtc_timestamp_core       == core_atomic_img[290:259]);
      assert(cfg_rtc_timestamp_saved_core == core_atomic_img[258:227]);
      assert(cfg_feature_ctrl_core        == core_atomic_img[226:221]);
      assert(cfg_savestate_slot_core      == core_atomic_img[220:218]);
      assert(cfg_cheat_flags_core         == core_atomic_img[217:186]);
      assert(cfg_cheat_addr_core          == core_atomic_img[185:154]);
      assert(cfg_cheat_compare_core       == core_atomic_img[153:122]);
      assert(cfg_cheat_replace_core       == core_atomic_img[121:90]);
      assert(cfg_sensor_tilt_y_core       == $signed(core_atomic_img[89:82]));
      assert(cfg_sensor_tilt_x_core       == $signed(core_atomic_img[81:74]));
      assert(cfg_sensor_solar_core        == core_atomic_img[68:66]);
      assert(cfg_rtc_savedtime_core       == {core_atomic_img[11:2], core_atomic_img[65:34]});
      assert(cfg_rtc_save_loaded_core     == core_atomic_img[33]);
      assert(cfg_display_frame_idx_core   == core_atomic_img[1:0]);

      // 3. 物理按键合并与动作脉冲定义
      assert(cfg_keys_core == (dut.cfg_keys_core_reg | physical_keys_core));
      assert(physical_keys_core[9:8] == 2'b00);
      assert(pulse_save_state_core  == (dut.cfg_action_save_sync[2] ^ dut.cfg_action_save_sync[1]));
      assert(pulse_load_state_core  == (dut.cfg_action_load_sync[2] ^ dut.cfg_action_load_sync[1]));
      assert(pulse_cheat_push_core  == (dut.cfg_action_cheat_push_sync[2] ^ dut.cfg_action_cheat_push_sync[1]));
      assert(pulse_cheat_clear_core == (dut.cfg_action_cheat_clear_sync[2] ^ dut.cfg_action_cheat_clear_sync[1]));
      assert(pulse_rtc_new_core     == (dut.cfg_action_rtc_new_sync[2] ^ dut.cfg_action_rtc_new_sync[1]));
    end

    // 覆盖目标：在途 busy 期间合并新快照 0xBEEF，最终完整提交到 core 域且动作脉冲可达
    cover(rst_n && cov_delivered && (cfg_ctrl_core == 32'h0000_BEEF) && pulse_save_state_core);
  end
endmodule

module gba_physical_key_mapper_formal #(
  parameter integer DEBOUNCE_CYCLES = 1_000_000
) (
  input wire       clk_core,
  input wire       rst_core_n,
  input wire [3:0] btns,
  input wire [3:0] sws
);
  localparam integer CNT_W = (DEBOUNCE_CYCLES > 1) ? $clog2(DEBOUNCE_CYCLES) : 1;
  wire [9:0] physical_keys;

  gba_physical_key_mapper #(
    .DEBOUNCE_CYCLES(DEBOUNCE_CYCLES)
  ) dut (
    .clk_core(clk_core), .rst_core_n(rst_core_n),
    .btns(btns), .sws(sws), .physical_keys(physical_keys)
  );

  reg        f_past_valid = 1'b0;
  reg [1:0]  rst_h = 2'b00;
  reg [3:0]  prev_btns = 4'd0;
  reg [3:0]  prev2_btns = 4'd0;
  reg [3:0]  prev_sws = 4'd0;
  reg [3:0]  prev2_sws = 4'd0;
  reg [3:0]  prev_btns_sync = 4'd0;
  reg [3:0]  prev_btns_deb = 4'd0;
  reg [CNT_W-1:0] prev_cnt [0:3];
  reg        cov_saw_glitch_rejected = 1'b0;

  integer k;
  always @(posedge clk_core) begin
    f_past_valid <= 1'b1;
    rst_h <= {rst_h[0], rst_core_n};
    prev_btns <= btns;
    prev2_btns <= prev_btns;
    prev_sws <= sws;
    prev2_sws <= prev_sws;
    prev_btns_sync <= dut.btns_sync;
    prev_btns_deb <= dut.btns_debounced;
    for (k = 0; k < 4; k = k + 1)
      prev_cnt[k] <= dut.btn_debounce_count[k];

    if (!f_past_valid)
      assume(!rst_core_n);

    if (f_past_valid && rst_core_n) begin
      // 1. GBA 10-bit 键位映射精确无错：{L=0,R=0,Down=BTN1,Up=BTN2,Left=BTN3,Right=BTN0,Start=SW3,Select=SW2,B=SW1,A=SW0}
      assert(physical_keys == {
        2'b00,
        dut.btns_debounced[1], dut.btns_debounced[2],
        dut.btns_debounced[3], dut.btns_debounced[0],
        dut.sws_sync[3], dut.sws_sync[2], dut.sws_sync[1], dut.sws_sync[0]
      });

      // 2. 两级引脚同步精确延迟
      if (rst_h == 2'b11) begin
        assert(dut.btns_sync == prev2_btns);
        assert(dut.sws_sync == prev2_sws);
      end

      // 3. 消抖计数界限、短毛刺免疫与满周期必翻转证明（直接适用于 1,000,000 周期生产参数）
      for (k = 0; k < 4; k = k + 1) begin
        assert(dut.btn_debounce_count[k] < DEBOUNCE_CYCLES);
        if (rst_h[0]) begin
          if (prev_btns_sync[k] == prev_btns_deb[k]) begin
            assert(dut.btn_debounce_count[k] == 0);
            assert(dut.btns_debounced[k] == prev_btns_deb[k]);
          end else if (prev_cnt[k] >= (DEBOUNCE_CYCLES - 1)) begin
            assert(dut.btns_debounced[k] == prev_btns_sync[k]);
            assert(dut.btn_debounce_count[k] == 0);
          end else begin
            assert(dut.btns_debounced[k] == prev_btns_deb[k]);
            assert(dut.btn_debounce_count[k] == (prev_cnt[k] + 1'b1));
          end
        end
      end

      // 覆盖目标（短参数 wrapper）：短毛刺被计数清零拒绝，随后稳定输入触发翻转
      if (rst_h[0] && (prev_cnt[0] == (DEBOUNCE_CYCLES - 2)) &&
          (dut.btn_debounce_count[0] == 0) && !dut.btns_debounced[0])
        cov_saw_glitch_rejected <= 1'b1;
      cover(cov_saw_glitch_rejected && physical_keys[4] && physical_keys[0]);
    end
  end
endmodule

module gba_physical_key_mapper_cover (
  input wire       clk_core,
  input wire       rst_core_n,
  input wire [3:0] btns,
  input wire [3:0] sws
);
  gba_physical_key_mapper_formal #(.DEBOUNCE_CYCLES(4)) u_cov (.*);
endmodule
