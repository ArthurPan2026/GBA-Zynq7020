--------------------------------------------------------------------------------
-- @file mem_formal_stubs.vhd
-- @brief 专用于 GBA 核心 VHDL 形式化验证（SymbiYosys + GHDL）的无 XPM 行为级存储桩
-- @note 原生产环境 src/rtl/gba-core/rtl/SyncRamDual.vhd 等文件保持零修改；
--       本文件仅用于形式化综合展开，提供与生产实体端口/泛型完全一致的纯行为级模型。
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity SyncRamDual is
   generic
   (
      DATA_WIDTH       : natural := 8;
      ADDR_WIDTH       : natural := 6;
      MEMORY_PRIMITIVE : string  := "auto";
      WRITE_MODE       : string  := "auto"
   );
   port
   (
      clk        : in  std_logic;
      addr_a     : in  natural range 0 to 2**ADDR_WIDTH - 1;
      datain_a   : in  std_logic_vector((DATA_WIDTH-1) downto 0);
      dataout_a  : out std_logic_vector((DATA_WIDTH-1) downto 0) := (others => '0');
      we_a       : in  std_logic := '1';
      re_a       : in  std_logic := '1';
      addr_b     : in  natural range 0 to 2**ADDR_WIDTH - 1;
      datain_b   : in  std_logic_vector((DATA_WIDTH-1) downto 0);
      dataout_b  : out std_logic_vector((DATA_WIDTH-1) downto 0) := (others => '0');
      we_b       : in  std_logic := '1';
      re_b       : in  std_logic := '1'
   );
end entity;

architecture rtl of SyncRamDual is
   type t_ram is array(0 to 2**ADDR_WIDTH - 1) of std_logic_vector((DATA_WIDTH-1) downto 0);
   signal ram : t_ram := (others => (others => '0'));
begin
   -- 按生产 WRITE_MODE="read_first" 语义建模同拍读写顺序：先读旧值再写入新值
   process (clk)
   begin
      if rising_edge(clk) then
         if (re_a = '1') then
            dataout_a <= ram(addr_a);
         end if;
         if (re_b = '1') then
            dataout_b <= ram(addr_b);
         end if;
         if (we_a = '1') then
            ram(addr_a) <= datain_a;
         end if;
         if (we_b = '1') then
            ram(addr_b) <= datain_b;
         end if;
      end if;
   end process;
end architecture;
