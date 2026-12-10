-- 阶段4存档子系统（Flash128K/EEPROM/SRAM）与 GPU 多模式图形金标联合仿真测试台
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use std.env.all;

library work;
use work.pProc_bus_gba.all;

entity tb_gba_core_save_gpu_golden is
end entity;

architecture sim of tb_gba_core_save_gpu_golden is
   constant CLK_PERIOD   : time := 10 ns;
   constant TEST_TIMEOUT : time := 6 ms;

   constant ROM_BASE_DW   : integer := 16#0000000#;
   constant WRAM_BASE_DW  : integer := 16#0800000#;
   -- FLASH_BASE_DW 必须按 128KB (16#20000#) 对齐：gba_memorymux 扇区擦除会覆盖 addr(16 downto 0)
   constant FLASH_BASE_DW : integer := 16#0820000#;
   constant EE_BASE_DW    : integer := 16#0860000#;

   constant ROM_WORDS    : integer := 512;
   constant EWRAM_WORDS  : integer := 1280;
   constant FLASH_BYTES  : integer := 131072;
   constant EE_BYTES     : integer := 1024;

   type u32_arr_t is array (natural range <>) of std_logic_vector(31 downto 0);
   type u8_arr_t  is array (natural range <>) of std_logic_vector(7 downto 0);

   constant TEST_ROM : u32_arr_t(0 to ROM_WORDS - 1) := (
        0 => x"E59FD4C8",
        1 => x"E3A0A402",
        2 => x"E3A0B301",
        3 => x"E59A0FF0",
        4 => x"E59F14BC",
        5 => x"E1500001",
        6 => x"0A0000F2",
        7 => x"E59F44B4",
        8 => x"E59F54B4",
        9 => x"E3A0640E",
       10 => x"E3A000AA",
       11 => x"E5C40000",
       12 => x"E3A00055",
       13 => x"E5C50000",
       14 => x"E3A00090",
       15 => x"E5C40000",
       16 => x"E5D61000",
       17 => x"E5D62001",
       18 => x"E1A01401",
       19 => x"E1811002",
       20 => x"E58A1000",
       21 => x"E3A000F0",
       22 => x"E5C40000",
       23 => x"E3A000AA",
       24 => x"E5C40000",
       25 => x"E3A00055",
       26 => x"E5C50000",
       27 => x"E3A000A0",
       28 => x"E5C40000",
       29 => x"E3A0005A",
       30 => x"E5C60123",
       31 => x"E3A000AA",
       32 => x"E5C40000",
       33 => x"E3A00055",
       34 => x"E5C50000",
       35 => x"E3A00080",
       36 => x"E5C40000",
       37 => x"E3A000AA",
       38 => x"E5C40000",
       39 => x"E3A00055",
       40 => x"E5C50000",
       41 => x"E3A00030",
       42 => x"E5C60000",
       43 => x"E5D67123",
       44 => x"E3A000AA",
       45 => x"E5C40000",
       46 => x"E3A00055",
       47 => x"E5C50000",
       48 => x"E3A000A0",
       49 => x"E5C40000",
       50 => x"E3A000A5",
       51 => x"E5C60123",
       52 => x"E3A000AA",
       53 => x"E5C40000",
       54 => x"E3A00055",
       55 => x"E5C50000",
       56 => x"E3A000B0",
       57 => x"E5C40000",
       58 => x"E3A00001",
       59 => x"E5C60000",
       60 => x"E3A000AA",
       61 => x"E5C40000",
       62 => x"E3A00055",
       63 => x"E5C50000",
       64 => x"E3A000A0",
       65 => x"E5C40000",
       66 => x"E3A0005E",
       67 => x"E5C60123",
       68 => x"E5D68123",
       69 => x"E3A000AA",
       70 => x"E5C40000",
       71 => x"E3A00055",
       72 => x"E5C50000",
       73 => x"E3A000B0",
       74 => x"E5C40000",
       75 => x"E3A00000",
       76 => x"E5C60000",
       77 => x"E5D69123",
       78 => x"E1870408",
       79 => x"E1800809",
       80 => x"E58A0004",
       81 => x"E28A1C02",
       82 => x"E3A00001",
       83 => x"E0C100B2",
       84 => x"E3A00000",
       85 => x"E0C100B2",
       86 => x"E3A02005",
       87 => x"E3A03005",
       88 => x"E1A00332",
       89 => x"E2000001",
       90 => x"E0C100B2",
       91 => x"E2533001",
       92 => x"AAFFFFFA",
       93 => x"E59F2364",
       94 => x"E3A0301F",
       95 => x"E1A00332",
       96 => x"E2000001",
       97 => x"E0C100B2",
       98 => x"E2533001",
       99 => x"AAFFFFFA",
      100 => x"E59F234C",
      101 => x"E3A0301F",
      102 => x"E1A00332",
      103 => x"E2000001",
      104 => x"E0C100B2",
      105 => x"E2533001",
      106 => x"AAFFFFFA",
      107 => x"E3A00000",
      108 => x"E0C100B2",
      109 => x"E28B70D4",
      110 => x"E28A0C02",
      111 => x"E5870000",
      112 => x"E3A0040D",
      113 => x"E5870004",
      114 => x"E59F0318",
      115 => x"E5870008",
      116 => x"E1A00000",
      117 => x"E1A00000",
      118 => x"E28A1C03",
      119 => x"E3A00001",
      120 => x"E0C100B2",
      121 => x"E0C100B2",
      122 => x"E3A02005",
      123 => x"E3A03005",
      124 => x"E1A00332",
      125 => x"E2000001",
      126 => x"E0C100B2",
      127 => x"E2533001",
      128 => x"AAFFFFFA",
      129 => x"E3A00000",
      130 => x"E0C100B2",
      131 => x"E28A0C03",
      132 => x"E5870000",
      133 => x"E3A0040D",
      134 => x"E5870004",
      135 => x"E3A00126",
      136 => x"E5870008",
      137 => x"E1A00000",
      138 => x"E1A00000",
      139 => x"E3A0040D",
      140 => x"E5870000",
      141 => x"E28A0D0D",
      142 => x"E5870004",
      143 => x"E59F02A8",
      144 => x"E5870008",
      145 => x"E1A00000",
      146 => x"E1A00000",
      147 => x"E28A1FD2",
      148 => x"E3A02000",
      149 => x"E3A03020",
      150 => x"E0D100B2",
      151 => x"E2000001",
      152 => x"E1802082",
      153 => x"E2533001",
      154 => x"1AFFFFFA",
      155 => x"E58A2008",
      156 => x"E3A02000",
      157 => x"E3A03020",
      158 => x"E0D100B2",
      159 => x"E2000001",
      160 => x"E1802082",
      161 => x"E2533001",
      162 => x"1AFFFFFA",
      163 => x"E58A200C",
      164 => x"E3A01405",
      165 => x"E3A0001F",
      166 => x"E1C100B0",
      167 => x"E3A00D0F",
      168 => x"E1C100B2",
      169 => x"E3A00B1E",
      170 => x"E1C100B4",
      171 => x"E59F123C",
      172 => x"E59F023C",
      173 => x"E1C100B0",
      174 => x"E59F1238",
      175 => x"E59F0238",
      176 => x"E3A03008",
      177 => x"E4810004",
      178 => x"E2533001",
      179 => x"1AFFFFFC",
      180 => x"E59F0228",
      181 => x"E3A03008",
      182 => x"E4810004",
      183 => x"E2533001",
      184 => x"1AFFFFFC",
      185 => x"E59F1218",
      186 => x"E59F020C",
      187 => x"E3A03008",
      188 => x"E4810004",
      189 => x"E2533001",
      190 => x"1AFFFFFC",
      191 => x"E59F1204",
      192 => x"E59F0204",
      193 => x"E3A03C01",
      194 => x"E4810004",
      195 => x"E2533001",
      196 => x"1AFFFFFC",
      197 => x"E59F11EC",
      198 => x"E2811D09",
      199 => x"E3A00000",
      200 => x"E1C100B2",
      201 => x"E59F11E4",
      202 => x"E59F01E4",
      203 => x"E3A03C01",
      204 => x"E4810004",
      205 => x"E2533001",
      206 => x"1AFFFFFC",
      207 => x"E3A01407",
      208 => x"E3A00C02",
      209 => x"E3A03080",
      210 => x"E0C100B8",
      211 => x"E2533001",
      212 => x"1AFFFFFC",
      213 => x"E3A01407",
      214 => x"E3A00054",
      215 => x"E1C100B0",
      216 => x"E3A0003C",
      217 => x"E1C100B2",
      218 => x"E3A00001",
      219 => x"E1C100B4",
      220 => x"E3A00A01",
      221 => x"E1CB00B8",
      222 => x"E59F0198",
      223 => x"E1CB00BA",
      224 => x"E3A00004",
      225 => x"E1CB01B0",
      226 => x"E3A00008",
      227 => x"E1CB01B2",
      228 => x"E59F0184",
      229 => x"E1CB04B0",
      230 => x"E59F0180",
      231 => x"E1CB04B4",
      232 => x"E3A0003F",
      233 => x"E1CB04B8",
      234 => x"E3A0001D",
      235 => x"E1CB04BA",
      236 => x"E59F016C",
      237 => x"E1CB05B0",
      238 => x"E59F0168",
      239 => x"E1CB05B2",
      240 => x"E3A00DCD",
      241 => x"E1CB00B0",
      242 => x"E1DB00B6",
      243 => x"E350006E",
      244 => x"BAFFFFFC",
      245 => x"E59F00F8",
      246 => x"E58A0FF0",
      247 => x"E59F0148",
      248 => x"E58A0FF4",
      249 => x"EAFFFFFE",
      250 => x"E3A0640E",
      251 => x"E3A00037",
      252 => x"E5C60010",
      253 => x"E3A000A9",
      254 => x"E5C60011",
      255 => x"E5D61010",
      256 => x"E5D62011",
      257 => x"E59F4124",
      258 => x"E5D43000",
      259 => x"E1810402",
      260 => x"E1800803",
      261 => x"E58A0010",
      262 => x"E3A01405",
      263 => x"E3A0001F",
      264 => x"E1C100B0",
      265 => x"E3A00E3E",
      266 => x"E1C100B8",
      267 => x"E3A00B1F",
      268 => x"E1C100BA",
      269 => x"E59F10F8",
      270 => x"E59F00F8",
      271 => x"E3A03010",
      272 => x"E4810004",
      273 => x"E2533001",
      274 => x"1AFFFFFC",
      275 => x"E59F00E8",
      276 => x"E3A03010",
      277 => x"E4810004",
      278 => x"E2533001",
      279 => x"1AFFFFFC",
      280 => x"E59F10A0",
      281 => x"E59F00D4",
      282 => x"E1C100B0",
      283 => x"E3A00A01",
      284 => x"E1CB00BC",
      285 => x"E3A00000",
      286 => x"E1CB02B0",
      287 => x"E3A00CFF",
      288 => x"E1CB02B2",
      289 => x"E3A00C01",
      290 => x"E1CB02B4",
      291 => x"E3A00000",
      292 => x"E1CB02B6",
      293 => x"E59F00A8",
      294 => x"E1CB00B0",
      295 => x"E1DB00B6",
      296 => x"E3500014",
      297 => x"BAFFFFFC",
      298 => x"E3A00C0F",
      299 => x"E58B0028",
      300 => x"E3A00000",
      301 => x"E58B002C",
      302 => x"E1DB00B6",
      303 => x"E3500040",
      304 => x"BAFFFFFC",
      305 => x"E59F007C",
      306 => x"E58A0FF4",
      307 => x"EAFFFFFE",
      308 => x"03007F00",
      309 => x"45504F32",
      310 => x"0E005555",
      311 => x"0E002AAA",
      312 => x"A55A1234",
      313 => x"DEADBEEF",
      314 => x"80000049",
      315 => x"80000044",
      316 => x"05000202",
      317 => x"00007FFF",
      318 => x"06000020",
      319 => x"11111111",
      320 => x"22222222",
      321 => x"06010020",
      322 => x"06008000",
      323 => x"00010001",
      324 => x"06008800",
      325 => x"00020002",
      326 => x"00001101",
      327 => x"00002878",
      328 => x"00004C78",
      329 => x"00000241",
      330 => x"00000808",
      331 => x"50415331",
      332 => x"0E010010",
      333 => x"06000040",
      334 => x"04040404",
      335 => x"05050505",
      336 => x"00000201",
      337 => x"00000402",
      338 => x"50AD5A4E",
      others => (others => '0')
   );

   function read_rom_word(dw_addr : unsigned(24 downto 0)) return std_logic_vector is
      variable rel : integer;
   begin
      rel := to_integer(dw_addr) - ROM_BASE_DW;
      if (rel >= 0 and rel < ROM_WORDS) then
         return TEST_ROM(rel);
      else
         return x"00000000";
      end if;
   end function;

   signal clk100             : std_logic := '0';
   signal gba_on             : std_logic := '0';
   signal gba_flash_1m       : std_logic := '1';
   signal bios_wraddr        : std_logic_vector(11 downto 0) := (others => '0');
   signal bios_wrdata        : std_logic_vector(31 downto 0) := (others => '0');
   signal bios_wr            : std_logic := '0';

   signal sdram_read_ena     : std_logic := '0';
   signal sdram_read_done    : std_logic := '0';
   signal sdram_read_addr    : std_logic_vector(24 downto 0) := (others => '0');
   signal sdram_read_data    : std_logic_vector(31 downto 0) := (others => '0');
   signal sdram_second_dword : std_logic_vector(31 downto 0) := (others => '0');

   signal bus_out_din        : std_logic_vector(31 downto 0) := (others => '0');
   signal bus_out_dout       : std_logic_vector(31 downto 0) := (others => '0');
   signal bus_out_adr        : std_logic_vector(25 downto 0) := (others => '0');
   signal bus_out_rnw        : std_logic := '1';
   signal bus_out_ena        : std_logic := '0';

   signal pixel_out_x        : integer range 0 to 239 := 0;
   signal pixel_out_y        : integer range 0 to 159 := 0;
   signal pixel_out_addr     : integer range 0 to 38399 := 0;
   signal pixel_out_data     : std_logic_vector(17 downto 0) := (others => '0');
   signal pixel_out_we       : std_logic := '0';

   signal debug_cpu_pc       : std_logic_vector(31 downto 0) := (others => '0');

   signal ewram              : u32_arr_t(0 to EWRAM_WORDS - 1) := (others => (others => '0'));
   signal flash_mem          : u8_arr_t(0 to FLASH_BYTES - 1)  := (others => x"FF");
   signal ee_mem             : u8_arr_t(0 to EE_BYTES - 1)     := (others => x"FF");

   -- 存档事件 sticky 监视与关键探针区域捕获（适配加速模式下隔行输出）
   signal px_epoch           : integer range 1 to 2 := 1;
   signal save_eeprom        : std_logic := '0';
   signal save_sram          : std_logic := '0';
   signal save_flash         : std_logic := '0';
   signal seen_save_eeprom   : std_logic := '0';
   signal seen_save_sram     : std_logic := '0';
   signal seen_save_flash    : std_logic := '0';
   signal e1_seen_a          : std_logic := '0';
   signal e1_seen_b          : std_logic := '0';
   signal e1_seen_c          : std_logic := '0';
   signal e1_seen_d          : std_logic := '0';
   signal e1_probe_a         : std_logic_vector(17 downto 0) := (others => '0');
   signal e1_probe_b         : std_logic_vector(17 downto 0) := (others => '0');
   signal e1_probe_c         : std_logic_vector(17 downto 0) := (others => '0');
   signal e1_probe_d         : std_logic_vector(17 downto 0) := (others => '0');
   signal e2_seen_b          : std_logic := '0';
   signal e2_seen_g          : std_logic := '0';
   signal e2_seen_r          : std_logic := '0';
   signal e2_probe_b         : std_logic_vector(17 downto 0) := (others => '0');
   signal e2_probe_g         : std_logic_vector(17 downto 0) := (others => '0');
   signal e2_probe_r         : std_logic_vector(17 downto 0) := (others => '0');

   signal test_done          : boolean := false;
begin
   clk100 <= not clk100 after CLK_PERIOD / 2 when not test_done else '0';

   dut_gba : entity work.gba_top
      generic map (
         Softmap_GBA_Gamerom_ADDR => ROM_BASE_DW,
         Softmap_GBA_WRam_ADDR    => WRAM_BASE_DW,
         Softmap_GBA_FLASH_ADDR   => FLASH_BASE_DW,
         Softmap_GBA_EEPROM_ADDR  => EE_BASE_DW,
         Softmap_SaveState_ADDR   => 16#0C00000#,
         Softmap_Rewind_ADDR      => 16#1000000#,
         is_simu                  => '1',
         turbosound               => '0'
      )
      port map (
         clk100                => clk100,
         GBA_on                => gba_on,
         GBA_lockspeed         => '0',
         GBA_cputurbo          => '0',
         GBA_flash_1m          => gba_flash_1m,
         CyclePrecalc          => x"0064",
         Underclock            => "00",
         MaxPakAddr            => "1111111111111111111111111",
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
         save_eeprom           => save_eeprom,
         save_sram             => save_sram,
         save_flash            => save_flash,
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
         debug_cpu_mixed       => open,
         debug_cpu_r0          => open,
         debug_cpu_r1          => open,
         debug_cpu_r2          => open,
         debug_cpu_r4          => open,
         debug_cpu_cpuset      => open,
         debug_irq             => open,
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
         debug_mem             => open,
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

   p_ext_bus_wr : process (clk100)
      variable adr : integer;
   begin
      if rising_edge(clk100) then
         if (bus_out_ena = '1' and bus_out_rnw = '0') then
            adr := to_integer(unsigned(bus_out_adr));
            if (adr >= WRAM_BASE_DW and adr < WRAM_BASE_DW + EWRAM_WORDS) then
               ewram(adr - WRAM_BASE_DW) <= bus_out_din;
            elsif (adr >= FLASH_BASE_DW and adr < FLASH_BASE_DW + FLASH_BYTES) then
               flash_mem(adr - FLASH_BASE_DW) <= bus_out_din(7 downto 0);
            elsif (adr >= EE_BASE_DW and adr < EE_BASE_DW + EE_BYTES) then
               ee_mem(adr - EE_BASE_DW) <= bus_out_din(7 downto 0);
            end if;
         end if;
      end if;
   end process;

   p_ext_bus_rd : process (bus_out_adr, ewram, flash_mem, ee_mem)
      variable adr : integer;
   begin
      adr := to_integer(unsigned(bus_out_adr));
      if (adr >= WRAM_BASE_DW and adr < WRAM_BASE_DW + EWRAM_WORDS) then
         bus_out_dout <= ewram(adr - WRAM_BASE_DW);
      elsif (adr >= FLASH_BASE_DW and adr < FLASH_BASE_DW + FLASH_BYTES) then
         bus_out_dout <= x"000000" & flash_mem(adr - FLASH_BASE_DW);
      elsif (adr >= EE_BASE_DW and adr < EE_BASE_DW + EE_BYTES) then
         bus_out_dout <= x"000000" & ee_mem(adr - EE_BASE_DW);
      else
         bus_out_dout <= (others => '0');
      end if;
   end process;

   -- 像素采样与存档事件监视器
   p_px_mon : process (clk100)
   begin
      if rising_edge(clk100) then
         if (save_flash = '1') then seen_save_flash <= '1'; end if;
         if (save_eeprom = '1') then seen_save_eeprom <= '1'; end if;
         if (save_sram = '1') then seen_save_sram <= '1'; end if;
         if (pixel_out_we = '1') then
            if (px_epoch = 1) then
               -- y=65..70: BG0 滚动透明洞 [4..11] vs 实体块 [20], 且 y<76 在 WIN0 外
               if (pixel_out_x = 6 and pixel_out_y >= 65 and pixel_out_y <= 70) then
                  e1_seen_a  <= '1';
                  e1_probe_a <= pixel_out_data;
               end if;
               if (pixel_out_x = 20 and pixel_out_y >= 65 and pixel_out_y <= 70) then
                  e1_seen_b  <= '1';
                  e1_probe_b <= pixel_out_data;
               end if;
               -- y=94..102: 在 WIN0 [76..120) 内、OBJ [84..92) 外，验证 Alpha 混色
               if (pixel_out_x = 50 and pixel_out_y >= 94 and pixel_out_y <= 102) then
                  e1_seen_c  <= '1';
                  e1_probe_c <= pixel_out_data;
               end if;
               -- y=85..90: 在 OBJ0 [60..68, 84..92) 内，验证 OBJ 覆盖优先级
               if (pixel_out_x = 64 and pixel_out_y >= 85 and pixel_out_y <= 90) then
                  e1_seen_d  <= '1';
                  e1_probe_d <= pixel_out_data;
               end if;
            else
               -- Epoch 2 Mode2 仿射映射: y=21 时 u=15; y=22..26 -> u in [10..14] (Tile2 Blue)
               if (pixel_out_x = 0 and pixel_out_y >= 22 and pixel_out_y <= 26) then
                  e2_seen_b  <= '1';
                  e2_probe_b <= pixel_out_data;
               end if;
               -- y=30..34 -> u in [2..6] (Tile1 Green)
               if (pixel_out_x = 0 and pixel_out_y >= 30 and pixel_out_y <= 34) then
                  e2_seen_g  <= '1';
                  e2_probe_g <= pixel_out_data;
               end if;
               -- y=48..56 -> u < 0 越界回退 Backdrop Red
               if (pixel_out_x = 100 and pixel_out_y >= 48 and pixel_out_y <= 56) then
                  e2_seen_r  <= '1';
                  e2_probe_r <= pixel_out_data;
               end if;
            end if;
         end if;
      end if;
   end process;

   p_main : process
   begin
      -- 启动 Epoch 1（Flash 128K + EEPROM + GPU Mode0）
      gba_flash_1m <= '1';
      px_epoch     <= 1;
      gba_on       <= '0';
      bios_wr      <= '0';
      wait until rising_edge(clk100);
      wait until rising_edge(clk100);
      bios_wraddr <= x"000";
      bios_wrdata <= x"E51FF004";
      bios_wr     <= '1';
      wait until rising_edge(clk100);
      bios_wraddr <= x"001";
      bios_wrdata <= x"08000000";
      bios_wr     <= '1';
      wait until rising_edge(clk100);
      bios_wr <= '0';
      for i in 1 to 6 loop
         wait until rising_edge(clk100);
      end loop;
      gba_on <= '1';

      while (ewram(1021) /= x"50415331" and now < TEST_TIMEOUT) loop
         wait for 200 * CLK_PERIOD;
      end loop;

      report "EPOCH1_INFO: id=" & to_hstring(ewram(0)) &
             " flash=" & to_hstring(ewram(1)) &
             " ee_hi=" & to_hstring(ewram(2)) &
             " ee_lo=" & to_hstring(ewram(3)) &
             " seen=" & std_logic'image(e1_seen_a) & std_logic'image(e1_seen_b) &
                        std_logic'image(e1_seen_c) & std_logic'image(e1_seen_d) &
             " pA=" & to_hstring(e1_probe_a) &
             " pB=" & to_hstring(e1_probe_b) &
             " pC=" & to_hstring(e1_probe_c) &
             " pD=" & to_hstring(e1_probe_d) &
             " pc=" & to_hstring(debug_cpu_pc);

      assert ewram(1021) = x"50415331"
         report "FAIL: Epoch 1 timeout, pc=" & to_hstring(debug_cpu_pc) severity failure;
      assert ewram(0) = x"00006213"
         report "FAIL: Flash128K AUTOSELECT ID mismatch: " & to_hstring(ewram(0)) severity failure;
      assert ewram(1) = x"00A55EFF"
         report "FAIL: Flash128K erase/program/bank mismatch: " & to_hstring(ewram(1)) severity failure;
      assert flash_mem(16#00123#) = x"A5" and flash_mem(16#10123#) = x"5E" and flash_mem(16#00124#) = x"FF"
         report "FAIL: Flash backing RAM mismatch" severity failure;
      assert ewram(2) = x"A55A1234" and ewram(3) = x"DEADBEEF"
         report "FAIL: EEPROM 64-bit readback mismatch" severity failure;
      assert ee_mem(16#28#) = x"A5" and ee_mem(16#2F#) = x"EF"
         report "FAIL: EEPROM backing RAM bytes mismatch" severity failure;
      assert seen_save_flash = '1' and seen_save_eeprom = '1'
         report "FAIL: save_flash/save_eeprom strobe never asserted" severity failure;
      assert e1_seen_a = '1' and e1_seen_b = '1' and e1_seen_c = '1' and e1_seen_d = '1'
         report "FAIL: Epoch 1 probe line never sampled" severity failure;
      assert e1_probe_a = "111111000000000000"
         report "FAIL: E1 ProbeA (WINOUT/BG0HOFS Backdrop) mismatch: " & to_hstring(e1_probe_a) severity failure;
      assert e1_probe_b = "000000111101000000"
         report "FAIL: E1 ProbeB (BG0 outside WIN0) mismatch: " & to_hstring(e1_probe_b) severity failure;
      assert e1_probe_c = "000000011110011110"
         report "FAIL: E1 ProbeC (WIN0 Alpha Blend) mismatch: " & to_hstring(e1_probe_c) severity failure;
      assert e1_probe_d = "111111111111111111"
         report "FAIL: E1 ProbeD (OBJ Sprite) mismatch: " & to_hstring(e1_probe_d) severity failure;

      -- 软复位切换至 Epoch 2 (SRAM + GPU Mode2 Affine)
      gba_on       <= '0';
      gba_flash_1m <= '0';
      px_epoch     <= 2;
      wait until rising_edge(clk100);
      wait until rising_edge(clk100);
      bios_wraddr <= x"000";
      bios_wrdata <= x"E51FF004";
      bios_wr     <= '1';
      wait until rising_edge(clk100);
      bios_wraddr <= x"001";
      bios_wrdata <= x"08000000";
      bios_wr     <= '1';
      wait until rising_edge(clk100);
      bios_wr <= '0';
      for i in 1 to 10 loop
         wait until rising_edge(clk100);
      end loop;
      gba_on <= '1';

      while (ewram(1021) /= x"50AD5A4E" and now < TEST_TIMEOUT) loop
         wait for 200 * CLK_PERIOD;
      end loop;

      report "EPOCH2_INFO: sram=" & to_hstring(ewram(4)) &
             " seen=" & std_logic'image(e2_seen_b) & std_logic'image(e2_seen_g) & std_logic'image(e2_seen_r) &
             " aff_B=" & to_hstring(e2_probe_b) &
             " aff_G=" & to_hstring(e2_probe_g) &
             " aff_R=" & to_hstring(e2_probe_r) &
             " pc=" & to_hstring(debug_cpu_pc);

      assert ewram(1021) = x"50AD5A4E"
         report "FAIL: Epoch 2 timeout, pc=" & to_hstring(debug_cpu_pc) severity failure;
      assert ewram(4) = x"0037A937"
         report "FAIL: SRAM byte + 64K mirror mismatch: " & to_hstring(ewram(4)) severity failure;
      assert seen_save_sram = '1'
         report "FAIL: save_sram strobe never asserted" severity failure;
      assert e2_seen_b = '1' and e2_seen_g = '1' and e2_seen_r = '1'
         report "FAIL: Epoch 2 probe line never sampled" severity failure;
      assert e2_probe_b = "000000000000111111"
         report "FAIL: E2 Affine Blue probe mismatch: " & to_hstring(e2_probe_b) severity failure;
      assert e2_probe_g = "000000111111000000"
         report "FAIL: E2 Affine Green probe mismatch: " & to_hstring(e2_probe_g) severity failure;
      assert e2_probe_r = "111111000000000000"
         report "FAIL: E2 Affine OOB Backdrop probe mismatch: " & to_hstring(e2_probe_r) severity failure;

      report "TEST_PASS";
      test_done <= true;
      finish;
   end process;
end architecture;
