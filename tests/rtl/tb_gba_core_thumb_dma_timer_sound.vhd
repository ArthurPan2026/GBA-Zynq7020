--------------------------------------------------------------------------------
-- @file tb_gba_core_thumb_dma_timer_sound.vhd
-- @brief 自包含 ARMv4T+Thumb16 微程序 RTL 联合仿真台（基于真实 gba_top + gba_bios.mem）
--        覆盖：
--        1. ARM <-> Thumb BX 切换、Thumb ALU 与 Thumb 态 SWI #6 (BIOS Div(100,7)=14 rem 2)
--        2. Timer0 -> Timer1 Count-up 级联中断 + Thumb 态 IRQ 抢占与返回（LR_irq-4 / 寄存器完好）
--        3. Timer1 ISR 内开启 IME=1 / SYS 模式，触发 Timer2 嵌套 IRQ（max_depth >= 2）
--        4. HBlank Repeat DMA0（连续 4 行自动搬运）与 DMA3 32-bit 批量拷贝校验
--        5. DirectSound FIFO A + DMA1 + Timer0 联动，在硬件输出口观测非零 PCM 音频波形
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use std.env.all;

library work;
use work.pProc_bus_gba.all;

entity tb_gba_core_thumb_dma_timer_sound is
end entity;

architecture sim of tb_gba_core_thumb_dma_timer_sound is
   constant CLK_PERIOD   : time := 10 ns;
   constant TEST_TIMEOUT : time := 1 ms;

   constant ROM_BASE_DW    : natural := 16#30000#;
   constant EEPROM_BASE_DW : natural := 16#08000#;
   constant WRAM_BASE_DW   : natural := 16#20000#;
   constant EWRAM_WORDS    : natural := 4096;
   constant ROM_WORDS      : natural := 512;

   type u32_arr_t is array (natural range <>) of std_logic_vector(31 downto 0);

   constant TEST_ROM : u32_arr_t(0 to ROM_WORDS - 1) := (
        0 => x"EA00003E",
       64 => x"E321F0D3",
       65 => x"E59FD04C",
       66 => x"E321F0D2",
       67 => x"E59FD048",
       68 => x"E321F0DF",
       69 => x"E59FD044",
       70 => x"E3A0A402",
       71 => x"E3A00000",
       72 => x"E3A01010",
       73 => x"E48A0004",
       74 => x"E2511001",
       75 => x"1AFFFFFC",
       76 => x"E3A0A402",
       77 => x"E3A0B301",
       78 => x"E59F0024",
       79 => x"E12FFF10",
       80 => x"21072064",
       81 => x"0400DF06",
       82 => x"43080209",
       83 => x"431022A5",
       84 => x"60184B05",
       85 => x"47004805",
       86 => x"03007FE0",
       87 => x"03007FA0",
       88 => x"03007F00",
       89 => x"08000141",
       90 => x"02000000",
       91 => x"08000170",
       92 => x"E59F4084",
       93 => x"E59F1084",
       94 => x"E5841004",
       95 => x"E28B9C02",
       96 => x"E3A00000",
       97 => x"E1C900B8",
       98 => x"E59F0074",
       99 => x"E1C900B2",
      100 => x"E3A00030",
      101 => x"E1C900B0",
      102 => x"E28B8C01",
      103 => x"E3A00CFA",
      104 => x"E1C800B8",
      105 => x"E3A000C0",
      106 => x"E1C800BA",
      107 => x"E59F0054",
      108 => x"E1C800B4",
      109 => x"E3A000C4",
      110 => x"E1C800B6",
      111 => x"E59F0048",
      112 => x"E1C800B0",
      113 => x"E3A00080",
      114 => x"E1C800B2",
      115 => x"E3A00001",
      116 => x"E1C900B8",
      117 => x"E321F01F",
      118 => x"E59F0030",
      119 => x"E12FFF10",
      120 => x"253C245A",
      121 => x"68584B0B",
      122 => x"D0FC2800",
      123 => x"D1032C5A",
      124 => x"D1012D3C",
      125 => x"60D84808",
      126 => x"47004808",
      127 => x"03007FF8",
      128 => x"08000220",
      129 => x"0000FFFF",
      130 => x"0000FFFC",
      131 => x"0000FFC0",
      132 => x"080001E1",
      133 => x"02000000",
      134 => x"C0DE0001",
      135 => x"080002E0",
      136 => x"E2802C02",
      137 => x"E1D210B2",
      138 => x"E1C210B2",
      139 => x"E59F3234",
      140 => x"E1D3C0B0",
      141 => x"E18CC001",
      142 => x"E1C3C0B0",
      143 => x"E3A03402",
      144 => x"E593C020",
      145 => x"E28CC001",
      146 => x"E583C020",
      147 => x"E5932008",
      148 => x"E15C0002",
      149 => x"C583C008",
      150 => x"E3110020",
      151 => x"0A000005",
      152 => x"E2802C01",
      153 => x"E3A0C000",
      154 => x"E1C2C0BA",
      155 => x"E593C024",
      156 => x"E28CC001",
      157 => x"E583C024",
      158 => x"E3110010",
      159 => x"0A000012",
      160 => x"E2802C01",
      161 => x"E3A0C000",
      162 => x"E1C2C0B2",
      163 => x"E1C2C0B6",
      164 => x"E593C004",
      165 => x"E28CC001",
      166 => x"E583C004",
      167 => x"E14FC000",
      168 => x"E92D5010",
      169 => x"E321F01F",
      170 => x"E92D4000",
      171 => x"E59F41B8",
      172 => x"E594C000",
      173 => x"E35C0000",
      174 => x"0AFFFFFB",
      175 => x"E8BD4000",
      176 => x"E321F092",
      177 => x"E8BD5010",
      178 => x"E16FF00C",
      179 => x"E3A03402",
      180 => x"E593C020",
      181 => x"E24CC001",
      182 => x"E583C020",
      183 => x"E12FFF1E",
      184 => x"E3A0A402",
      185 => x"E3A0B301",
      186 => x"E28B9C02",
      187 => x"E3A00000",
      188 => x"E1C900B8",
      189 => x"E321F0DF",
      190 => x"E59F1170",
      191 => x"E59F2170",
      192 => x"E3A03008",
      193 => x"E0C120B2",
      194 => x"E2822001",
      195 => x"E2533001",
      196 => x"1AFFFFFB",
      197 => x"E59F115C",
      198 => x"E3A00000",
      199 => x"E5810000",
      200 => x"E5810004",
      201 => x"E1DB00B6",
      202 => x"E350008C",
      203 => x"AAFFFFFC",
      204 => x"E1A04000",
      205 => x"E28B70B0",
      206 => x"E59F0130",
      207 => x"E5870000",
      208 => x"E59F0130",
      209 => x"E5870004",
      210 => x"E59F012C",
      211 => x"E5870008",
      212 => x"E2845005",
      213 => x"E1DB00B6",
      214 => x"E1500005",
      215 => x"BAFFFFFC",
      216 => x"E3A00000",
      217 => x"E1C700BA",
      218 => x"E59F1108",
      219 => x"E5910000",
      220 => x"E59F2108",
      221 => x"E1500002",
      222 => x"1A00001E",
      223 => x"E5910004",
      224 => x"E59F20FC",
      225 => x"E1500002",
      226 => x"1A00001A",
      227 => x"E59F10F4",
      228 => x"E3A0245A",
      229 => x"E3A03010",
      230 => x"E4812004",
      231 => x"E2822001",
      232 => x"E2533001",
      233 => x"1AFFFFFB",
      234 => x"E28B70D4",
      235 => x"E59F00D4",
      236 => x"E5870000",
      237 => x"E59F00D0",
      238 => x"E5870004",
      239 => x"E59F00CC",
      240 => x"E5870008",
      241 => x"E1A00000",
      242 => x"E1A00000",
      243 => x"E59F10B8",
      244 => x"E3A0245A",
      245 => x"E3A03010",
      246 => x"E4910004",
      247 => x"E1500002",
      248 => x"1A000004",
      249 => x"E2822001",
      250 => x"E2533001",
      251 => x"1AFFFFF9",
      252 => x"E59F009C",
      253 => x"E58A0010",
      254 => x"E59F1098",
      255 => x"E59F2098",
      256 => x"E3A03010",
      257 => x"E4812004",
      258 => x"E2533001",
      259 => x"1AFFFFFC",
      260 => x"E3A00080",
      261 => x"E1CB08B4",
      262 => x"E59F0080",
      263 => x"E1CB08B2",
      264 => x"E28B70BC",
      265 => x"E59F006C",
      266 => x"E5870000",
      267 => x"E28B00A0",
      268 => x"E5870004",
      269 => x"E59F0068",
      270 => x"E5870008",
      271 => x"E28B8C01",
      272 => x"E59F0060",
      273 => x"E1C800B0",
      274 => x"E3A00080",
      275 => x"E1C800B2",
      276 => x"E3A03E19",
      277 => x"E2533001",
      278 => x"1AFFFFFD",
      279 => x"E59F0048",
      280 => x"E58A001C",
      281 => x"EAFFFFFE",
      282 => x"03007FF8",
      283 => x"02000024",
      284 => x"02000100",
      285 => x"00001101",
      286 => x"02000200",
      287 => x"A2000001",
      288 => x"11021101",
      289 => x"11041103",
      290 => x"02000400",
      291 => x"02000600",
      292 => x"84000010",
      293 => x"D0A30010",
      294 => x"02000800",
      295 => x"40602050",
      296 => x"00000B04",
      297 => x"B6400004",
      298 => x"0000FFE0",
      299 => x"50ADCAFE",
      others => (others => '0')
   );

   signal clk100             : std_logic := '0';
   signal gba_on             : std_logic := '0';
   signal bios_wraddr        : std_logic_vector(11 downto 0) := (others => '0');
   signal bios_wrdata        : std_logic_vector(31 downto 0) := (others => '0');
   signal bios_wr            : std_logic := '0';
   signal sdram_read_ena     : std_logic;
   signal sdram_read_done    : std_logic := '0';
   signal sdram_read_addr    : std_logic_vector(24 downto 0);
   signal sdram_read_data    : std_logic_vector(31 downto 0) := (others => '0');
   signal sdram_second_dword : std_logic_vector(31 downto 0) := (others => '0');

   signal bus_out_din        : std_logic_vector(31 downto 0);
   signal bus_out_dout       : std_logic_vector(31 downto 0) := (others => '0');
   signal bus_out_adr        : std_logic_vector(25 downto 0);
   signal bus_out_rnw        : std_logic;
   signal bus_out_ena        : std_logic;

   signal sound_out_left     : std_logic_vector(15 downto 0);
   signal sound_out_right    : std_logic_vector(15 downto 0);
   signal debug_cpu_pc       : std_logic_vector(31 downto 0);
   signal debug_cpu_mixed    : std_logic_vector(31 downto 0);
   signal debug_irq          : std_logic_vector(31 downto 0);
   signal debug_mem          : std_logic_vector(31 downto 0);

   signal ewram              : u32_arr_t(0 to EWRAM_WORDS - 1) := (others => (others => '0'));
   signal sound_nz_left_cnt  : natural := 0;
   signal sound_nz_right_cnt : natural := 0;
   signal test_done          : boolean := false;

   function read_rom_word(dw_addr : unsigned(24 downto 0)) return std_logic_vector is
      variable idx : integer;
   begin
      idx := to_integer(dw_addr) - ROM_BASE_DW;
      if (idx >= 0 and idx < ROM_WORDS) then
         return TEST_ROM(idx);
      else
         return x"E1A00000";
      end if;
   end function;

