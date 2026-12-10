--------------------------------------------------------------------------------
-- @file gba_dma_formal.vhd
-- @brief gba_dma.vhd + gba_dma_module.vhd（4通道 DMA 静态优先级与总线互斥）形式化证明
-- @targets src/rtl/gba-core/rtl/gba_dma.vhd src/rtl/gba-core/rtl/gba_dma_module.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity gba_dma_formal is
   port
   (
      clk100           : in  std_logic;
      reset            : in  std_logic;
      gb_wr_ena        : in  std_logic;
      gb_wr_adr        : in  std_logic_vector(27 downto 0);
      gb_wr_din        : in  std_logic_vector(31 downto 0);
      ss_ena_in        : in  std_logic;
      ss_din_in        : in  std_logic_vector(31 downto 0);
      new_cycles       : in  unsigned(7 downto 0);
      new_cycles_valid : in  std_logic;
      CPU_bus_idle     : in  std_logic;
      do_step          : in  std_logic;
      sound_dma_req    : in  std_logic_vector(1 downto 0);
      hblank_trigger   : in  std_logic;
      vblank_trigger   : in  std_logic;
      dma_bus_din      : in  std_logic_vector(31 downto 0);
      dma_bus_done     : in  std_logic;
      dma_on_o         : out std_logic;
      dma_bus_ena_o    : out std_logic;
      IRP_DMA_o        : out std_logic_vector(3 downto 0)
   );
end entity;

