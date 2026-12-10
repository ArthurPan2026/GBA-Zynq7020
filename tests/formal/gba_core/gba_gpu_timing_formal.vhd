--------------------------------------------------------------------------------
-- @file gba_gpu_timing_formal.vhd
-- @brief gba_gpu_timing.vhd（PPU 行/场扫描时序与 DISPSTAT 中断生成）形式化验证
-- @targets src/rtl/gba-core/rtl/gba_gpu_timing.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity gba_gpu_timing_formal is
   port
   (
      clk100           : in  std_logic;
      gb_on            : in  std_logic;
      reset            : in  std_logic;
      lockspeed        : in  std_logic;
      vram_block_mode  : in  std_logic;
      new_cycles       : in  unsigned(7 downto 0);
      new_cycles_valid : in  std_logic;
      gb_wr_ena        : in  std_logic;
      gb_wr_adr        : in  std_logic_vector(27 downto 0);
      gb_wr_din        : in  std_logic_vector(31 downto 0);
      ss_ena_in        : in  std_logic;
      ss_din_in        : in  std_logic_vector(31 downto 0);
      IRP_HBlank_o     : out std_logic;
      IRP_VBlank_o     : out std_logic;
      IRP_LCDStat_o    : out std_logic;
      drawline_o       : out std_logic;
      linecounter_o    : out unsigned(7 downto 0)
   );
end entity;

architecture rtl of gba_gpu_timing_formal is

   signal savestate_bus : proc_bus_gb_type;
   signal gb_bus        : proc_bus_gb_type;
   signal init_done     : std_logic := '0';
   signal rst_prev      : std_logic := '1';
   signal irp_hb        : std_logic;
   signal irp_vb        : std_logic;
   signal irp_stat      : std_logic;
   signal drawline      : std_logic;
   signal vblank_trig   : std_logic;
   signal hblank_trig   : std_logic;
   signal linecounter   : unsigned(7 downto 0);
   signal dispstat_dbg  : std_logic_vector(31 downto 0);

   alias stat_vblank_flag : std_logic is dispstat_dbg(0);
   alias stat_hblank_flag : std_logic is dispstat_dbg(1);
   alias stat_vcount_flag : std_logic is dispstat_dbg(2);
   alias stat_vb_irq_en   : std_logic is dispstat_dbg(3);
   alias stat_hb_irq_en   : std_logic is dispstat_dbg(4);
   alias stat_vc_irq_en   : std_logic is dispstat_dbg(5);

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

   gb_bus.ena  <= gb_wr_ena;
   gb_bus.rst  <= reset;
   gb_bus.Adr  <= gb_wr_adr;
   gb_bus.Din  <= gb_wr_din;
   gb_bus.rnw  <= '0';
   gb_bus.acc  <= "10";
   gb_bus.bEna <= "1111";
   gb_bus.done <= gb_wr_ena;
   gb_bus.Dout <= gb_wr_din;

   dut : entity work.gba_gpu_timing
   generic map (is_simu => '0')
   port map (
      clk100             => clk100,
      gb_on              => gb_on,
      reset              => reset,
      lockspeed          => lockspeed,
      savestate_bus      => savestate_bus,
      gb_bus             => gb_bus,
      new_cycles         => new_cycles,
      new_cycles_valid   => new_cycles_valid,
      IRP_HBlank         => irp_hb,
      IRP_VBlank         => irp_vb,
      IRP_LCDStat        => irp_stat,
      vram_block_mode    => vram_block_mode,
      vram_blocked       => open,
      videodma_start     => open,
      videodma_stop      => open,
      line_trigger       => open,
      hblank_trigger     => hblank_trig,
      vblank_trigger     => vblank_trig,
      drawline           => drawline,
      refpoint_update    => open,
      newline_invsync    => open,
      linecounter_drawer => linecounter,
      pixelpos           => open,
      DISPSTAT_debug     => dispstat_dbg
   );

   IRP_HBlank_o  <= irp_hb;
   IRP_VBlank_o  <= irp_vb;
   IRP_LCDStat_o <= irp_stat;
   drawline_o    <= drawline;
   linecounter_o <= linecounter;

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done <= '1';
         rst_prev  <= reset;
      end if;
   end process;

   default clock is rising_edge(clk100);

   -- savestate 总线空闲；gb_bus 配置 DISPSTAT (0x004)；系统复位至少维持 2 拍以保证 SAVESTATE_GPU 先归零
   assume always (ss_ena_in = '0' and ss_din_in = x"00000000");
   assume always (gb_wr_adr = std_logic_vector(to_unsigned(16#004#, 28)));
   assume always (init_done = '0' -> reset = '1');
   assume always (gb_on = not reset);
   assume always (init_done = '1' and prev(init_done) = '1' and prev(rst_prev) = '0' and prev(reset) = '1' -> reset = '1');
   assume always (new_cycles <= to_unsigned(64, 8));
   assume always (prev(new_cycles_valid) = '1' -> new_cycles_valid = '0');

   -- [安全性质 1] 2 拍同步复位后必清零行计数、VBlank 标志与全部 3 路 LCD 中断
   assert always (init_done = '1' and prev(reset) = '1' and prev(rst_prev) = '1' ->
      irp_hb = '0' and irp_vb = '0' and irp_stat = '0' and
      stat_vblank_flag = '0' and linecounter = to_unsigned(0, 8));

   -- [安全性质 2] 正常运行时行计数器单拍最多递增 1，从 <227 推进绝不越界
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and prev(linecounter) < to_unsigned(227, 8) ->
      linecounter = prev(linecounter) or linecounter = prev(linecounter) + 1);

   -- [安全性质 3] VBlank 触发与标志位契约：vblank_trigger 置起时 VBlank 标志必为 1 且行号 >= 160；非 VBlank 触发且非第 227 行不误翻转
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and vblank_trig = '1' ->
      stat_vblank_flag = '1' and linecounter >= to_unsigned(160, 8));
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and
      vblank_trig = '0' and not (prev(linecounter) = to_unsigned(226, 8) and linecounter = to_unsigned(227, 8)) ->
      stat_vblank_flag = prev(stat_vblank_flag));

   -- [安全性质 4] DISPSTAT 各中断使能位为 0 时，绝不泄露对应 IRP 脉冲
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and prev(stat_vb_irq_en) = '0' -> irp_vb = '0');
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and prev(stat_hb_irq_en) = '0' -> irp_hb = '0');
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and prev(stat_vc_irq_en) = '0' -> irp_stat = '0');

   -- [可达覆盖] Witness：配置 DISPSTAT 后推进扫描行并触发 HBlank 与 HBlank IRQ
   cover {linecounter = to_unsigned(1, 8) and hblank_trig = '1' and irp_hb = '1'};

end architecture;
