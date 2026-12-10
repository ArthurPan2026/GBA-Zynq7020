--------------------------------------------------------------------------------
-- @file gba_sound_dma_formal.vhd
-- @brief gba_sound_dma.vhd + SyncFifo.vhd（DirectSound FIFO 计数、水位 DMA 请求与声道门控）形式化证明
-- @targets src/rtl/gba-core/rtl/gba_sound_dma.vhd src/rtl/gba-core/rtl/SyncFifo.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;
use work.pReg_gba_sound.all;
use work.pReg_savestates.all;

entity gba_sound_dma_formal is
   port
   (
      clk100       : in  std_logic;
      reset        : in  std_logic;
      gb_wr_ena    : in  std_logic;
      gb_wr_adr    : in  std_logic_vector(27 downto 0);
      gb_wr_din    : in  std_logic_vector(31 downto 0);
      ss_ena_in    : in  std_logic;
      ss_din_in    : in  std_logic_vector(31 downto 0);
      settings_new : in  std_logic;
      Enable_RIGHT : in  std_logic;
      Enable_LEFT  : in  std_logic;
      Timer_Select : in  std_logic;
      Reset_FIFO   : in  std_logic;
      volume_high  : in  std_logic;
      timer0_tick  : in  std_logic;
      timer1_tick  : in  std_logic;
      dma_req_o    : out std_logic;
      sound_on_o   : out std_logic;
      fifo_cnt_o   : out integer
   );
end entity;

architecture rtl of gba_sound_dma_formal is

   signal savestate_bus : proc_bus_gb_type;
   signal gb_bus        : proc_bus_gb_type;
   signal init_done     : std_logic := '0';
   signal rst_prev      : std_logic := '1';

   signal dma_req       : std_logic;
   signal sound_l       : signed(15 downto 0);
   signal sound_r       : signed(15 downto 0);
   signal sound_on      : std_logic;
   signal new_sample    : std_logic;
   signal fifo_cnt      : integer;

   signal cov_nz_out    : std_logic := '0';
   signal cov_dma_req   : std_logic := '0';
   signal wr_d1         : std_logic := '0';
   signal t0_d1         : std_logic := '0';
   signal t1_d1         : std_logic := '0';
   signal t_quiet_cnt   : integer range 0 to 3 := 0;
   signal any_on_d1     : std_logic := '0';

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

   dut : entity work.gba_sound_dma
   generic map
   (
      REG_FIFO               => FIFO_A,
      REG_SAVESTATE_DMASOUND => REG_SAVESTATE_DMASOUNDA
   )
   port map
   (
      clk100            => clk100,
      reset             => reset,
      savestate_bus     => savestate_bus,
      loading_savestate => '0',
      gb_bus            => gb_bus,
      settings_new      => settings_new,
      Enable_RIGHT      => Enable_RIGHT,
      Enable_LEFT       => Enable_LEFT,
      Timer_Select      => Timer_Select,
      Reset_FIFO        => Reset_FIFO,
      volume_high       => volume_high,
      timer0_tick       => timer0_tick,
      timer1_tick       => timer1_tick,
      dma_req           => dma_req,
      sound_out_left    => sound_l,
      sound_out_right   => sound_r,
      sound_on          => sound_on,
      new_sample_out    => new_sample,
      debug_fifocount   => fifo_cnt
   );

   dma_req_o  <= dma_req;
   sound_on_o <= sound_on;
   fifo_cnt_o <= fifo_cnt;

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done <= '1';
         rst_prev  <= reset;
         wr_d1     <= gb_wr_ena;
         t0_d1     <= timer0_tick;
         t1_d1     <= timer1_tick;
         any_on_d1 <= Enable_LEFT or Enable_RIGHT;
         if (reset = '1' or timer0_tick = '1' or timer1_tick = '1') then
            t_quiet_cnt <= 0;
         elsif (t_quiet_cnt < 3) then
            t_quiet_cnt <= t_quiet_cnt + 1;
         end if;
         if (reset = '1') then
            cov_nz_out  <= '0';
            cov_dma_req <= '0';
         else
            if (sound_l /= to_signed(0, 16)) then
               cov_nz_out <= '1';
            end if;
            if (dma_req = '1') then
               cov_dma_req <= '1';
            end if;
         end if;
      end if;
   end process;

   default clock is rising_edge(clk100);

   assume always (ss_ena_in = '0' and ss_din_in = x"00000000");
   assume always (gb_wr_adr = std_logic_vector(to_unsigned(16#0A0#, 28)));
   assume always (init_done = '0' -> reset = '1');
   assume always (init_done = '1' and prev(init_done) = '1' and prev(rst_prev) = '0' and prev(reset) = '1' -> reset = '1');

   -- [安全性质 1] 2 拍同步复位后必清空 dma_req、FIFO 计数和左右声道输出
   assert always (init_done = '1' and prev(reset) = '1' and prev(rst_prev) = '1' ->
      dma_req = '0' and fifo_cnt = 0 and sound_l = to_signed(0, 16) and sound_r = to_signed(0, 16));

   -- [安全性质 2] FIFO 计数安全域 (0..7) 与声道静音门控：Enable_LEFT=0 时左声道恒为 0；Enable_RIGHT=0 时右声道恒为 0；全关时 sound_on=0
   assert always (init_done = '1' and reset = '0' -> fifo_cnt >= 0 and fifo_cnt <= 7);
   assert always (Enable_LEFT = '0' -> sound_l = to_signed(0, 16));
   assert always (Enable_RIGHT = '0' -> sound_r = to_signed(0, 16));
   assert always (sound_on = (Enable_LEFT or Enable_RIGHT));

   -- [安全性质 3] 无挂起采样请求且通道关闭时，绝不发起音频 DMA 补水请求
   assert always (init_done = '1' and reset = '0' and prev(reset) = '0' and prev(new_sample) = '0' and prev(Enable_LEFT) = '0' and prev(Enable_RIGHT) = '0' -> dma_req = '0');

   -- [安全性质 4] 定时器门控：无挂起采样请求且两路定时器均未溢出时，绝不误发 dma_req
   assert always (
      init_done = '1' and reset = '0' and prev(reset) = '0' and
      prev(new_sample) = '0' and prev(timer0_tick) = '0' and prev(timer1_tick) = '0' ->
      dma_req = '0'
   );

   -- [安全性质 5] 无挂起采样消费与写入竞争时，写 Reset_FIFO=1 & settings_new=1 后 FIFO 计数立即归零
   assert always (
      init_done = '1' and reset = '0' and prev(reset) = '0' and prev(settings_new) = '1' and prev(Reset_FIFO) = '1' and
      prev(new_sample) = '0' and prev(wr_d1) = '0' and prev(gb_wr_ena) = '0' and gb_wr_ena = '0' ->
      fifo_cnt = 0
   );

   -- [可达覆盖] Witness：写入非零 32-bit 采样 -> Timer0 消费 -> 产生非零左声道输出并拉高 dma_req
   cover {cov_nz_out = '1' and cov_dma_req = '1'};

end architecture;
