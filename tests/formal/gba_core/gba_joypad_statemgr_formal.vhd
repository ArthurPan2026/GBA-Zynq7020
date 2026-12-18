--------------------------------------------------------------------------------
-- @file gba_joypad_statemgr_formal.vhd
-- @brief gba_joypad.vhd（KEYCNT AND/OR/边沿中断）+ gba_statemanager.vhd（存档互斥与槽位地址）形式化证明
-- @targets src/rtl/gba-core/rtl/gba_joypad.vhd src/rtl/gba-core/rtl/gba_statemanager.vhd
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity gba_joypad_statemgr_formal is
   port
   (
      clk100           : in  std_logic;
      reset            : in  std_logic;
      gb_on            : in  std_logic;
      gb_wr_ena        : in  std_logic;
      gb_wr_adr        : in  std_logic_vector(27 downto 0);
      gb_wr_din        : in  std_logic_vector(31 downto 0);
      keys             : in  std_logic_vector(9 downto 0);
      cpu_done         : in  std_logic;
      savestate_number : in  integer range 0 to 3;
      save_btn         : in  std_logic;
      load_btn         : in  std_logic;
      request_busy     : in  std_logic;
      vblank           : in  std_logic;
      IRP_Joypad_o     : out std_logic;
      req_save_o       : out std_logic;
      req_load_o       : out std_logic
   );
end entity;

architecture rtl of gba_joypad_statemgr_formal is

   constant C_SAVE_BASE   : integer := 16#01000000#;
   constant C_REWIND_BASE : integer := 16#01400000#;
   constant C_SAVE_SIZE   : integer := 16#00020000#;

   signal gb_bus          : proc_bus_gb_type;
   signal init_done       : std_logic := '0';

   signal irp_joy         : std_logic;
   signal req_save        : std_logic;
   signal req_load        : std_logic;
   signal req_addr        : integer;

   -- 黑盒镜像跟踪 KEYCNT 写值（位 25..16 掩码，位 30 IRQ 使能，位 31 AND/OR 条件）
   signal mir_keycnt_mask : std_logic_vector(9 downto 0) := (others => '0');
   signal mir_keycnt_ie   : std_logic := '0';
   signal mir_keycnt_and  : std_logic := '0';
   signal keys_pressed    : std_logic_vector(9 downto 0);
   signal keys_sync       : std_logic_vector(9 downto 0) := (others => '0');
   signal and_mismatch    : std_logic;

   signal cov_save_seen   : std_logic := '0';
   signal cov_load_seen   : std_logic := '0';
   signal cov_joy_and_irp : std_logic := '0';

