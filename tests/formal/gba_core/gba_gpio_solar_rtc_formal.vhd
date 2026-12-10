--------------------------------------------------------------------------------
-- @file gba_gpio_solar_rtc_formal.vhd
-- @brief gba_gpioRTCSolarGyro.vhd（太阳传感器/S-3511A RTC/陀螺仪/震动）形式化证明
-- @targets src/rtl/gba-core/rtl/gba_gpioRTCSolarGyro.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity gba_gpio_solar_rtc_formal is
   port
   (
      clk100         : in  std_logic;
      reset          : in  std_logic;
      GPIO_readEna   : in  std_logic;
      GPIO_writeEna  : in  std_logic;
      GPIO_addr      : in  std_logic_vector(1 downto 0);
      GPIO_Dout      : in  std_logic_vector(3 downto 0);
      solar_in       : in  std_logic_vector(2 downto 0);
      AnalogX        : in  signed(7 downto 0);
      ss_ena_in      : in  std_logic;
      ss_din_in      : in  std_logic_vector(31 downto 0);
      GPIO_Din_o     : out std_logic_vector(3 downto 0);
      GPIO_done_o    : out std_logic;
      rumble_o       : out std_logic;
      RTC_inuse_o    : out std_logic
   );
end entity;

architecture rtl of gba_gpio_solar_rtc_formal is

   function solar_threshold(s : std_logic_vector(2 downto 0)) return unsigned is
   begin
      case s is
         when "000" => return x"E9";
         when "001" => return x"E4";
         when "010" => return x"D9";
         when "011" => return x"CE";
         when "100" => return x"BF";
         when "101" => return x"95";
         when "110" => return x"7C";
         when "111" => return x"32";
         when others => return x"E9";
      end case;
   end function;

   signal savestate_bus  : proc_bus_gb_type;
   signal init_done      : std_logic := '0';
   signal g_din          : std_logic_vector(3 downto 0);
   signal g_done         : std_logic;
   signal g_rumble       : std_logic;
   signal g_rtc_inuse    : std_logic;

   -- 黑盒协议参考状态镜像（不窥视 DUT 内部寄存器，从端口轨迹精确重算）
   signal mir_enable     : std_logic := '0';
   signal mir_selected   : std_logic_vector(3 downto 0) := (others => '0');
   signal mir_clockslow  : unsigned(7 downto 0) := (others => '0');
   signal mir_thresh_d1  : unsigned(7 downto 0) := x"E9";
   signal rtc_cmd_seen   : std_logic := '0';

   -- 覆盖目标事件跟踪与上拍管道寄存
   signal cov_solar_low  : std_logic := '0';
   signal cov_solar_high : std_logic := '0';
   signal g_en_d1        : std_logic := '0';
   signal g_sel_d1       : std_logic_vector(3 downto 0) := (others => '0');
   signal g_adr_d1       : std_logic_vector(1 downto 0) := (others => '0');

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

   dut : entity work.gba_gpioRTCSolarGyro
   port map
   (
      clk100             => clk100,
      reset              => reset,
      GBA_on             => not reset,
      savestate_bus      => savestate_bus,
      GPIO_readEna       => GPIO_readEna,
      GPIO_done          => g_done,
      GPIO_Din           => g_din,
      GPIO_Dout          => GPIO_Dout,
      GPIO_writeEna      => GPIO_writeEna,
      GPIO_addr          => GPIO_addr,
      vblank_trigger     => '0',
      RTC_timestampNew   => '0',
      RTC_timestampIn    => (others => '0'),
      RTC_timestampSaved => (others => '0'),
      RTC_savedtimeIn    => (others => '0'),
      RTC_saveLoaded     => '0',
      RTC_timestampOut   => open,
      RTC_savedtimeOut   => open,
      RTC_inuse          => g_rtc_inuse,
      rumble             => g_rumble,
      AnalogX            => AnalogX,
      solar_in           => solar_in
   );

   GPIO_Din_o  <= g_din;
   GPIO_done_o <= g_done;
   rumble_o    <= g_rumble;
   RTC_inuse_o <= g_rtc_inuse;

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done     <= '1';
         mir_thresh_d1 <= solar_threshold(solar_in);
         g_en_d1       <= mir_enable;
         g_sel_d1      <= mir_selected;
         g_adr_d1      <= GPIO_addr;

         if (reset = '1') then
            mir_enable    <= '0';
            mir_selected  <= (others => '0');
            mir_clockslow <= (others => '0');
            rtc_cmd_seen  <= '0';
         else
            if (GPIO_writeEna = '1') then
               case GPIO_addr is
                  when "10" => mir_enable   <= GPIO_Dout(0);
                  when "01" => mir_selected <= GPIO_Dout;
                  when "00" =>
                     if (mir_selected = x"7" and GPIO_Dout(2) = '0') then
                        if (GPIO_Dout(1) = '1') then
                           mir_clockslow <= (others => '0');
                        elsif (GPIO_Dout(0) = '1') then
                           mir_clockslow <= mir_clockslow + 1;
                        end if;
                     elsif (mir_selected = x"B") then
                        if (GPIO_Dout(1) = '1') then
                           mir_clockslow <= mir_clockslow - 1;
                        end if;
                        if (GPIO_Dout(0) = '1') then
                           mir_clockslow <= to_unsigned(15, 8);
                        end if;
                     elsif (GPIO_Dout(2) = '1') then
                        rtc_cmd_seen <= '1';
                     end if;
                  when others => null;
               end case;
            end if;
         end if;

         if (g_done = '1' and g_en_d1 = '1' and g_sel_d1 = x"7" and g_adr_d1 = "00") then
            if (g_din(3) = '0') then cov_solar_low  <= '1'; end if;
            if (g_din(3) = '1') then cov_solar_high <= '1'; end if;
         end if;
      end if;
   end process;

   default clock is rising_edge(clk100);

   assume always (ss_ena_in = '0' and ss_din_in = x"00000000");
   assume always (init_done = '0' -> reset = '1');
   -- 同拍不并发读写且不注入陀螺仪模式以验证纯粹的 Solar / RTC / Rumble 隔离契约
   assume always (not (GPIO_readEna = '1' and GPIO_writeEna = '1'));
   assume always (GPIO_writeEna = '1' and GPIO_addr = "01" -> GPIO_Dout /= x"B");

   -- [安全性质 1] 复位次拍清空 rumble、GPIO_done、RTC_inuse
   assert always (init_done = '1' and prev(reset) = '1' -> g_rumble = '0' and g_done = '0' and g_rtc_inuse = '0');

   -- [安全性质 2] 有效单拍读选通语义：GPIO_done 精确对齐上一拍有效非复位读
   assert always (init_done = '1' -> g_done = (prev(GPIO_readEna) and not prev(reset)));

   -- [安全性质 3] 日光/RTC 隔离核心：只在 CS=0 轮询光照计 (selected=7) 时，绝不误触发 RTC_inuse
   assert always (init_done = '1' and rtc_cmd_seen = '0' -> g_rtc_inuse = '0');

   -- [安全性质 4] selected=7 且启用时读 0x080000C4，bit3 严格精确等于 (clockslow >= solarsensor)，绝不泄露 RTC retval(3)
   assert always (
      init_done = '1' and prev(reset) = '0' and prev(GPIO_readEna) = '1' and
      prev(GPIO_addr) = "00" and prev(mir_enable) = '1' and prev(mir_selected) = x"7" ->
      ((g_din(3) = '1' and prev(mir_clockslow) >= prev(mir_thresh_d1)) or
       (g_din(3) = '0' and prev(mir_clockslow) < prev(mir_thresh_d1)))
   );

   -- [安全性质 5] selected(3)='0' 时不误触发震动，写方向寄存器 bit3='0' 必关震动
   assert always (init_done = '1' and prev(reset) = '0' and prev(GPIO_writeEna) = '1' and prev(GPIO_addr) = "01" and prev(GPIO_Dout(3)) = '0' -> g_rumble = '0');

   -- [可达覆盖] 在最亮档 solar_in="111" 下可达：阈值前 bit3=0 -> 充至阈值后 bit3=1；且另一场景可达 RTC_inuse=1
   cover {cov_solar_low = '1' and cov_solar_high = '1'};
   cover {g_rtc_inuse = '1'};

end architecture;
