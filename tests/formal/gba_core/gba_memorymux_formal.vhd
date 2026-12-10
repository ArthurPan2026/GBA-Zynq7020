--------------------------------------------------------------------------------
-- @file gba_memorymux_formal.vhd
-- @brief gba_memorymux.vhd（地址译码、BIOS_IF 0x03007FF8 隔离、GPIO 路由与写保护）形式化证明
-- @targets src/rtl/gba-core/rtl/gba_memorymux.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity gba_memorymux_formal is
   port
   (
      clk100        : in  std_logic;
      reset         : in  std_logic;
      gb_on         : in  std_logic;
      ss_ena_in      : in  std_logic;
      ss_din_in      : in  std_logic_vector(31 downto 0);
      gb_done_in     : in  std_logic;
      gb_dout_in     : in  std_logic_vector(31 downto 0);
      mem_bus_Adr   : in  std_logic_vector(31 downto 0);
      mem_bus_rnw   : in  std_logic;
      mem_bus_ena   : in  std_logic;
      mem_bus_acc   : in  std_logic_vector(1 downto 0);
      mem_bus_dout  : in  std_logic_vector(31 downto 0);
      PC_in_BIOS    : in  std_logic;
      specialmodule : in  std_logic;
      flash_1m      : in  std_logic;
      bus_out_Din   : in  std_logic_vector(31 downto 0);
      bus_out_done  : in  std_logic;
      GPIO_Din      : in  std_logic_vector(3 downto 0);
      GPIO_done     : in  std_logic;
      mem_bus_done_o : out std_logic;
      GPIO_rd_o      : out std_logic;
      GPIO_wr_o      : out std_logic
   );
end entity;

architecture rtl of gba_memorymux_formal is

   signal savestate_bus : proc_bus_gb_type;
   signal gb_bus_out    : proc_bus_gb_type;
   signal init_done     : std_logic := '0';
   signal rst_prev      : std_logic := '1';

   signal clear_busy    : std_logic;
   signal mem_din       : std_logic_vector(31 downto 0);
   signal mem_done      : std_logic;
   signal mem_unread    : std_logic;
   signal bus_out_ena   : std_logic;
   signal bus_out_rnw   : std_logic;
   signal bus_out_adr   : std_logic_vector(25 downto 0);
   signal bus_out_dout  : std_logic_vector(31 downto 0);

   signal vram_lo_we    : std_logic;
   signal vram_hi_we    : std_logic;
   signal oam_we        : std_logic_vector(3 downto 0);
   signal pal_bg_we     : std_logic_vector(3 downto 0);
   signal pal_oam_we    : std_logic_vector(3 downto 0);

   signal gpio_rd       : std_logic;
   signal gpio_wr       : std_logic;
   signal gpio_adr      : std_logic_vector(1 downto 0);
   signal gpio_dout     : std_logic_vector(3 downto 0);
   signal save_eeprom   : std_logic;
   signal save_sram     : std_logic;
   signal save_flash    : std_logic;

   -- 追踪对 0x03007FF8 (BIOS_IF) 低字节 (bit7..0: VBlank/HBlank/VCount/Timer0..3/Serial) 的期望值镜像与事件覆盖
   signal bios_if_mir      : std_logic_vector(7 downto 0) := (others => '0');
   signal req_pending      : std_logic := '0';
   signal req_adr_hold     : std_logic_vector(31 downto 0) := (others => '0');
   signal req_rnw_hold     : std_logic := '1';
   signal req_acc_hold     : std_logic_vector(1 downto 0) := "10";
   signal req_dout_hold    : std_logic_vector(31 downto 0) := (others => '0');

   signal cov_bios_if_rd   : std_logic := '0';
   signal cov_gpio_rd      : std_logic := '0';
   signal cov_openbus_done : std_logic := '0';