begin

   gb_bus.ena  <= gb_wr_ena;
   gb_bus.rst  <= reset;
   gb_bus.Adr  <= gb_wr_adr;
   gb_bus.Din  <= gb_wr_din;
   gb_bus.rnw  <= '0';
   gb_bus.acc  <= "10";
   gb_bus.bEna <= "1111";
   gb_bus.done <= gb_wr_ena;
   gb_bus.Dout <= gb_wr_din;

   u_joypad : entity work.gba_joypad
   port map
   (
      clk100     => clk100,
      gb_bus     => gb_bus,
      IRP_Joypad => irp_joy,
      KeyA       => keys(0),
      KeyB       => keys(1),
      KeySelect  => keys(2),
      KeyStart   => keys(3),
      KeyRight   => keys(4),
      KeyLeft    => keys(5),
      KeyUp      => keys(6),
      KeyDown    => keys(7),
      KeyR       => keys(8),
      KeyL       => keys(9),
      cpu_done   => cpu_done
   );

   u_statemgr : entity work.gba_statemanager
   generic map
   (
      Softmap_SaveState_ADDR => C_SAVE_BASE,
      Softmap_Rewind_ADDR    => C_REWIND_BASE
   )
   port map
   (
      clk100            => clk100,
      gb_on             => gb_on,
      rewind_on         => '0',
      rewind_active     => '0',
      savestate_number  => savestate_number,
      save              => save_btn,
      load              => load_btn,
      sleep_rewind      => open,
      vsync             => vblank,
      request_savestate => req_save,
      request_loadstate => req_load,
      request_address   => req_addr,
      request_busy      => request_busy
   );

   IRP_Joypad_o <= irp_joy;
   req_save_o   <= req_save;
   req_load_o   <= req_load;
   -- gba_joypad 外部按键端口 KeyA..KeyL 为高有效 ('1'=按下)，内部经 1 拍寄存后与 KEYCNT 比较
   keys_pressed <= keys;
   and_mismatch <= '1' when ((mir_keycnt_mask and keys_sync) /= mir_keycnt_mask) else '0';

   process (clk100)
   begin
      if rising_edge(clk100) then
         init_done <= '1';
         keys_sync <= keys_pressed;
         if (reset = '1') then
            mir_keycnt_mask <= (others => '0');
            mir_keycnt_ie   <= '0';
            mir_keycnt_and  <= '0';
            cov_save_seen   <= '0';
            cov_load_seen   <= '0';
            cov_joy_and_irp <= '0';
         else
            if (gb_wr_ena = '1' and gb_wr_adr = std_logic_vector(to_unsigned(16#130#, 28))) then
               mir_keycnt_mask <= gb_wr_din(25 downto 16);
               mir_keycnt_ie   <= gb_wr_din(30);
               mir_keycnt_and  <= gb_wr_din(31);
            end if;
            if (req_save = '1') then cov_save_seen <= '1'; end if;
            if (req_load = '1') then cov_load_seen <= '1'; end if;
            if (irp_joy = '1' and mir_keycnt_and = '1') then cov_joy_and_irp <= '1'; end if;
         end if;
      end if;
   end process;

   default clock is rising_edge(clk100);

   assume always (init_done = '0' -> reset = '1' and gb_on = '0');
   assume always (gb_wr_adr = std_logic_vector(to_unsigned(16#130#, 28)));

   -- [Joypad 安全性质 1] KEYCNT IRQ 使能位为 0 时，绝不触发 IRP_Joypad
   assert always (init_done = '1' and prev(mir_keycnt_ie) = '0' -> irp_joy = '0');

   -- [Joypad 安全性质 2] OR 模式下 KEYCNT 掩码全 0 时，绝不触发 IRP_Joypad
   assert always (init_done = '1' and prev(mir_keycnt_and) = '0' and prev(mir_keycnt_mask) = "0000000000" -> irp_joy = '0');

   -- [Joypad 安全性质 3] AND 模式下，上一拍若存在任意被掩码选中的按键未按下，本拍绝不触发 IRP_Joypad
   assert always (
      init_done = '1' and prev(mir_keycnt_and) = '1' and prev(and_mismatch) = '1' ->
      irp_joy = '0'
   );

   -- [Statemanager 安全性质 4] 存档与读档请求绝对互斥，绝不同拍同时置起
   assert always (not (req_save = '1' and req_load = '1'));

   -- [Statemanager 安全性质 5] 关机或下游忙时，绝不发出新的 save / load 请求
   assert always (init_done = '1' and (prev(gb_on) = '0' or prev(request_busy) = '1') ->
      req_save = '0' and req_load = '0');

   -- [Statemanager 安全性质 6] 发出非 rewind 的 save/load 请求时，地址严格落在对应槽位基址
   assert always (
      init_done = '1' and (req_save = '1' or req_load = '1') ->
      req_addr = C_SAVE_BASE + (prev(savestate_number) * C_SAVE_SIZE)
   );

   -- [可达覆盖] Witness 1: Joypad AND 模式命中；Witness 2: Statemanager 完成 save 与 load
   cover {cov_joy_and_irp = '1'};
   cover {cov_save_seen = '1' and cov_load_seen = '1'};

end architecture;
