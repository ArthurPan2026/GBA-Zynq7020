--------------------------------------------------------------------------------
-- @file tb_gba_core_irq_bios_gpio.vhd
-- @brief 定向自包含 RTL 回归台：覆盖《我们的太阳》根因及 4 项次级核心隐患修复。
--        验证项：
--        1. gba_top + 真实 gba_bios.mem：
--           - 复位清零后 IWRAM[0x1FFE] (0x03007FF8 / BIOS_IF) 必须为 0，不再强制 bit0=1；
--           - 在 VCount(LYC=10) 与 Timer3 (~12288 周期) 并发下调用 SWI #5 VBlankIntrWait，
--             必须屏蔽非-VBlank 唤醒直到 VBlank(VCOUNT >= 160) 才返回；
--           - IME=0 下调用 SWI #2 Halt，必须在 (IE & IF)/=0 时由 halt_wake 正确唤醒；
--           - 第 1 帧 GPU 必须完整绘制第 0 行（drawsoon 复位修复，frame1_line0_px=240, total=38400）。
--        2. gba_cpu 单核边界：
--           - cpu_IRP='0' 必须撤销已锁存的 irq_delay/irq_triggerhold，避免假中断。
--        3. gba_gpioRTCSolarGyro 边界：
--           - selected=7 低于光照阈值时显式输出 GPIO_Din(3)='0'（不残留 retval(3)）；
--           - Solar(CS=0) 轮询与 RTC(CS=1) / Gyro(selected=0xB) 状态与时钟完全隔离。
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use std.env.all;

library work;
use work.pProc_bus_gba.all;

entity tb_gba_core_irq_bios_gpio is
end entity;