begin
   clk100 <= not clk100 after CLK_PERIOD / 2;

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
         specialmodule         => '0',
         solar_in              => "000",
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
         SAVE_out_Din          => open,
         SAVE_out_Dout         => (others => '0'),
         SAVE_out_Adr          => open,
         SAVE_out_rnw          => open,
         SAVE_out_ena          => open,
         SAVE_out_active       => open,
         SAVE_out_be           => open,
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
         pixel_out_x           => open,
         pixel_out_y           => open,
         pixel_out_addr        => open,
         pixel_out_data        => open,
         pixel_out_we          => open,
         largeimg_out_base     => open,
         largeimg_out_addr     => open,
         largeimg_out_data     => open,
         largeimg_out_req      => open,
         largeimg_out_done     => '1',
         largeimg_newframe     => '1',
         largeimg_singlebuf    => '0',
         sound_out_left        => sound_out_left,
         sound_out_right       => sound_out_right,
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
         debug_internal        => open
      );

   -- SDRAM ROM 只读响应（1 拍返回首字，次拍返回配对奇/偶字）
   p_sdram : process (clk100)
      variable req_dw  : unsigned(24 downto 0);
      variable mate_dw : unsigned(24 downto 0);
   begin
      if rising_edge(clk100) then
         sdram_read_done <= '0';
         if (sdram_read_ena = '1') then
            req_dw          := unsigned(sdram_read_addr);
            mate_dw         := req_dw;
            mate_dw(0)      := not req_dw(0);
            sdram_read_data <= read_rom_word(req_dw);
            sdram_read_done <= '1';
            sdram_second_dword <= read_rom_word(mate_dw);
         end if;
      end if;
   end process;

   -- EWRAM 外部总线模型：同步写 + 组合读（与 bus_out_done='1' 严格同拍对齐）
   p_ewram_wr : process (clk100)
      variable idx : integer;
   begin
      if rising_edge(clk100) then
         if (bus_out_ena = '1' and bus_out_rnw = '0') then
            idx := to_integer(unsigned(bus_out_adr)) - WRAM_BASE_DW;
            if (idx >= 0 and idx < EWRAM_WORDS) then
               ewram(idx) <= bus_out_din;
            end if;
         end if;
      end if;
   end process;

   p_ewram_rd : process (bus_out_adr, ewram)
      variable idx : integer;
   begin
      idx := to_integer(unsigned(bus_out_adr)) - WRAM_BASE_DW;
      if (idx >= 0 and idx < EWRAM_WORDS) then
         bus_out_dout <= ewram(idx);
      else
         bus_out_dout <= (others => '0');
      end if;
   end process;

   -- 监测真实 DirectSound PCM 硬件输出非零采样数
   p_sound_mon : process (clk100)
   begin
      if rising_edge(clk100) then
         if (gba_on = '1') then
            if (sound_out_left /= x"0000" and sound_nz_left_cnt < 1000) then
               sound_nz_left_cnt <= sound_nz_left_cnt + 1;
            end if;
            if (sound_out_right /= x"0000" and sound_nz_right_cnt < 1000) then
               sound_nz_right_cnt <= sound_nz_right_cnt + 1;
            end if;
         end if;
      end if;
   end process;

   -- 主测试激励与断言校验
   p_main : process
      variable wait_cycles : natural := 0;
   begin
      gba_on  <= '0';
      bios_wr <= '0';
      wait until rising_edge(clk100);
      wait until rising_edge(clk100);
      -- 仅覆盖 BIOS 复位入口 word 0..1 直达 0x08000000，保留真实 gba_bios.mem (SWI/IRQ)
      bios_wraddr <= x"000";
      bios_wrdata <= x"E51FF004";
      bios_wr     <= '1';
      wait until rising_edge(clk100);
      bios_wraddr <= x"001";
      bios_wrdata <= x"08000000";
      bios_wr     <= '1';
      wait until rising_edge(clk100);
      bios_wr     <= '0';
      for i in 1 to 6 loop
         wait until rising_edge(clk100);
      end loop;
      gba_on <= '1';

      while (ewram(7) /= x"50ADCAFE" and now < TEST_TIMEOUT) loop
         wait for 100 * CLK_PERIOD;
         wait_cycles := wait_cycles + 100;
      end loop;

      report "INFO: ewram(0)[thumb+swi]=" & to_hstring(ewram(0)) &
             " ewram(1)[tm1_irq]=" & to_hstring(ewram(1)) &
             " ewram(2)[max_nest]=" & to_hstring(ewram(2)) &
             " ewram(3)[thumb_irq]=" & to_hstring(ewram(3)) &
             " ewram(4)[dma0_dma3]=" & to_hstring(ewram(4)) &
             " ewram(7)[done]=" & to_hstring(ewram(7)) &
             " snd_l_nz=" & integer'image(sound_nz_left_cnt) &
             " snd_r_nz=" & integer'image(sound_nz_right_cnt) &
             " pc=" & to_hstring(debug_cpu_pc);

      assert ewram(7) = x"50ADCAFE"
         report "FAIL: micro-ROM timeout, pc=" & to_hstring(debug_cpu_pc) severity failure;
      assert ewram(0) = x"000E02A5"
         report "FAIL: Phase 1 Thumb BX + SWI #6 Div mismatch: " & to_hstring(ewram(0)) severity failure;
      assert unsigned(ewram(1)) >= 1
         report "FAIL: Phase 2 Timer0->Timer1 cascade IRQ missing" severity failure;
      assert unsigned(ewram(2)) >= 2
         report "FAIL: Phase 2 nested IRQ depth < 2: " & to_hstring(ewram(2)) severity failure;
      assert ewram(3) = x"C0DE0001"
         report "FAIL: Phase 2 Thumb IRQ return/reg integrity failed: " & to_hstring(ewram(3)) severity failure;
      assert ewram(4) = x"D0A30010"
         report "FAIL: Phase 3 HBlank DMA0 or DMA3 check failed: " & to_hstring(ewram(4)) severity failure;
      assert sound_nz_left_cnt >= 4 and sound_nz_right_cnt >= 4
         report "FAIL: Phase 4 DirectSound FIFO A non-zero PCM count too low" severity failure;

      report "TEST_PASS";
      test_done <= true;
      finish;
   end process;

end architecture;
