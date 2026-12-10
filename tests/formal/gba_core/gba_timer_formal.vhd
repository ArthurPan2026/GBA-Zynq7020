--------------------------------------------------------------------------------
-- @file gba_timer_formal.vhd
-- @brief gba_timer.vhd + gba_timer_module.vhd（4路定时器与 Count-up 级联机制）形式化证明
-- @targets src/rtl/gba-core/rtl/gba_timer.vhd src/rtl/gba-core/rtl/gba_timer_module.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity gba_timer_formal is
   port
   (
      clk100           : in  std_logic;
      gb_on            : in  std_logic;
      reset            : in  std_logic;
      new_cycles       : in  unsigned(7 downto 0);
      new_cycles_valid : in  std_logic;
      gb_wr_ena        : in  std_logic;
      gb_wr_adr        : in  std_logic_vector(27 downto 0);
      gb_wr_din        : in  std_logic_vector(31 downto 0);
      ss_ena_in        : in  std_logic;
      ss_din_in        : in  std_logic_vector(31 downto 0);
      IRP_Timer_o      : out std_logic_vector(3 downto 0);
      t0_tick_o        : out std_logic;
      t1_tick_o        : out std_logic
   );
end entity;

architecture rtl of gba_timer_formal is

   signal savestate_bus : proc_bus_gb_type;
   signal gb_bus        : proc_bus_gb_type;
   signal init_done     : std_logic := '0';
   signal irp_t         : std_logic_vector(3 downto 0);
   signal t0_tick       : std_logic;
   signal t1_tick       : std_logic;
   signal dbg0, dbg1, dbg2, dbg3 : std_logic_vector(31 downto 0);

   alias tm0_start   : std_logic is dbg0(23);
   alias tm0_irq_en  : std_logic is dbg0(22);
   alias tm1_start   : std_logic is dbg1(23);
   alias tm1_irq_en  : std_logic is dbg1(22);
   alias tm1_countup : std_logic is dbg1(18);
   alias tm1_cnt_val : std_logic_vector(15 downto 0) is dbg1(15 downto 0);

   signal tm1_cnt_d1   : std_logic_vector(15 downto 0) := (others => '0');
   signal tm1_clean_cu : std_logic := '1';
   signal wr_pipe      : std_logic_vector(3 downto 0) := "1111";
   signal off_pipe     : std_logic_vector(2 downto 0) := "111";
   signal t0_tick_d1   : std_logic := '0';
   signal tm0_off_cnt  : integer range 0 to 3 := 0;
   signal tm0_off_d1   : std_logic := '0';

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

   dut : entity work.gba_timer
   generic map (is_simu => '0')
   port map (
      clk100            => clk100,
      gb_on             => gb_on,
      reset             => reset,
      savestate_bus     => savestate_bus,
      loading_savestate => '0',
      gb_bus            => gb_bus,
      new_cycles        => new_cycles,
      new_cycles_valid  => new_cycles_valid,
      IRP_Timer         => irp_t,
      timer0_tick       => t0_tick,
      timer1_tick       => t1_tick,
      debugout0         => dbg0,
      debugout1         => dbg1,
      debugout2         => dbg2,
      debugout3         => dbg3
   );

   IRP_Timer_o <= irp_t;
   t0_tick_o   <= t0_tick;
   t1_tick_o   <= t1_tick;

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done  <= '1';
         tm1_cnt_d1 <= tm1_cnt_val;
         t0_tick_d1 <= t0_tick;
         wr_pipe    <= wr_pipe(2 downto 0) & gb_wr_ena;
         off_pipe   <= off_pipe(1 downto 0) & (reset or not gb_on);
         tm0_off_d1 <= '1' when tm0_off_cnt = 3 else '0';

         if (reset = '1') then
            tm0_off_cnt <= 0;
         elsif (gb_on = '1') then
            if (tm0_start = '1' or gb_wr_ena = '1' or wr_pipe /= "0000") then
               tm0_off_cnt <= 0;
            elsif (tm0_off_cnt = 0) then
               tm0_off_cnt <= 1;
            elsif (tm0_off_cnt = 1 and new_cycles_valid = '1') then
               tm0_off_cnt <= 2;
            elsif (tm0_off_cnt = 2) then
               tm0_off_cnt <= 3;
            end if;
         end if;

         if (reset = '1') then
            tm1_clean_cu <= '1';
         elsif (tm1_countup = '0') then
            tm1_clean_cu <= '0';
         end if;
      end if;
   end process;

   default clock is rising_edge(clk100);

   assume always (ss_ena_in = '0' and ss_din_in = x"00000000");
   assume always (gb_wr_adr(27 downto 4) = x"000010" and gb_wr_adr(1 downto 0) = "00");
   assume always (init_done = '0' -> reset = '1');
   assume always (gb_on = not reset);
   assume always (new_cycles >= to_unsigned(2, 8) and new_cycles <= to_unsigned(64, 8));

   -- [安全性质 1] 复位次拍清空全部 4 路中断与溢出 tick
   assert always (init_done = '1' and prev(reset) = '1' -> irp_t = "0000" and t0_tick = '0' and t1_tick = '0');

   -- [安全性质 2] 定时器未使能 IRQ 时，对应通道绝不打出 IRP_Timer
   assert always (init_done = '1' and prev(reset) = '0' and prev(tm0_irq_en) = '0' -> irp_t(0) = '0');
   assert always (init_done = '1' and prev(reset) = '0' and prev(tm1_irq_en) = '0' -> irp_t(1) = '0');

   -- [安全性质 3] 通道彻底停用且经一次 new_cycles_valid 提交 timer_on=0 后，绝不产生新中断或溢出 tick
   assert always (init_done = '1' and prev(reset) = '0' and tm0_off_d1 = '1' -> irp_t(0) = '0' and t0_tick = '0');

   -- [安全性质 4] 级联模式隔离核心：TM1 保持纯 Count-up 模式且避开 4 级写重载流水与 TM0/TM1 溢出时，
   -- 计数器绝不会因 new_cycles 错误递增
   assert always (
      init_done = '1' and prev(init_done) = '1' and
      tm1_clean_cu = '1' and prev(tm1_clean_cu) = '1' and tm1_countup = '1' and
      wr_pipe = "0000" and gb_wr_ena = '0' and
      off_pipe = "000" and reset = '0' and gb_on = '1' and
      prev(t0_tick_d1) = '0' and t0_tick_d1 = '0' and t0_tick = '0' and
      t1_tick = '0' and prev(t1_tick) = '0' ->
      tm1_cnt_val = tm1_cnt_d1
   );

   -- [可达覆盖] Witness：TM0 配置溢出驱动 TM1 Count-up 级联并触发 TM1 IRQ
   cover {irp_t(1) = '1' and tm1_countup = '1'};

end architecture;