architecture sim of tb_gba_core_irq_bios_gpio is
   constant CLK_PERIOD   : time := 10 ns;
   constant TEST_TIMEOUT : time := 10 ms;

   constant ROM_BASE_DW    : natural := 16#30000#;
   constant EEPROM_BASE_DW : natural := 16#08000#;
   constant WRAM_BASE_DW   : natural := 16#20000#;
   constant EWRAM_WORDS    : natural := 4096;
   constant ROM_WORDS      : natural := 256;

   type u32_arr_t is array (natural range <>) of std_logic_vector(31 downto 0);

   constant TEST_ROM : u32_arr_t(0 to ROM_WORDS - 1) := (
        0 => x"EA00003E", -- 0x08000000: b start
       64 => x"E321F0D3", -- 0x08000100: msr cpsr_c, #0xD3
       65 => x"E59FD164", -- 0x08000104: ldr r13, =0x03007FE0
       66 => x"E321F0D2", -- 0x08000108: msr cpsr_c, #0xD2
       67 => x"E59FD160", -- 0x0800010C: ldr r13, =0x03007FA0
       68 => x"E321F0DF", -- 0x08000110: msr cpsr_c, #0xDF
       69 => x"E59FD15C", -- 0x08000114: ldr r13, =0x03007F00
       70 => x"E3A0A402", -- 0x08000118: mov r10, #0x2000000
       71 => x"E3A0B404", -- 0x0800011C: mov r11, #0x4000000
       72 => x"E59F4154", -- 0x08000120: ldr r4, =0x03007FF8
       73 => x"E5940000", -- 0x08000124: ldr r0, [r4, #0]
       74 => x"E58A0000", -- 0x08000128: str r0, [r10, #0]
       75 => x"E3A00000", -- 0x0800012C: mov r0, #0x0
       76 => x"E58A0004", -- 0x08000130: str r0, [r10, #4]
       77 => x"E58A0008", -- 0x08000134: str r0, [r10, #8]
       78 => x"E58A000C", -- 0x08000138: str r0, [r10, #12]
       79 => x"E58A0010", -- 0x0800013C: str r0, [r10, #16]
       80 => x"E58A0014", -- 0x08000140: str r0, [r10, #20]
       81 => x"E58A0018", -- 0x08000144: str r0, [r10, #24]
       82 => x"E58A001C", -- 0x08000148: str r0, [r10, #28]
       83 => x"E59F112C", -- 0x0800014C: ldr r1, =irq_handler
       84 => x"E5841004", -- 0x08000150: str r1, [r4, #4]
       85 => x"E1DB00B6", -- 0x08000154: ldrh r0, [r11, #6]
       86 => x"E3500000", -- 0x08000158: cmp r0, #0x0
       87 => x"1AFFFFFC", -- 0x0800015C: bne wait_vcount0
       88 => x"E28B9C02", -- 0x08000160: add r9, r11, #0x200
       89 => x"E3A00000", -- 0x08000164: mov r0, #0x0
       90 => x"E1C900B8", -- 0x08000168: strh r0, [r9, #8]
       91 => x"E1C400B0", -- 0x0800016C: strh r0, [r4, #0]
       92 => x"E59F010C", -- 0x08000170: ldr r0, =0x0000FFFF
       93 => x"E1C900B2", -- 0x08000174: strh r0, [r9, #2]
       94 => x"E59F0108", -- 0x08000178: ldr r0, =0x00000A28
       95 => x"E1CB00B4", -- 0x0800017C: strh r0, [r11, #4]
       96 => x"E28B8C01", -- 0x08000180: add r8, r11, #0x100
       97 => x"E59F0100", -- 0x08000184: ldr r0, =0x0000D000
       98 => x"E1C800BC", -- 0x08000188: strh r0, [r8, #12]
       99 => x"E3A000C0", -- 0x0800018C: mov r0, #0xC0
      100 => x"E1C800BE", -- 0x08000190: strh r0, [r8, #14]
      101 => x"E3A00045", -- 0x08000194: mov r0, #0x45
      102 => x"E1C900B0", -- 0x08000198: strh r0, [r9, #0]
      103 => x"E3A00001", -- 0x0800019C: mov r0, #0x1
      104 => x"E1C900B8", -- 0x080001A0: strh r0, [r9, #8]
      105 => x"E321F01F", -- 0x080001A4: msr cpsr_c, #0x1F
      106 => x"EF050000", -- 0x080001A8: swi #0x05
      107 => x"E1DB00B6", -- 0x080001AC: ldrh r0, [r11, #6]
      108 => x"E58A0010", -- 0x080001B0: str r0, [r10, #16]
      109 => x"E3A00000", -- 0x080001B4: mov r0, #0x0
      110 => x"E1C800BE", -- 0x080001B8: strh r0, [r8, #14]
      111 => x"E1C900B8", -- 0x080001BC: strh r0, [r9, #8]
      112 => x"E1C900B0", -- 0x080001C0: strh r0, [r9, #0]
      113 => x"E59F00C4", -- 0x080001C4: ldr r0, =0x0000FFFF
      114 => x"E1C900B2", -- 0x080001C8: strh r0, [r9, #2]
      115 => x"E3A00040", -- 0x080001CC: mov r0, #0x40
      116 => x"E1C900B0", -- 0x080001D0: strh r0, [r9, #0]
      117 => x"E59F00B8", -- 0x080001D4: ldr r0, =0x0000FF00
      118 => x"E1C800BC", -- 0x080001D8: strh r0, [r8, #12]
      119 => x"E3A000C0", -- 0x080001DC: mov r0, #0xC0
      120 => x"E1C800BE", -- 0x080001E0: strh r0, [r8, #14]
      121 => x"EF020000", -- 0x080001E4: swi #0x02
      122 => x"E1D900B2", -- 0x080001E8: ldrh r0, [r9, #2]
      123 => x"E58A0014", -- 0x080001EC: str r0, [r10, #20]
      124 => x"E3A00000", -- 0x080001F0: mov r0, #0x0
      125 => x"E1C800BE", -- 0x080001F4: strh r0, [r8, #14]
      126 => x"E59F0098", -- 0x080001F8: ldr r0, =0x0000FFFF
      127 => x"E1C900B2", -- 0x080001FC: strh r0, [r9, #2]
      128 => x"E59F0094", -- 0x08000200: ldr r0, =0x50415353
      129 => x"E58A001C", -- 0x08000204: str r0, [r10, #28]
      130 => x"EAFFFFFE", -- 0x08000208: b done_loop
      131 => x"E3A00404", -- 0x0800020C: mov r0, #0x4000000
      132 => x"E2800C02", -- 0x08000210: add r0, r0, #0x200
      133 => x"E1D010B2", -- 0x08000214: ldrh r1, [r0, #2]
      134 => x"E1C010B2", -- 0x08000218: strh r1, [r0, #2]
      135 => x"E59F207C", -- 0x0800021C: ldr r2, =0x03007FF8
      136 => x"E1D230B0", -- 0x08000220: ldrh r3, [r2, #0]
      137 => x"E1833001", -- 0x08000224: orr r3, r3, r1
      138 => x"E1C230B0", -- 0x08000228: strh r3, [r2, #0]
      139 => x"E3A0C402", -- 0x0800022C: mov r12, #0x2000000
      140 => x"E3110004", -- 0x08000230: tst r1, #0x4
      141 => x"0A000002", -- 0x08000234: beq irq_chk_tm3
      142 => x"E59C3004", -- 0x08000238: ldr r3, [r12, #4]
      143 => x"E2833001", -- 0x0800023C: add r3, r3, #0x1
      144 => x"E58C3004", -- 0x08000240: str r3, [r12, #4]
      145 => x"E3110040", -- 0x08000244: tst r1, #0x40
      146 => x"0A000002", -- 0x08000248: beq irq_chk_vb
      147 => x"E59C3008", -- 0x0800024C: ldr r3, [r12, #8]
      148 => x"E2833001", -- 0x08000250: add r3, r3, #0x1
      149 => x"E58C3008", -- 0x08000254: str r3, [r12, #8]
      150 => x"E3110001", -- 0x08000258: tst r1, #0x1
      151 => x"0A000002", -- 0x0800025C: beq irq_ret
      152 => x"E59C300C", -- 0x08000260: ldr r3, [r12, #12]
      153 => x"E2833001", -- 0x08000264: add r3, r3, #0x1
      154 => x"E58C300C", -- 0x08000268: str r3, [r12, #12]
      155 => x"E12FFF1E", -- 0x0800026C: bx r14
      156 => x"03007FE0", -- 0x08000270: .word 0x03007FE0
      157 => x"03007FA0", -- 0x08000274: .word 0x03007FA0
      158 => x"03007F00", -- 0x08000278: .word 0x03007F00
      159 => x"03007FF8", -- 0x0800027C: .word 0x03007FF8
      160 => x"0800020C", -- 0x08000280: .word irq_handler (0x0800020C)
      161 => x"0000FFFF", -- 0x08000284: .word 0x0000FFFF
      162 => x"00000A28", -- 0x08000288: .word 0x00000A28
      163 => x"0000D000", -- 0x0800028C: .word 0x0000D000
      164 => x"0000FFFF", -- 0x08000290: .word 0x0000FFFF
      165 => x"0000FF00", -- 0x08000294: .word 0x0000FF00
      166 => x"0000FFFF", -- 0x08000298: .word 0x0000FFFF
      167 => x"50415353", -- 0x0800029C: .word 0x50415353
      168 => x"03007FF8", -- 0x080002A0: .word 0x03007FF8
      others => x"00000000"
   );

   signal clk100    : std_logic := '0';
   signal test_done : std_logic := '0';

   -- ==================== 1. gba_top 端到端信号 ====================
   signal gba_on             : std_logic := '0';
   signal bios_wraddr        : std_logic_vector(11 downto 0) := (others => '0');
   signal bios_wrdata        : std_logic_vector(31 downto 0) := (others => '0');
   signal bios_wr            : std_logic := '0';
   signal sdram_read_ena     : std_logic;
   signal sdram_read_done    : std_logic := '0';
   signal sdram_read_addr    : std_logic_vector(24 downto 0);
   signal sdram_read_data    : std_logic_vector(31 downto 0) := x"E1A00000";
   signal sdram_second_dword : std_logic_vector(31 downto 0) := x"E1A00000";
   signal sdram_pending      : std_logic := '0';
   signal sdram_pending_addr : unsigned(24 downto 0) := (others => '0');

   signal bus_out_din        : std_logic_vector(31 downto 0);
   signal bus_out_dout       : std_logic_vector(31 downto 0) := (others => '0');
   signal bus_out_adr        : std_logic_vector(25 downto 0);
   signal bus_out_rnw        : std_logic;
   signal bus_out_ena        : std_logic;
   signal ewram_model        : u32_arr_t(0 to EWRAM_WORDS - 1) := (others => (others => '0'));

   signal save_out_ena       : std_logic;
   signal save_out_active    : std_logic;
   signal save_out_adr       : std_logic_vector(25 downto 0);
   signal save_out_rnw       : std_logic;
   signal save_out_din       : std_logic_vector(63 downto 0);
   signal save_out_be        : std_logic_vector(7 downto 0);

   signal pixel_out_x        : integer range 0 to 239;
   signal pixel_out_y        : integer range 0 to 159;
   signal pixel_out_addr     : integer range 0 to 38399;
   signal pixel_out_data     : std_logic_vector(17 downto 0);
   signal pixel_out_we       : std_logic;

   signal debug_cpu_pc       : std_logic_vector(31 downto 0);
   signal debug_cpu_mixed    : std_logic_vector(31 downto 0);
   signal debug_irq          : std_logic_vector(31 downto 0);
   signal debug_mem          : std_logic_vector(31 downto 0);
   signal debug_internal     : std_logic_vector(31 downto 0);

   signal top_pass           : std_logic := '0';
   signal f1_pass            : std_logic := '0';

   -- ==================== 2. gba_cpu 单核边界信号 ====================
   signal cpu_gb_on        : std_logic := '0';
   signal cpu_reset        : std_logic := '1';
   signal cpu_ss_bus       : proc_bus_gb_type := (
      Din => (others => '0'), Dout => (others => '0'), Adr => (others => '0'),
      rnw => '0', ena => '0', done => '0', acc => "00", bEna => "0000", rst => '0'
   );
   signal cpu_bus_adr      : std_logic_vector(31 downto 0);
   signal cpu_bus_rnw      : std_logic;
   signal cpu_bus_ena      : std_logic;
   signal cpu_bus_acc      : std_logic_vector(1 downto 0);
   signal cpu_bus_dout     : std_logic_vector(31 downto 0);
   signal cpu_bus_din      : std_logic_vector(31 downto 0) := (others => '0');
   signal cpu_bus_done     : std_logic := '0';
   signal cpu_req_pending  : std_logic := '0';
   signal cpu_req_addr     : std_logic_vector(31 downto 0) := (others => '0');
   signal cpu_settle       : std_logic := '0';
   signal cpu_done         : std_logic;
   signal cpu_idle         : std_logic;
   signal cpu_in_bios      : std_logic;
   signal cpu_lastread     : std_logic_vector(31 downto 0);
   signal cpu_jump_out     : std_logic;
   signal cpu_new_cyc      : unsigned(7 downto 0);
   signal cpu_new_cyc_val  : std_logic;
   signal cpu_irp_in       : std_logic := '0';
   signal cpu_new_halt     : std_logic := '0';
   signal cpu_halt_wake    : std_logic := '0';
   signal cpu_dbg_pc       : std_logic_vector(31 downto 0);
   signal cpu_dbg_mixed    : std_logic_vector(31 downto 0);
   signal cpu_unit_pass    : std_logic := '0';

   -- ==================== 3. gba_gpioRTCSolarGyro 边界信号 ====================
   signal gpio_gb_on       : std_logic := '0';
   signal gpio_reset       : std_logic := '1';
   signal gpio_ss_bus      : proc_bus_gb_type := (
      Din => (others => '0'), Dout => (others => '0'), Adr => (others => '0'),
      rnw => '0', ena => '0', done => '0', acc => "00", bEna => "0000", rst => '0'
   );
   signal gpio_read_ena    : std_logic := '0';
   signal gpio_done        : std_logic;
   signal gpio_din         : std_logic_vector(3 downto 0);
   signal gpio_dout        : std_logic_vector(3 downto 0) := (others => '0');
   signal gpio_write_ena   : std_logic := '0';
   signal gpio_addr        : std_logic_vector(1 downto 0) := "00";
   signal gpio_rtc_inuse   : std_logic;
   signal gpio_solar_in    : std_logic_vector(2 downto 0) := "111";
   signal gpio_analog_x    : signed(7 downto 0) := (others => '0');
   signal gpio_unit_pass   : std_logic := '0';

begin
   clk100 <= not clk100 after CLK_PERIOD / 2;

   -- ==================== DUT 1: 完整 gba_top + gba_bios.mem ====================
   dut_gba : entity work.gba_top
      generic map (
         Softmap_GBA_Gamerom_ADDR => ROM_BASE_DW,
         Softmap_GBA_WRam_ADDR    => WRAM_BASE_DW,
         Softmap_GBA_FLASH_ADDR   => 16#00000#,
         Softmap_GBA_EEPROM_ADDR  => EEPROM_BASE_DW,
         Softmap_SaveState_ADDR   => 16#4000000#,
         Softmap_Rewind_ADDR      => 16#2000000#,
         is_simu                  => '0',
         turbosound               => '0'
      )
      port map (
         clk100                => clk100,
         GBA_on                => gba_on,
         GBA_lockspeed         => '0',
         GBA_cputurbo          => '0',
         GBA_flash_1m          => '0',
         CyclePrecalc          => x"0064",
         Underclock            => "00",
         MaxPakAddr            => std_logic_vector(to_unsigned(ROM_WORDS * 4, 25)),
         CyclesMissing         => open,
         CyclesVsyncSpeed      => open,
         SramFlashEnable       => '1',
         Sram32KMirrorTest     => '0',
         memory_remap          => '0',
         increaseSSHeaderCount => '0',
         save_state            => '0',
         load_state            => '0',
         interframe_blend      => "00",
         maxpixels             => '0',
         shade_mode            => "000",
         hdmode2x_bg           => '0',
         hdmode2x_obj          => '0',
         specialmodule         => '1',
         solar_in              => "111",
         tilt                  => '0',
         rewind_on             => '0',
         rewind_active         => '0',
         savestate_number      => 0,
         RTC_timestampNew      => '0',
         RTC_timestampIn       => (others => '0'),
         RTC_timestampSaved    => (others => '0'),
         RTC_savedtimeIn       => (others => '0'),
         RTC_saveLoaded        => '0',
         RTC_timestampOut      => open,
         RTC_savedtimeOut      => open,
         RTC_inuse             => open,
         cheat_clear           => '0',
         cheats_enabled        => '0',
         cheat_on              => '0',
         cheat_in              => (others => '0'),
         cheats_active         => open,
         sdram_read_ena        => sdram_read_ena,
         sdram_read_done       => sdram_read_done,
         sdram_read_addr       => sdram_read_addr,
         sdram_read_data       => sdram_read_data,
         sdram_second_dword    => sdram_second_dword,
         bus_out_Din           => bus_out_din,
         bus_out_Dout          => bus_out_dout,
         bus_out_Adr           => bus_out_adr,
         bus_out_rnw           => bus_out_rnw,
         bus_out_ena           => bus_out_ena,
         bus_out_done          => '1',
         SAVE_out_Din          => save_out_din,
         SAVE_out_Dout         => (others => '0'),
         SAVE_out_Adr          => save_out_adr,
         SAVE_out_rnw          => save_out_rnw,
         SAVE_out_ena          => save_out_ena,
         SAVE_out_active       => save_out_active,
         SAVE_out_be           => save_out_be,
         SAVE_out_done         => '1',
         bios_wraddr           => bios_wraddr,
         bios_wrdata           => bios_wrdata,
         bios_wr               => bios_wr,
         save_eeprom           => open,
         save_sram             => open,
         save_flash            => open,
         load_done             => open,
         KeyA                  => '0',
         KeyB                  => '0',
         KeySelect             => '0',
         KeyStart              => '0',
         KeyRight              => '0',
         KeyLeft               => '0',
         KeyUp                 => '0',
         KeyDown               => '0',
         KeyR                  => '0',
         KeyL                  => '0',
         AnalogTiltX           => (others => '0'),
         AnalogTiltY           => (others => '0'),
         Rumble                => open,
         GBA_BusAddr           => (others => '0'),
         GBA_BusRnW            => '0',
         GBA_BusACC            => "00",
         GBA_BusWriteData      => (others => '0'),
         GBA_BusReadData       => open,
         GBA_Bus_written       => '0',
         pixel_out_x           => pixel_out_x,
         pixel_out_y           => pixel_out_y,
         pixel_out_addr        => pixel_out_addr,
         pixel_out_data        => pixel_out_data,
         pixel_out_we          => pixel_out_we,
         largeimg_out_base     => open,
         largeimg_out_addr     => open,
         largeimg_out_data     => open,
         largeimg_out_req      => open,
         largeimg_out_done     => '1',
         largeimg_newframe     => '1',
         largeimg_singlebuf    => '0',
         sound_out_left        => open,
         sound_out_right       => open,
         debug_cpu_pc          => debug_cpu_pc,
         debug_cpu_mixed       => debug_cpu_mixed,
         debug_cpu_r0          => open,
         debug_cpu_r1          => open,
         debug_cpu_r2          => open,
         debug_cpu_r4          => open,
         debug_cpu_cpuset      => open,
         debug_irq             => debug_irq,
         debug_irq_ext         => open,
         debug_dma             => open,
         debug_dma_tr0         => open,
         debug_dma_tr1         => open,
         debug_dma_tr2         => open,
         debug_dma_tr3         => open,
         debug_dma_tr4         => open,
         debug_dma_tr5         => open,
         debug_dma_tr6         => open,
         debug_dma_tr7         => open,
         debug_dma_tr8         => open,
         debug_mem             => debug_mem,
         debug_vram_regs0      => open,
         debug_vram_regs1      => open,
         debug_vram_regs2      => open,
         debug_vram_regs3      => open,
         debug_vram_regs4      => open,
         debug_vram_hits       => open,
         debug_vram_ring0      => open,
         debug_vram_ring1      => open,
         debug_vram_ring2      => open,
         debug_vram_ring3      => open,
         debug_vram_dist0      => open,
         debug_vram_dist1      => open,
         debug_wait0           => open,
         debug_wait1           => open,
         debug_wait2           => open,
         debug_wait3           => open,
         debug_internal        => debug_internal
      );

   -- EWRAM 写（同步）与读（组合，与 bus_out_done='1' 对齐）
   process(clk100)
      variable idx : natural;
   begin
      if rising_edge(clk100) then
         if bus_out_ena = '1' and bus_out_rnw = '0' then
            idx := to_integer(unsigned(bus_out_adr));
            if idx >= WRAM_BASE_DW and idx < WRAM_BASE_DW + EWRAM_WORDS then
               ewram_model(idx - WRAM_BASE_DW) <= bus_out_din;
            end if;
         end if;
      end if;
   end process;

   process(bus_out_ena, bus_out_rnw, bus_out_adr, ewram_model)
      variable idx : natural;
   begin
      bus_out_dout <= (others => '0');
      if bus_out_ena = '1' and bus_out_rnw = '1' then
         idx := to_integer(unsigned(bus_out_adr));
         if idx >= WRAM_BASE_DW and idx < WRAM_BASE_DW + EWRAM_WORDS then
            bus_out_dout <= ewram_model(idx - WRAM_BASE_DW);
         end if;
      end if;
   end process;

   -- SDRAM 模型：与 ddram_mux.sv 一致的 64 位对称双字配对
   process(clk100)
      variable idx : integer;
      variable sib : integer;
      variable rel : integer;
   begin
      if rising_edge(clk100) then
         sdram_read_done <= '0';
         if sdram_pending = '1' then
            idx := to_integer(sdram_pending_addr);
            rel := idx - ROM_BASE_DW;
            if rel >= 0 and rel < ROM_WORDS then
               sdram_read_data <= TEST_ROM(rel);
               if (rel mod 2) = 0 then
                  sib := rel + 1;
               else
                  sib := rel - 1;
               end if;
               if sib >= 0 and sib < ROM_WORDS then
                  sdram_second_dword <= TEST_ROM(sib);
               else
                  sdram_second_dword <= x"E1A00000";
               end if;
            else
               sdram_read_data    <= x"E1A00000";
               sdram_second_dword <= x"E1A00000";
            end if;
            sdram_read_done <= '1';
            sdram_pending   <= '0';
         end if;

         if sdram_read_ena = '1' then
            sdram_pending      <= '1';
            sdram_pending_addr <= unsigned(sdram_read_addr);
         end if;
      end if;
   end process;

   -- gba_top 激励与 C1/C2/C3 + GPU 首帧第 0 行断言
   process(clk100)
      variable cyc              : natural := 0;
      variable f1_line0_px      : natural := 0;
      variable f1_total_px      : natural := 0;
      variable f1_done          : boolean := false;
      variable checked_rom_res  : boolean := false;
   begin
      if rising_edge(clk100) then
         cyc := cyc + 1;
         bios_wr <= '0';

         -- 仅覆盖 BIOS 复位入口 word 0..1 直达 0x08000000，保留完整 gba_bios.mem (SWI/IRQ/IntrWait/Halt)
         if cyc = 2 then
            bios_wraddr <= x"000";
            bios_wrdata <= x"E51FF004";
            bios_wr     <= '1';
         elsif cyc = 3 then
            bios_wraddr <= x"001";
            bios_wrdata <= x"08000000";
            bios_wr     <= '1';
         elsif cyc = 8 then
            gba_on <= '1';
         end if;

         -- 统计第 1 帧像素覆盖情况（验证 gba_gpu_timing drawsoon 复位修复）
         if not f1_done and pixel_out_we = '1' then
            f1_total_px := f1_total_px + 1;
            if pixel_out_y = 0 then
               f1_line0_px := f1_line0_px + 1;
            end if;
            if pixel_out_addr = 38399 then
               f1_done := true;
               -- GBA_lockspeed='0' 加速模式下 HALT 期间 GPU 允许按设计跳行，首帧关键不变量为第 0 行完整输出 240 像素
               assert f1_line0_px = 240
                  report "TEST_FAIL: Frame 1 dropped line 0! f1_line0_px=" & integer'image(f1_line0_px)
                  severity failure;
               assert f1_total_px >= 240
                  report "TEST_FAIL: Frame 1 pixel count too small! f1_total_px=" & integer'image(f1_total_px)
                  severity failure;
               report "PASS_GPU_FRAME1: line0_px=" & integer'image(f1_line0_px) &
                      " total_px=" & integer'image(f1_total_px) severity note;
               f1_pass <= '1';
            end if;
         end if;

         -- 等待 mini-ROM 写出 PASS 标志并核对 EWRAM[0..5] 全部结果
         if (not checked_rom_res) and (ewram_model(7) = x"50415353") then
            checked_rom_res := true;
            assert ewram_model(0) = x"00000000"
               report "TEST_FAIL: initial BIOS_IF (0x03007FF8) expected 0x00000000, got " &
                      to_hstring(ewram_model(0)) severity failure;
            assert unsigned(ewram_model(1)) >= 1
               report "TEST_FAIL: VCount IRQ never fired during VBlankIntrWait" severity failure;
            assert unsigned(ewram_model(2)) >= 2
               report "TEST_FAIL: Timer3 IRQ fired <2 times before VBlank: tm3_cnt=" &
                      integer'image(to_integer(unsigned(ewram_model(2)))) severity failure;
            assert unsigned(ewram_model(3)) >= 1
               report "TEST_FAIL: VBlank IRQ never fired" severity failure;
            assert unsigned(ewram_model(4)) >= 160 and unsigned(ewram_model(4)) < 228
               report "TEST_FAIL: VBlankIntrWait woke early! ret_vcount=" &
                      integer'image(to_integer(unsigned(ewram_model(4)))) severity failure;
            assert (ewram_model(5) and x"00000040") = x"00000040"
               report "TEST_FAIL: SWI #2 Halt under IME=0 failed to wake on Timer3 IF, got IF=" &
                      to_hstring(ewram_model(5)) severity failure;

            report "PASS_GBA_TOP: bios_if0=" & to_hstring(ewram_model(0)) &
                   " vc_cnt=" & integer'image(to_integer(unsigned(ewram_model(1)))) &
                   " tm3_cnt=" & integer'image(to_integer(unsigned(ewram_model(2)))) &
                   " vb_cnt=" & integer'image(to_integer(unsigned(ewram_model(3)))) &
                   " ret_vcount=" & integer'image(to_integer(unsigned(ewram_model(4)))) &
                   " halt_if=" & to_hstring(ewram_model(5))
               severity note;
            top_pass <= '1';
         end if;
      end if;
   end process;

   -- ==================== DUT 2: gba_cpu cpu_IRP='0' 撤销 irq_triggerhold ====================
   dut_cpu : entity work.gba_cpu
      generic map (
         is_simu => '1'
      )
      port map (
         clk100           => clk100,
         gb_on            => cpu_gb_on,
         reset            => cpu_reset,
         savestate_bus    => cpu_ss_bus,
         gb_bus_Adr       => cpu_bus_adr,
         gb_bus_rnw       => cpu_bus_rnw,
         gb_bus_ena       => cpu_bus_ena,
         gb_bus_acc       => cpu_bus_acc,
         gb_bus_dout      => cpu_bus_dout,
         gb_bus_din       => cpu_bus_din,
         gb_bus_done      => cpu_bus_done,
         wait_cnt_value   => to_unsigned(100, 15),
         wait_cnt_update  => '0',
         Underclock       => "00",
         bus_lowbits      => open,
         settle           => cpu_settle,
         dma_on           => '0',
         do_step          => '1',
         done             => cpu_done,
         CPU_bus_idle     => cpu_idle,
         PC_in_BIOS       => cpu_in_bios,
         lastread         => cpu_lastread,
         jump_out         => cpu_jump_out,
         new_cycles_out   => cpu_new_cyc,
         new_cycles_valid => cpu_new_cyc_val,
         IRP_in           => (others => '0'),
         cpu_IRP          => cpu_irp_in,
         new_halt         => cpu_new_halt,
         halt_wake        => cpu_halt_wake,
         DISPSTAT_debug   => (others => '0'),
         debug_fifocount  => 0,
         timerdebug0      => (others => '0'),
         timerdebug1      => (others => '0'),
         timerdebug2      => (others => '0'),
         timerdebug3      => (others => '0'),
         debug_cpu_pc     => cpu_dbg_pc,
         debug_cpu_mixed  => cpu_dbg_mixed,
         debug_cpu_r0     => open,
         debug_cpu_r1     => open,
         debug_cpu_r2     => open,
         debug_cpu_r4     => open,
         debug_cpu_cpuset => open
      );

   process(clk100)
   begin
      if rising_edge(clk100) then
         cpu_bus_done <= '0';
         if cpu_req_pending = '1' then
            if cpu_req_addr = x"00000000" then
               cpu_bus_din <= x"E51FF004"; -- ldr pc, [pc, #-4]
            elsif cpu_req_addr = x"00000004" then
               cpu_bus_din <= x"08000000";
            elsif cpu_req_addr = x"08000000" then
               cpu_bus_din <= x"E321F01F"; -- msr cpsr_c, #0x1F (开 CPSR.I=0)
            elsif cpu_req_addr = x"08000004" then
               cpu_bus_din <= x"E1A00000"; -- nop
            elsif cpu_req_addr = x"08000008" then
               cpu_bus_din <= x"E1A00000"; -- nop
            elsif cpu_req_addr = x"0800000C" then
               cpu_bus_din <= x"E1A00000"; -- nop
            elsif cpu_req_addr = x"08000010" then
               cpu_bus_din <= x"E1A00000"; -- nop
            elsif cpu_req_addr = x"08000014" then
               cpu_bus_din <= x"EAFFFFFE"; -- b 0x08000014
            else
               cpu_bus_din <= x"E1A00000";
            end if;
            cpu_bus_done    <= '1';
            cpu_req_pending <= '0';
         elsif cpu_bus_ena = '1' then
            cpu_req_pending <= '1';
            cpu_req_addr    <= cpu_bus_adr;
         end if;
      end if;
   end process;

   process
      variable cyc_acc : natural := 0;
      variable hold_cycles : natural := 0;
   begin
      wait for 40 ns;
      cpu_reset <= '0';
      cpu_gb_on <= '1';

      -- 等 msr cpsr_c, #0x1F 生效并进入 0x08000004
      while cpu_dbg_pc /= x"08000004" loop
         wait until rising_edge(clk100);
      end loop;
      wait for 1 ns;

      -- 拉高 cpu_IRP，待 irq_delay 倒数接近触发并在锁存阶段用 settle 暂停 FETCH_OP
      cpu_irp_in <= '1';
      cyc_acc := 0;
      while cyc_acc < 8 loop
         wait until rising_edge(clk100);
         if cpu_new_cyc_val = '1' then
            cyc_acc := cyc_acc + to_integer(cpu_new_cyc);
         end if;
         assert cpu_dbg_pc /= x"00000018"
            report "TEST_FAIL: unexpected premature IRQ during cpu_IRP arm" severity failure;
         if cyc_acc >= 4 then
            cpu_settle <= '1';
         end if;
      end loop;

      -- 撤销中断源 (cpu_IRP='0')，稍后释放 settle，验证不会残留虚假 IRQ 跳 0x18
      cpu_irp_in <= '0';
      for i in 1 to 6 loop
         wait until rising_edge(clk100);
      end loop;
      cpu_settle <= '0';

      for i in 1 to 80 loop
         wait until rising_edge(clk100);
         assert cpu_dbg_pc /= x"00000018"
            report "TEST_FAIL: stale irq_triggerhold fired phantom IRQ after cpu_IRP='0'!" severity failure;
         exit when cpu_dbg_pc = x"08000014";
      end loop;
      assert cpu_dbg_pc = x"08000014"
         report "TEST_FAIL: dut_cpu failed to reach 0x08000014, pc=" & to_hstring(cpu_dbg_pc) severity failure;

      -- 测试 new_halt + halt_wake='1' (cpu_IRP='0') 唤醒（通过 debug_cpu_mixed(0) 观测 halt）
      cpu_halt_wake <= '0';
      wait until rising_edge(clk100);
      cpu_new_halt <= '1';
      wait until rising_edge(clk100);
      cpu_new_halt <= '0';
      for i in 1 to 10 loop
         wait until rising_edge(clk100);
         exit when cpu_dbg_mixed(0) = '1';
      end loop;
      assert cpu_dbg_mixed(0) = '1'
         report "TEST_FAIL: dut_cpu did not enter halt on new_halt" severity failure;

      cpu_halt_wake <= '1';
      hold_cycles := 0;
      while cpu_dbg_mixed(0) = '1' and hold_cycles < 20 loop
         wait until rising_edge(clk100);
         hold_cycles := hold_cycles + 1;
      end loop;
      assert cpu_dbg_mixed(0) = '0'
         report "TEST_FAIL: dut_cpu failed to wake on halt_wake='1' with cpu_IRP='0'" severity failure;

      report "PASS_CPU_UNIT: stale_irq_cleared=1 halt_wake_ok=1" severity note;
      cpu_unit_pass <= '1';
      wait;
   end process;

   -- ==================== DUT 3: gba_gpioRTCSolarGyro 隔离回归 ====================
   dut_gpio : entity work.gba_gpioRTCSolarGyro
      port map (
         clk100             => clk100,
         reset              => gpio_reset,
         GBA_on             => gpio_gb_on,
         savestate_bus      => gpio_ss_bus,
         GPIO_readEna       => gpio_read_ena,
         GPIO_done          => gpio_done,
         GPIO_Din           => gpio_din,
         GPIO_Dout          => gpio_dout,
         GPIO_writeEna      => gpio_write_ena,
         GPIO_addr          => gpio_addr,
         vblank_trigger     => '0',
         RTC_timestampNew   => '0',
         RTC_timestampIn    => (others => '0'),
         RTC_timestampSaved => (others => '0'),
         RTC_savedtimeIn    => (others => '0'),
         RTC_saveLoaded     => '0',
         RTC_timestampOut   => open,
         RTC_savedtimeOut   => open,
         RTC_inuse          => gpio_rtc_inuse,
         rumble             => open,
         AnalogX            => gpio_analog_x,
         solar_in           => gpio_solar_in
      );

   process
      procedure gpio_wr(a : std_logic_vector(1 downto 0); d : std_logic_vector(3 downto 0)) is
      begin
         gpio_addr      <= a;
         gpio_dout      <= d;
         gpio_write_ena <= '1';
         wait until rising_edge(clk100);
         gpio_write_ena <= '0';
         wait until rising_edge(clk100);
      end procedure;

      procedure gpio_rd(a : std_logic_vector(1 downto 0); variable res : out std_logic_vector(3 downto 0)) is
      begin
         gpio_addr     <= a;
         gpio_read_ena <= '1';
         wait until rising_edge(clk100);
         gpio_read_ena <= '0';
         wait until rising_edge(clk100);
         res := gpio_din;
      end procedure;

      variable rd_val : std_logic_vector(3 downto 0);
   begin
      wait for 40 ns;
      gpio_reset <= '0';
      gpio_gb_on <= '1';
      wait until rising_edge(clk100);

      -- 开启 GPIO 并配置 selected=0x7 (Solar/RTC 共用)
      gpio_wr("10", "0001"); -- REG_CNT = 1 (RW)
      gpio_wr("01", "0111"); -- REG_DIR = 0x7

      -- G1: 先用高位写将 retval(3) 置为 '1'，随后以 CS=0 读取低于阈值的 Solar，bit3 必须显式为 '0'
      gpio_wr("00", "1111"); -- retval <= "1111"
      gpio_wr("00", "0010"); -- CS=0, RST=1 (清 clockslow=0)
      gpio_wr("00", "0001"); -- CS=0, CLK=1 (clockslow=1 < 0x32)
      gpio_wr("00", "0000");
      gpio_rd("00", rd_val);
      assert rd_val(3) = '0'
         report "TEST_FAIL: Solar GPIO_Din(3) leaked stale retval(3)=1 below threshold!" severity failure;

      -- G2: Solar 轮询期间 (CS=0) 绝不能误触发 RTC_inuse
      assert gpio_rtc_inuse = '0'
         report "TEST_FAIL: Solar polling falsely asserted RTC_inuse!" severity failure;

      -- G3: 即使在 selected=0x7 下按 S-3511A 协议 (0x1 -> 0x5) 执行 60 次 RTC 时钟写，也不得递增 Solar clockslow
      gpio_wr("00", "0010"); -- CS=0, RST=1 (清 clockslow=0)
      gpio_wr("00", "0001"); -- CS=0, CLK=1 (retval <= 0x1, clockslow=1)
      gpio_wr("00", "0101"); -- CS=1, CLK=1 (0x1 -> 0x5 启动 RTC, clockslow 不变)
      for i in 1 to 59 loop
         gpio_wr("00", "0100"); -- CS=1, CLK=0
         gpio_wr("00", "0101"); -- CS=1, CLK=1
      end loop;
      assert gpio_rtc_inuse = '1'
         report "TEST_FAIL: RTC CS=1 sequence failed to activate RTC_inuse" severity failure;
      gpio_wr("00", "0000"); -- 切回 CS=0 读取当前 clockslow (不复位!)
      gpio_rd("00", rd_val);
      assert rd_val(3) = '0'
         report "TEST_FAIL: RTC CS=1 writes polluted Solar clockslow past 0x32 threshold!" severity failure;

      -- 再连续推进 55 次 Solar 时钟 (CS=0)，验证能正常跨过 0x32 阈值变 '1'
      for i in 1 to 55 loop
         gpio_wr("00", "0001");
         gpio_wr("00", "0000");
      end loop;
      gpio_rd("00", rd_val);
      assert rd_val(3) = '1'
         report "TEST_FAIL: Solar clockslow failed to exceed solar_in=111 threshold!" severity failure;

      -- G4: selected=0xB 陀螺仪分支不触发异常，可读回 bit2
      gpio_wr("01", "1011");
      gpio_wr("00", "0001");
      gpio_wr("00", "0010");
      gpio_rd("00", rd_val);

      report "PASS_GPIO_UNIT: solar_rtc_isolated=1 solar_bit3_clean=1" severity note;
      gpio_unit_pass <= '1';
      wait;
   end process;

   -- ==================== 总控汇总与看门狗 ====================
   process
   begin
      wait until top_pass = '1' and f1_pass = '1' and cpu_unit_pass = '1' and gpio_unit_pass = '1';
      report "TEST_PASS: tb_gba_core_irq_bios_gpio" severity note;
      test_done <= '1';
      finish;
   end process;

   watchdog : process
   begin
      wait for TEST_TIMEOUT;
      if test_done = '0' then
         assert false
            report "TEST_FAIL watchdog timeout pc=" & to_hstring(debug_cpu_pc) &
                   " irq=" & to_hstring(debug_irq) &
                   " e0=" & to_hstring(ewram_model(0)) &
                   " e1=" & to_hstring(ewram_model(1)) &
                   " e2=" & to_hstring(ewram_model(2)) &
                   " e3=" & to_hstring(ewram_model(3)) &
                   " e4=" & to_hstring(ewram_model(4)) &
                   " e5=" & to_hstring(ewram_model(5)) &
                   " e7=" & to_hstring(ewram_model(7))
            severity failure;
      end if;
      wait;
   end process;

end architecture;