begin

   savestate_bus.ena  <= ss_ena_in;
   savestate_bus.rst  <= reset;
   savestate_bus.Adr  <= (others => '0');
   savestate_bus.Din  <= ss_din_in;
   savestate_bus.rnw  <= '1';
   savestate_bus.acc  <= "10";
   savestate_bus.bEna <= "1111";
   savestate_bus.done <= ss_ena_in;
   savestate_bus.Dout <= ss_din_in;

   -- gb_bus_out 对 gba_memorymux 而言是主端口（输出 Adr/Din/rnw/ena/acc/bEna/rst，输入 Dout/done）
   -- 因此测试包装仅驱动 done/Dout 输入位，避免与 DUT 内部输出驱动冲突
   gb_bus_out.Dout <= gb_dout_in;
   gb_bus_out.done <= gb_done_in;

   dut : entity work.gba_memorymux
   generic map
   (
      is_simu                  => '1',
      Softmap_GBA_Gamerom_ADDR => 0,
      Softmap_GBA_WRam_ADDR    => 16#02000000#,
      Softmap_GBA_FLASH_ADDR   => 16#03000000#,
      Softmap_GBA_EEPROM_ADDR  => 16#03100000#
   )
   port map
   (
      clk100                     => clk100,
      gb_on                      => gb_on,
      reset                      => reset,
      video_mem_clear_blocked    => '1', -- 在独立译码证明中屏蔽 16384 拍清零周期，并配合 bus_active='1' 直通译码路径
      video_mem_clear_bus_active => '1',
      video_mem_clear_busy       => clear_busy,
      savestate_bus              => savestate_bus,
      sdram_read_ena             => open,
      sdram_read_done            => '0',
      sdram_read_addr            => open,
      sdram_read_data            => (others => '0'),
      sdram_second_dword         => (others => '0'),
      bus_out_Din                => bus_out_dout,
      bus_out_Dout               => bus_out_Din,
      bus_out_Adr                => bus_out_adr,
      bus_out_rnw                => bus_out_rnw,
      bus_out_ena                => bus_out_ena,
      bus_out_done               => bus_out_done,
      gb_bus_out                 => gb_bus_out,
      bios_wraddr                => (others => '0'),
      bios_wrdata                => (others => '0'),
      bios_wr                    => '0',
      mem_bus_Adr                => mem_bus_Adr,
      mem_bus_rnw                => mem_bus_rnw,
      mem_bus_ena                => mem_bus_ena,
      mem_bus_acc                => mem_bus_acc,
      mem_bus_dout               => mem_bus_dout,
      mem_bus_din                => mem_din,
      mem_bus_done               => mem_done,
      mem_bus_unread             => mem_unread,
      bus_lowbits                => "00",
      dma_soon                   => '0',
      settle                     => open,
      save_eeprom                => save_eeprom,
      save_sram                  => save_sram,
      save_flash                 => save_flash,
      new_cycles                 => to_unsigned(4, 8),
      new_cycles_valid           => '1',
      PC_in_BIOS                 => PC_in_BIOS,
      lastread                   => x"CAFEBABE",
      lastread_dma               => x"DEADBEEF",
      last_access_dma            => '0',
      dma_eepromcount            => to_unsigned(0, 17),
      flash_1m                   => flash_1m,
      MaxPakAddr                 => std_logic_vector(to_unsigned(16#01FFFFFF#, 25)),
      SramFlashEnable            => '1',
      memory_remap               => '0',
      bitmapdrawmode             => '0',
      VRAM_Lo_addr               => open,
      VRAM_Lo_datain             => open,
      VRAM_Lo_dataout            => x"00000000",
      VRAM_Lo_we                 => vram_lo_we,
      VRAM_Lo_be                 => open,
      VRAM_Hi_addr               => open,
      VRAM_Hi_datain             => open,
      VRAM_Hi_dataout            => x"00000000",
      VRAM_Hi_we                 => vram_hi_we,
      VRAM_Hi_be                 => open,
      vram_blocked               => '0',
      vram_cycle                 => open,
      OAMRAM_PROC_addr           => open,
      OAMRAM_PROC_datain         => open,
      OAMRAM_PROC_dataout        => x"00000000",
      OAMRAM_PROC_we             => oam_we,
      PALETTE_BG_addr            => open,
      PALETTE_BG_datain          => open,
      PALETTE_BG_dataout         => x"00000000",
      PALETTE_BG_we              => pal_bg_we,
      PALETTE_OAM_addr           => open,
      PALETTE_OAM_datain         => open,
      PALETTE_OAM_dataout        => x"00000000",
      PALETTE_OAM_we             => pal_oam_we,
      specialmodule              => specialmodule,
      GPIO_readEna               => gpio_rd,
      GPIO_done                  => GPIO_done,
      GPIO_Din                   => GPIO_Din,
      GPIO_Dout                  => gpio_dout,
      GPIO_writeEna              => gpio_wr,
      GPIO_addr                  => gpio_adr,
      tilt                       => '0',
      AnalogTiltX                => (others => '0'),
      AnalogTiltY                => (others => '0'),
      debug_mem                  => open,
      debug_vram_regs0           => open,
      debug_vram_regs1           => open,
      debug_vram_regs2           => open,
      debug_vram_regs3           => open,
      debug_vram_regs4           => open,
      debug_vram_hits            => open,
      debug_vram_ring0           => open,
      debug_vram_ring1           => open,
      debug_vram_ring2           => open,
      debug_vram_ring3           => open,
      debug_vram_dist0           => open,
      debug_vram_dist1           => open
   );

   mem_bus_done_o <= mem_done;
   GPIO_rd_o      <= gpio_rd;
   GPIO_wr_o      <= gpio_wr;

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done <= '1';
         rst_prev  <= reset;
         if (reset = '1') then
            req_pending      <= '0';
            cov_bios_if_rd   <= '0';
            cov_gpio_rd      <= '0';
            cov_openbus_done <= '0';
         else
            if (req_pending = '0' and mem_bus_ena = '1') then
               req_pending   <= '1';
               req_adr_hold  <= mem_bus_Adr;
               req_rnw_hold  <= mem_bus_rnw;
               req_acc_hold  <= mem_bus_acc;
               req_dout_hold <= mem_bus_dout;
               if (mem_bus_rnw = '0' and mem_bus_acc = "10" and mem_bus_Adr(27 downto 24) = x"3" and mem_bus_Adr(14 downto 2) = "1111111111110") then
                  bios_if_mir <= mem_bus_dout(7 downto 0);
               end if;
            elsif (req_pending = '1' and mem_done = '1') then
               req_pending <= '0';
               if (req_rnw_hold = '1' and req_acc_hold = "10" and req_adr_hold(27 downto 24) = x"3" and req_adr_hold(14 downto 2) = "1111111111110" and mem_din = x"00000001") then
                  cov_bios_if_rd <= '1';
               end if;
               if (req_adr_hold(27 downto 24) = x"1") then
                  cov_openbus_done <= '1';
               end if;
            end if;
            if (gpio_rd = '1') then
               cov_gpio_rd <= '1';
            end if;
         end if;
      end if;
   end process;

   default clock is rising_edge(clk100);

   -- 约束总线请求握手与外设应答：聚焦 IWRAM 0x03007FF8、Open-bus 0x01xx、GPIO 0x080000C4..C8 及 ROM
   assume always (ss_ena_in = '0' and ss_din_in = x"00000000");
   assume always (gb_done_in = '1' and gb_dout_in = x"12345678");
   assume always (init_done = '0' -> reset = '1');
   assume always (gb_on = not reset);
   assume always (init_done = '1' and prev(init_done) = '1' and prev(rst_prev) = '0' and prev(reset) = '1' -> reset = '1');
   assume always (reset = '1' -> mem_bus_ena = '0');
   assume always (req_pending = '1' or prev(mem_done) = '1' -> mem_bus_ena = '0');
   assume always (req_pending = '1' and mem_done = '0' -> mem_bus_Adr = req_adr_hold and mem_bus_rnw = req_rnw_hold and mem_bus_acc = req_acc_hold and mem_bus_dout = req_dout_hold);
   assume always (mem_bus_ena = '1' -> mem_bus_Adr(31 downto 28) = x"0" and (mem_bus_Adr(27 downto 24) = x"3" or mem_bus_Adr(27 downto 24) = x"1" or mem_bus_Adr(27 downto 24) = x"8"));
   assume always (mem_bus_ena = '1' and mem_bus_Adr(27 downto 24) = x"3" -> mem_bus_acc = "10" and mem_bus_Adr(1 downto 0) = "00");
   assume always (GPIO_done = prev(gpio_rd));
   assume always (bus_out_done = prev(bus_out_ena));

   -- [安全性质 1] 读操作绝不置起任何 VRAM / OAM / PALETTE / GPIO 写使能
   assert always (init_done = '1' and reset = '0' and req_pending = '1' and req_rnw_hold = '1' ->
      vram_lo_we = '0' and vram_hi_we = '0' and oam_we = "0000" and pal_bg_we = "0000" and pal_oam_we = "0000" and gpio_wr = '0');

   -- [安全性质 2] 0x03007FF8 (BIOS_IF) 完整读写隔离：不因 PC_in_BIOS 变化丢失数据，低字节读回值严格等于最近写入值
   assert always (
      init_done = '1' and reset = '0' and req_pending = '1' and mem_done = '1' and
      req_rnw_hold = '1' and req_acc_hold = "10" and
      req_adr_hold(27 downto 24) = x"3" and req_adr_hold(14 downto 2) = "1111111111110" ->
      mem_din(7 downto 0) = bios_if_mir
   );

   -- [安全性质 3] GPIO 写保护与地址限定：仅当 specialmodule='1' 且访问 0x080000C4/C6/C8 时才允许置起 GPIO_readEna / GPIO_writeEna
   assert always (init_done = '1' and reset = '0' and (gpio_rd = '1' or gpio_wr = '1') ->
      prev(specialmodule) = '1' and prev(mem_bus_Adr(27 downto 4)) = x"80000C");

   -- [安全性质 4] Open-bus (0x01xxxxxx) 读访问绝不污染外设或 VRAM/OAM/PALETTE 写使能
   assert always (init_done = '1' and reset = '0' and req_pending = '1' and req_adr_hold(27 downto 24) = x"1" ->
      vram_lo_we = '0' and vram_hi_we = '0' and oam_we = "0000" and pal_bg_we = "0000" and pal_oam_we = "0000" and gpio_rd = '0' and gpio_wr = '0');

   -- [可达覆盖] Witness 1: IWRAM 0x03007FF8 写入 0x00000001 并读回；Witness 2: GPIO 0x080000C4 读路由；Witness 3: Open-bus 完成
   cover {cov_bios_if_rd = '1'};
   cover {cov_gpio_rd = '1'};
   cover {cov_openbus_done = '1'};

end architecture;
