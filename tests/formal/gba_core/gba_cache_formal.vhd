--------------------------------------------------------------------------------
-- @file gba_cache_formal.vhd
-- @brief cache.vhd（2路组相联只读缓存）形式化验证包装与 PSL 安全/可达断言
-- @targets src/rtl/gba-core/rtl/cache.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity gba_cache_formal is
   port
   (
      clk            : in  std_logic;
      gb_on          : in  std_logic;
      read_enable    : in  std_logic;
      read_addr      : in  std_logic_vector(3 downto 0);
      mem_delay_sel  : in  std_logic_vector(1 downto 0);
      sym_salt       : in  std_logic_vector(27 downto 0);
      read_done_o    : out std_logic;
      mem_read_ena_o : out std_logic
   );
end entity;

architecture rtl of gba_cache_formal is

   function ref_word(
      adr  : std_logic_vector(3 downto 0);
      salt : std_logic_vector(27 downto 0)
   ) return std_logic_vector is
      variable tag_mix : std_logic_vector(27 downto 0);
   begin
      -- 每个地址唯一映射且带符号盐，杜绝假阳性命中或高低字混淆
      tag_mix := salt xor (adr & adr & adr & adr & adr & adr & adr);
      return adr & tag_mix;
   end function;

   signal init_done      : std_logic := '0';
   signal salt_reg       : std_logic_vector(27 downto 0) := (others => '0');

   signal rd_data        : std_logic_vector(31 downto 0);
   signal rd_done        : std_logic;
   signal rd_full        : std_logic_vector(63 downto 0);

   signal m_ena          : std_logic;
   signal m_done         : std_logic := '0';
   signal m_addr         : std_logic_vector(24 downto 0);
   signal m_d0           : std_logic_vector(31 downto 0) := (others => '0');
   signal m_d1           : std_logic_vector(31 downto 0) := (others => '0');

   -- 环境 DDR 响应微模型
   signal ddr_busy       : std_logic := '0';
   signal ddr_wait       : unsigned(1 downto 0) := (others => '0');
   signal ddr_latch_adr  : std_logic_vector(3 downto 0) := (others => '0');
   signal ddr_second_v   : std_logic := '0';

   -- 协议追踪镜像
   signal req_active     : std_logic := '0';
   signal req_addr_hold  : std_logic_vector(3 downto 0) := (others => '0');
   signal clr_seen       : std_logic_vector(1 downto 0) := "00";
   signal clr_cnt_mir    : integer range 0 to 2 := 0;

   -- 可达覆盖辅助事件
   signal hit_cnt        : unsigned(3 downto 0) := (others => '0');
   signal miss_cnt       : unsigned(3 downto 0) := (others => '0');
   signal off_after_hit  : std_logic := '0';

begin

   dut : entity work.cache
   generic map
   (
      SIZE                     => 2,
      SIZEBASEBITS             => 4,
      BITWIDTH                 => 32,
      Softmap_GBA_Gamerom_ADDR => 0
   )
   port map
   (
      clk            => clk,
      gb_on          => gb_on,
      read_enable    => read_enable,
      read_addr      => read_addr,
      read_data      => rd_data,
      read_done      => rd_done,
      read_full      => rd_full,
      mem_read_ena   => m_ena,
      mem_read_done  => m_done,
      mem_read_addr  => m_addr,
      mem_read_data  => m_d0,
      mem_read_data2 => m_d1
   );

   read_done_o    <= rd_done;
   mem_read_ena_o <= m_ena;

   process (clk)
      variable mate_adr : std_logic_vector(3 downto 0);
   begin
      if rising_edge(clk) then
         m_done       <= '0';
         ddr_second_v <= '0';

         if (init_done = '0') then
            init_done <= '1';
            salt_reg  <= sym_salt;
         end if;

         -- 确定性 DDR 读响应模型：mem_read_done 返回首字，次拍 mem_read_data2 返回另一半 64bit 字
         if (ddr_second_v = '1') then
            mate_adr := ddr_latch_adr(3 downto 1) & (not ddr_latch_adr(0));
            m_d1     <= ref_word(mate_adr, salt_reg);
         end if;

         if (gb_on = '0') then
            ddr_busy      <= '0';
            req_active    <= '0';
            clr_seen      <= "00";
            clr_cnt_mir   <= 0;
         else
            if (clr_cnt_mir < 2) then
               clr_seen(clr_cnt_mir) <= '1';
               clr_cnt_mir           <= clr_cnt_mir + 1;
            end if;

            if (req_active = '0') then
               if (clr_cnt_mir = 2 and read_enable = '1') then
                  req_active    <= '1';
                  req_addr_hold <= read_addr;
               end if;
            elsif (rd_done = '1') then
               req_active <= '0';
            end if;

            if (ddr_busy = '0') then
               if (m_ena = '1') then
                  ddr_latch_adr <= m_addr(3 downto 0);
                  if (mem_delay_sel = "00") then
                     m_done       <= '1';
                     m_d0         <= ref_word(m_addr(3 downto 0), salt_reg);
                     ddr_second_v <= '1';
                  else
                     ddr_busy <= '1';
                     ddr_wait <= unsigned(mem_delay_sel);
                  end if;
               end if;
            else
               if (ddr_wait = 1) then
                  ddr_busy     <= '0';
                  m_done       <= '1';
                  m_d0         <= ref_word(ddr_latch_adr, salt_reg);
                  ddr_second_v <= '1';
               else
                  ddr_wait <= ddr_wait - 1;
               end if;
            end if;

            if (rd_done = '1' and hit_cnt /= x"F") then
               hit_cnt <= hit_cnt + 1;
            end if;
            if (m_ena = '1' and miss_cnt /= x"F") then
               miss_cnt <= miss_cnt + 1;
            end if;
         end if;

         if (init_done = '1' and gb_on = '0' and hit_cnt >= 2) then
            off_after_hit <= '1';
         end if;
      end if;
   end process;

   default clock is rising_edge(clk);

   -- 约束上游总线遵循 cache 握手协议：上电先关机清空；清空未完或上一笔未完成前不发新请求，且请求期间稳定 read_addr
   assume always (init_done = '0' -> gb_on = '0' and read_enable = '0');
   assume always (clr_cnt_mir < 2 -> read_enable = '0');
   assume always (req_active = '1' and rd_done = '0' -> read_enable = '0' and read_addr = req_addr_hold);

   -- [安全性质 1] 关机清零期间绝不发外部 DDR 读请求或虚假 read_done
   assert always (init_done = '1' and prev(gb_on) = '0' -> m_ena = '0' and rd_done = '0');

   -- [安全性质 2] Tag 清空未遍历完 2 个 set 前，绝不能产生命中脉冲
   assert always (rd_done = '1' -> clr_seen = "11");

   -- [安全性质 3] 只要 read_done 拉高，返回数据必须精确等于标准 ROM 真值（涵盖偶/奇字、2路替换、read_first碰撞与回填再命中）
   assert always (rd_done = '1' -> rd_data = ref_word(req_addr_hold, salt_reg));

   -- [安全性质 4] 外部读请求地址与锁存请求地址严格一致
   assert always (m_ena = '1' -> m_addr(3 downto 0) = req_addr_hold and req_active = '1');

   -- [可达覆盖] 验证：清零 -> miss回填 -> 连续命中（含奇/偶字与替换） -> 再关机清空
   cover {miss_cnt >= 2 and hit_cnt >= 3 and off_after_hit = '1'};

end architecture;
