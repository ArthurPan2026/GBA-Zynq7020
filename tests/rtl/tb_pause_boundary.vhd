library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_pause_boundary is end;
architecture test of tb_pause_boundary is
   signal clk, enabled, req, edge, dma, busy, issue, done, retire, held, ack : std_logic := '0';
   signal step, target, missing : std_logic;
   signal lead : natural range 0 to 524287;
begin
   clk <= not clk after 5 ns;
   dut : entity work.gba_pause_boundary
      port map(clk,enabled,req,edge,dma,busy,issue,done,retire,held,ack);
   pacer : entity work.gba_snapshot_pacer
      port map(clk100=>clk, gb_on=>enabled, reset=>'0', locked=>'1', turbo=>'0',
               paused=>held, freeze_time=>held, rewind_on=>'0', rewind_active=>'0',
               precalc=>x"0100", retired=>to_unsigned(64,8), retired_valid=>retire,
               step=>step, started=>open, target=>target, missing=>missing,
               save_ready=>open, ahead=>lead);
   process
      procedure tick(n : positive := 1) is
      begin
         for i in 1 to n loop wait until falling_edge(clk); end loop;
      end;
      variable credit : natural;
   begin
      tick(2);
      enabled <= '1'; req <= '1'; retire <= '1'; tick; retire <= '0';
      tick(10); assert held='0' severity failure;
      busy <= '1'; edge <= '1'; tick; assert held='0' severity failure;
      busy <= '0'; tick; assert held='1' severity failure;
      dma <= '1'; tick; assert held='0' severity failure;
      dma <= '0'; issue <= '1'; tick; issue <= '0'; edge <= '0';
      tick(150); assert ack='0' and held='1' severity failure;
      done <= '1'; tick; done <= '0'; tick(99); assert ack='0' severity failure;
      tick; assert ack='1' and step='0' severity failure;
      credit := lead;
      busy <= '1';
      for i in 1 to 500 loop
         tick; assert lead=credit and ack='1' and step='0' and target='0' and missing='0' severity failure;
      end loop;
      busy <= '0'; req <= '0'; tick(2); assert step='1' and ack='0' severity failure;
      req <= '1'; edge <= '1'; tick(20); enabled <= '0'; tick;
      assert ack='0' and held='0' severity failure;
      report "TEST_PASS tb_pause_boundary";
      std.env.finish;
   end process;
end;
