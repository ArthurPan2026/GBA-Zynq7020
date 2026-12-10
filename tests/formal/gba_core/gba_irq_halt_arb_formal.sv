// ============================================================================
// @file gba_irq_halt_arb_formal.sv
// @brief gba_top.vhd L1258-1305 中断锁存（W1C vs 硬件事件竞争、VBlank 兜底补打）
//        与 HALT 唤醒解耦形式化证明
// @targets src/rtl/gba-core/rtl/gba_top.vhd
// ============================================================================
`default_nettype none

module gba_irq_halt_arb_formal (
    input  wire        clk100,
    input  wire        reset,
    input  wire        gbaon,
    input  wire        loading_savestate,
    input  wire [15:0] reg_irp_ie,
    input  wire        reg_ime,
    input  wire [15:0] reg_irp_if,
    input  wire        if_written,
    input  wire        reg_haltcnt_written,
    input  wire        reg_haltcnt_bit15,
    input  wire        irp_vblank,
    input  wire        irp_hblank,
    input  wire        irp_lcdstat,
    input  wire [3:0]  irp_timer,
    input  wire        irp_serial,
    input  wire [3:0]  irp_dma,
    input  wire        irp_joypad,
    input  wire        vblank_trigger,
    input  wire        dispstat_vb_irq_en,
    output reg  [15:0] irp_flags,
    output reg         cpu_irp,
    output reg         cpu_halt_wake,
    output reg         new_halt
);

    reg init_done = 1'b0;

    // 与 src/rtl/gba-core/rtl/gba_top.vhd L1258-1305 保持逐位等价的结构映射
    // （由 run_gba_core_formal.py 在求解前对 gba_top.vhd 执行结构绑定静态校验）
    wire [15:0] hw_irp_vec = {
        3'b000,
        irp_joypad,
        irp_dma[3:0],
        irp_serial,
        irp_timer[3:0],
        irp_lcdstat,
        irp_hblank,
        (irp_vblank || (vblank_trigger && dispstat_vb_irq_en))
    };

    wire [15:0] irp_cleared = if_written ? (irp_flags & ~reg_irp_if) : irp_flags;
    wire [15:0] irp_next    = irp_cleared | hw_irp_vec;

    always @(posedge clk100) begin
        init_done <= 1'b1;
        if (reset) begin
            irp_flags     <= 16'h0000;
            cpu_irp       <= 1'b0;
            cpu_halt_wake <= 1'b0;
            new_halt      <= 1'b0;
        end else if (gbaon) begin
            irp_flags <= irp_next;

            cpu_irp       <= 1'b0;
            cpu_halt_wake <= 1'b0;
            if ((irp_next & reg_irp_ie) != 16'h0000) begin
                cpu_halt_wake <= 1'b1;
                if (reg_ime) begin
                    cpu_irp <= 1'b1;
                end
            end

            new_halt <= 1'b0;
            if (reg_haltcnt_written && !loading_savestate) begin
                if (!reg_haltcnt_bit15) begin
                    new_halt <= 1'b1;
                end
            end
        end
    end

`ifdef FORMAL
    always @(posedge clk100) begin
        if (!init_done) begin
            assume (reset == 1'b1);
        end
        assume (gbaon == !reset);

        if (init_done) begin
            // [安全性质 1] 复位次拍清空全部中断标志、唤醒与 HALT 脉冲
            if ($past(reset)) begin
                assert (irp_flags == 16'h0000);
                assert (cpu_irp == 1'b0);
                assert (cpu_halt_wake == 1'b0);
                assert (new_halt == 1'b0);
            end else begin
                // [安全性质 2] 同拍 W1C 清位与硬件置位竞争时，硬件中断（含 VBlank 兜底）绝对不丢失
                assert ((irp_flags & $past(hw_irp_vec)) == $past(hw_irp_vec));

                // [安全性质 3] 非 W1C 清位且无复位时，已锁存的中断标志位单调不丢失
                if (!$past(if_written)) begin
                    assert ((irp_flags & $past(irp_flags)) == $past(irp_flags));
                end

                // [安全性质 4] 若某位既未被软件清零也未被硬件置位，必保持原值
                if ($past(if_written)) begin
                    assert ((irp_flags & ~$past(hw_irp_vec)) == ($past(irp_flags) & ~$past(reg_irp_if) & ~$past(hw_irp_vec)));
                end

                // [安全性质 5] HALT 唤醒解耦 IME：当 irp_next & IE != 0 时，无论 IME=0 还是 1，cpu_halt_wake 必置 1
                assert (cpu_halt_wake == (($past(irp_next) & $past(reg_irp_ie)) != 16'h0000));

                // [安全性质 6] CPU 中断门控：IME=0 时绝不向 CPU 打出 cpu_irp；IME=1 时精确等于 cpu_halt_wake
                if (!$past(reg_ime)) begin
                    assert (cpu_irp == 1'b0);
                end
                assert (cpu_irp == ($past(reg_ime) && cpu_halt_wake));

                // [安全性质 7] 读档或 STOP 模式 (bit15=1) 时绝不触发 HALT 脉冲
                if ($past(loading_savestate) || $past(reg_haltcnt_bit15) || !$past(reg_haltcnt_written)) begin
                    assert (new_halt == 1'b0);
                end
            end

            // [可达覆盖 1] 同拍 W1C 清位 + 硬件 VBlank 脉冲竞争，VBlank 位保留不丢
            cover (!$past(reset) && $past(if_written) && $past(reg_irp_if[0]) && $past(irp_vblank) && irp_flags[0]);

            // [可达覆盖 2] IME=0 下 VBlank 兜底补打唤醒 HALT（cpu_halt_wake=1 且 cpu_irp=0）
            cover (!$past(reset) && !$past(reg_ime) && $past(vblank_trigger) && $past(dispstat_vb_irq_en) && $past(reg_irp_ie[0]) && cpu_halt_wake && !cpu_irp);
        end
    end
`endif

endmodule
`default_nettype wire