architecture rtl of gba_dma_formal is

   signal savestate_bus : proc_bus_gb_type;
   signal gb_bus        : proc_bus_gb_type;
   signal init_done     : std_logic := '0';
   signal rst_prev      : std_logic := '1';

   signal irp_dma       : std_logic_vector(3 downto 0);
   signal dma_on        : std_logic;
   signal dma_soon      : std_logic;
   signal dma_bus_adr   : std_logic_vector(27 downto 0);
   signal dma_bus_rnw   : std_logic;
   signal dma_bus_ena   : std_logic;
   signal dma_bus_acc   : std_logic_vector(1 downto 0);
   signal dma_bus_dout  : std_logic_vector(31 downto 0);
   signal dbg_dma       : std_logic_vector(31 downto 0);

   -- 记录外部是否曾对任一通道开启过 IRQ 使能（bit30）
   signal irq_en_seen   : std_logic_vector(3 downto 0) := "0000";
   -- 追踪可达覆盖事件
   signal cov_dma0_irq  : std_logic := '0';
   signal cov_snd_req   : std_logic := '0';
   signal cov_bus_wr    : std_logic := '0';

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

   dut : entity work.gba_dma
   port map
   (
      clk100            => clk100,
      reset             => reset,
      savestate_bus     => savestate_bus,
      loading_savestate => '0',
      gb_bus            => gb_bus,
      new_cycles        => new_cycles,
      new_cycles_valid  => new_cycles_valid,
      IRP_DMA           => irp_dma,
      lastread_dma      => open,
      dma_on            => dma_on,
      CPU_bus_idle      => CPU_bus_idle,
      do_step           => do_step,
      dma_soon          => dma_soon,
      sound_dma_req     => sound_dma_req,
      hblank_trigger    => hblank_trigger,
      vblank_trigger    => vblank_trigger,
      videodma_start    => '0',
      videodma_stop     => '0',
      dma_new_cycles    => open,
      dma_first_cycles  => open,
      dma_dword_cycles  => open,
      dma_toROM         => open,
      dma_init_cycles   => open,
      dma_cycles_adrup  => open,
      dma_eepromcount   => open,
      dma_bus_Adr       => dma_bus_adr,
      dma_bus_rnw       => dma_bus_rnw,
      dma_bus_ena       => dma_bus_ena,
      dma_bus_acc       => dma_bus_acc,
      dma_bus_dout      => dma_bus_dout,
      dma_bus_din       => dma_bus_din,
      dma_bus_done      => dma_bus_done,
      dma_bus_unread    => '0',
      debug_dma         => dbg_dma,
      debug_dma_tr0     => open,
      debug_dma_tr1     => open,
      debug_dma_tr2     => open,
      debug_dma_tr3     => open,
      debug_dma_tr4     => open,
      debug_dma_tr5     => open,
      debug_dma_tr6     => open,
      debug_dma_tr7     => open,
      debug_dma_tr8     => open
   );

   dma_on_o      <= dma_on;
   dma_bus_ena_o <= dma_bus_ena;
   IRP_DMA_o     <= irp_dma;

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done <= '1';
         rst_prev  <= reset;

         if (reset = '1') then
            irq_en_seen  <= "0000";
            cov_dma0_irq <= '0';
            cov_snd_req  <= '0';
            cov_bus_wr   <= '0';
         else
            if (gb_wr_ena = '1') then
               if (gb_wr_adr = std_logic_vector(to_unsigned(16#0B8#, 28)) and gb_wr_din(30) = '1') then
                  irq_en_seen(0) <= '1';
               end if;
               if (gb_wr_adr = std_logic_vector(to_unsigned(16#0C4#, 28)) and gb_wr_din(30) = '1') then
                  irq_en_seen(1) <= '1';
               end if;
               if (gb_wr_adr = std_logic_vector(to_unsigned(16#0D0#, 28)) and gb_wr_din(30) = '1') then
                  irq_en_seen(2) <= '1';
               end if;
               if (gb_wr_adr = std_logic_vector(to_unsigned(16#0DC#, 28)) and gb_wr_din(30) = '1') then
                  irq_en_seen(3) <= '1';
               end if;
            end if;
            if (irp_dma(0) = '1') then cov_dma0_irq <= '1'; end if;
            if (sound_dma_req(0) = '1') then cov_snd_req <= '1'; end if;
            if (dma_bus_ena = '1' and dma_bus_rnw = '0') then cov_bus_wr <= '1'; end if;
         end if;
      end if;
   end process;

   default clock is rising_edge(clk100);

   -- 环境总线与复位协议假设：savestate 空闲；仅写 DMA MMIO 区间；复位至少维持 2 拍
   assume always (ss_ena_in = '0' and ss_din_in = x"00000000");
   assume always (gb_wr_adr >= std_logic_vector(to_unsigned(16#0B0#, 28)) and gb_wr_adr <= std_logic_vector(to_unsigned(16#0DC#, 28)) and gb_wr_adr(1 downto 0) = "00");
   assume always (init_done = '0' -> reset = '1');
   assume always (init_done = '1' and prev(init_done) = '1' and prev(rst_prev) = '0' and prev(reset) = '1' -> reset = '1');
   assume always (new_cycles >= to_unsigned(1, 8) and new_cycles <= to_unsigned(16, 8));

   -- [安全性质 1] 2 拍同步复位后必清零总线请求、DMA 占用与全部 4 路中断
   assert always (init_done = '1' and prev(reset) = '1' and prev(rst_prev) = '1' ->
      dma_on = '0' and dma_bus_ena = '0' and irp_dma = "0000");

   -- [安全性质 2] 复位期间次拍绝不发起新的 DMA 内存总线访问或中断
   assert always (init_done = '1' and prev(reset) = '1' -> dma_bus_ena = '0' and irp_dma = "0000");

   -- [安全性质 3] 总线占用一致性与静态优先级裁决 (0 > 1 > 2 > 3)：
   -- (a) 发出 dma_bus_ena 当拍或前一拍必处于激活占用态 dma_on='1'（含软件末拍关停场景）
   -- (b) 从空闲态进入占用态 (dma_idle 1->0) 时，dma_switch 必严格选中编号最小的就绪通道
   assert always (init_done = '1' and reset = '0' and dma_bus_ena = '1' -> dma_on = '1' or prev(dma_on) = '1');
   assert always (
      init_done = '1' and reset = '0' and prev(reset) = '0' and
      prev(dbg_dma(0)) = '1' and dbg_dma(0) = '0' ->
      ((prev(dbg_dma(3)) = '1' and dbg_dma(2 downto 1) = "00") or
       (prev(dbg_dma(3)) = '0' and prev(dbg_dma(4)) = '1' and dbg_dma(2 downto 1) = "01") or
       (prev(dbg_dma(3)) = '0' and prev(dbg_dma(4)) = '0' and prev(dbg_dma(5)) = '1' and dbg_dma(2 downto 1) = "10") or
       (prev(dbg_dma(3)) = '0' and prev(dbg_dma(4)) = '0' and prev(dbg_dma(5)) = '0' and prev(dbg_dma(6)) = '1' and dbg_dma(2 downto 1) = "11"))
   );

   -- [安全性质 4] IRQ 使能门控：从未对通道 i 写入 bit30=1 时，IRP_DMA(i) 恒为 0
   assert always (init_done = '1' and reset = '0' and irq_en_seen(0) = '0' -> irp_dma(0) = '0');
   assert always (init_done = '1' and reset = '0' and irq_en_seen(1) = '0' -> irp_dma(1) = '0');
   assert always (init_done = '1' and reset = '0' and irq_en_seen(2) = '0' -> irp_dma(2) = '0');
   assert always (init_done = '1' and reset = '0' and irq_en_seen(3) = '0' -> irp_dma(3) = '0');

   -- [安全性质 5] 中断互斥：任意单拍最多只有 1 个通道触发完成中断脉冲（符合单通道串行总线占用）
   assert always (
      init_done = '1' and reset = '0' ->
      not ((irp_dma(0) = '1' and irp_dma(1) = '1') or
           (irp_dma(0) = '1' and irp_dma(2) = '1') or
           (irp_dma(0) = '1' and irp_dma(3) = '1') or
           (irp_dma(1) = '1' and irp_dma(2) = '1') or
           (irp_dma(1) = '1' and irp_dma(3) = '1') or
           (irp_dma(2) = '1' and irp_dma(3) = '1'))
   );

   -- [可达覆盖] Witness：配置 DMA0 完成一次真实读->写总线传输并触发 IRP_DMA(0)
   cover {cov_bus_wr = '1' and cov_dma0_irq = '1'};

end architecture;
