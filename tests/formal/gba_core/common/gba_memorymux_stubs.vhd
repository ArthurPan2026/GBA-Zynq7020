--------------------------------------------------------------------------------
-- @file gba_memorymux_stubs.vhd
-- @brief gba_memorymux_formal 专用轻量化形式化桩（gba_bios + cache）
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity gba_bios is
   port
   (
      clk       : in  std_logic;
      address   : in  std_logic_vector(11 downto 0);
      data      : out std_logic_vector(31 downto 0);
      wraddress : in  std_logic_vector(11 downto 0);
      wrdata    : in  std_logic_vector(31 downto 0);
      wren      : in  std_logic
   );
end entity;

architecture formal_stub of gba_bios is
begin
   process (clk)
   begin
      if rising_edge(clk) then
         -- 返回带地址指纹的确定性 BIOS 指令字，便于校验 BIOS 读取与非 BIOS 隔离
         data <= x"B105" & "0000" & address;
      end if;
   end process;
end architecture;

library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity cache is
   generic
   (
      SIZE                     : integer;
      SIZEBASEBITS             : integer;
      BITWIDTH                 : integer;
      Softmap_GBA_Gamerom_ADDR : integer
   );
   port
   (
      clk            : in  std_logic;
      gb_on          : in  std_logic;
      read_enable    : in  std_logic;
      read_addr      : in  std_logic_vector(SIZEBASEBITS - 1 downto 0);
      read_data      : out std_logic_vector(BITWIDTH - 1 downto 0) := (others => '0');
      read_done      : out std_logic := '0';
      read_full      : out std_logic_vector(63 downto 0) := (others => '0');
      mem_read_ena   : out std_logic := '0';
      mem_read_done  : in  std_logic;
      mem_read_addr  : out std_logic_vector(24 downto 0) := (others => '0');
      mem_read_data  : in  std_logic_vector(31 downto 0);
      mem_read_data2 : in  std_logic_vector(31 downto 0)
   );
end entity;

architecture formal_stub of cache is
begin
   mem_read_ena  <= '0';
   mem_read_addr <= (others => '0');
   process (clk)
   begin
      if rising_edge(clk) then
         read_done <= '0';
         if (gb_on = '1' and read_enable = '1') then
            read_done <= '1';
            read_data <= x"CA" & '0' & read_addr;
            read_full <= (x"CA" & '0' & read_addr) & (x"CA" & '0' & read_addr);
         end if;
      end if;
   end process;
end architecture;
