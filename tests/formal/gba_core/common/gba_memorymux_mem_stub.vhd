--------------------------------------------------------------------------------
-- @file gba_memorymux_mem_stub.vhd
-- @brief gba_memorymux 专用 MEM.SyncRamDual 轻量化 IWRAM 形式化桩
--        对关键槽位 0x1FFE（对应 0x03007FF8 BIOS_IF）保留精确 8-bit 寄存器，
--        避免 8192 深度数组状态爆炸，同时 100% 精确验证清零与读写语义。
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity SyncRamDual is
   generic
   (
      DATA_WIDTH : natural := 8;
      ADDR_WIDTH : natural := 13;
      WRITE_MODE : string  := "read_first"
   );
   port
   (
      clk       : in  std_logic;
      addr_a    : in  natural range 0 to 2**ADDR_WIDTH - 1;
      datain_a  : in  std_logic_vector((DATA_WIDTH - 1) downto 0);
      dataout_a : out std_logic_vector((DATA_WIDTH - 1) downto 0) := (others => '0');
      we_a      : in  std_logic := '0';
      re_a      : in  std_logic := '1';
      addr_b    : in  natural range 0 to 2**ADDR_WIDTH - 1;
      datain_b  : in  std_logic_vector((DATA_WIDTH - 1) downto 0);
      dataout_b : out std_logic_vector((DATA_WIDTH - 1) downto 0) := (others => '0');
      we_b      : in  std_logic := '0';
      re_b      : in  std_logic := '1'
   );
end entity;

architecture formal_stub of SyncRamDual is
   constant TRACKED_SLOT : natural := 16#1FFE#; -- 0x03007FF8 >> 2
   signal slot_reg       : std_logic_vector(DATA_WIDTH - 1 downto 0) := (others => '0');
begin
   process (clk)
   begin
      if rising_edge(clk) then
         if (re_a = '1') then
            if (addr_a = TRACKED_SLOT) then
               dataout_a <= slot_reg;
            else
               dataout_a <= (others => '0');
            end if;
         end if;
         if (we_a = '1' and addr_a = TRACKED_SLOT) then
            slot_reg <= datain_a;
         end if;
         if (re_b = '1') then
            if (addr_b = TRACKED_SLOT) then
               dataout_b <= slot_reg;
            else
               dataout_b <= (others => '0');
            end if;
         end if;
         if (we_b = '1' and addr_b = TRACKED_SLOT) then
            slot_reg <= datain_b;
         end if;
      end if;
   end process;
end architecture;
