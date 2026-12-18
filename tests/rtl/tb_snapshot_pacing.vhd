-- Verify the real scheduler and cycle accounting without a game image.
-- Set FULL_RATE=true for the unscaled 100 MHz pacing parameters.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_snapshot_pacing is
   generic (FULL_RATE : boolean := false);
end entity;

architecture sim of tb_snapshot_pacing is
   function rate return natural is
   begin
      if FULL_RATE then return 8192; end if;
      return 128;
   end function;
   constant USER_BASE : integer := 16#01000000#;
   constant RING_BASE : integer := 16#01400000#;
   constant STRIDE : integer := 16#20000#;
   signal clk, enable, reset, paused, armed, held : std_logic := '0';
   signal locked : std_logic := '1';
   signal step, active, target, missing, ready : std_logic;
   signal retired : unsigned(7 downto 0);
   signal valid : std_logic;
   signal lead : natural range 0 to 524287;
   signal on_s, rewind, r3, busy, sof, credit, save, load : std_logic := '0';
   signal pause_r3, do_save, do_load : std_logic;
   signal location : integer;
   signal scheduled : boolean := false;
begin
   clk <= not clk after 5 ns;
   retired <= to_unsigned(3,8);
   valid <= step and enable and not paused;
   pacer : entity work.gba_snapshot_pacer
      generic map (RAMP_TICKS => rate)
      port map (clk, enable, reset, locked, '0', paused, armed, held, x"1000",
                retired, valid, step, active, target, missing, ready, lead);
   scheduler : entity work.gba_statemanager
      generic map (USER_BASE, RING_BASE, 6, 9, 40, 70)
      port map (clk, on_s, rewind, r3, 3, save, load, pause_r3, sof,
                do_save, do_load, location, busy, credit);

   transactions : process
      procedure tick is
      begin
         wait until rising_edge(clk);
         wait for 1 ns;
         assert not (do_save = '1' and do_load = '1')
            report "TEST_FAIL: overlapping requests" severity failure;
         if busy = '1' then
            assert do_save = '0' and do_load = '0'
               report "TEST_FAIL: busy collision" severity failure;
         end if;
      end procedure;
      procedure finish_request(address : integer) is
      begin
         -- Busy is delayed one cycle, just like the real save FSM.
         tick;
         assert do_save = '0' and do_load = '0' and location = address severity failure;
         busy <= '1';
         for j in 1 to 9 loop
            tick;
            assert location = address report "TEST_FAIL: slot address changed while busy" severity failure;
         end loop;
         busy <= '0';
      end procedure;
   begin
      tick;
      on_s <= '1';
      rewind <= '1';
      sof <= '1';
      for j in 1 to 5 loop tick; assert do_save = '0' severity failure; end loop;
      sof <= '0'; credit <= '1';
      tick; assert do_save = '0' severity failure;
      for i in 0 to 66 loop
         sof <= '1'; tick;
         assert do_save = '1' and location = RING_BASE+(i mod 64)*STRIDE
            report "TEST_FAIL: ring capture or wrap" severity failure;
         if i = 3 then save <= '1'; end if;
         finish_request(RING_BASE+(i mod 64)*STRIDE);
         if i = 3 then
            save <= '0'; sof <= '0'; tick;
            assert do_save = '0' severity failure;
            sof <= '1'; tick;
            assert do_save = '1' and location = USER_BASE+3*STRIDE
               report "TEST_FAIL: queued manual save lost" severity failure;
            finish_request(USER_BASE+3*STRIDE);
         end if;
      end loop;
      -- All preceding VBlanks must be ignored on the first R3 press.
      sof <= '0'; r3 <= '1'; tick; tick;
      assert pause_r3 = '0' severity failure;
      sof <= '1'; tick; tick; sof <= '0'; tick;
      assert pause_r3 = '1' severity failure;
      for j in 1 to 20 loop
         tick;
         exit when do_load = '1';
      end loop;
      assert do_load = '1' and location = RING_BASE+2*STRIDE severity failure;
      finish_request(RING_BASE+2*STRIDE);
      r3 <= '0'; rewind <= '0'; credit <= '0'; tick;
      assert pause_r3 = '0' severity failure;
      -- A frozen raster is allowed to time out for a manual restore.
      sof <= '1'; tick; sof <= '0'; load <= '1'; tick; load <= '0';
      for i in 1 to 40 loop tick; exit when do_load = '1'; end loop;
      assert do_load = '1' and location = USER_BASE+3*STRIDE severity failure;
      finish_request(USER_BASE+3*STRIDE);
      -- A command buffered for the previous ROM must not reach the next ROM.
      busy <= '1'; save <= '1'; tick;
      on_s <= '0'; save <= '0'; tick;
      on_s <= '1'; busy <= '0'; sof <= '1'; tick;
      assert do_save = '0' and do_load = '0' severity failure;
      report "RING_PASS writes=67 rollover=1 manual=1 restore=1" severity note;
      scheduled <= true;
      wait;
   end process;

   accounting : process
      variable work_done, due, missed, divider : natural := 0;
      variable previous : natural;
      variable started : boolean := false;
      procedure cycle is
         variable consume : boolean;
      begin
         wait until rising_edge(clk);
         -- Reference the CPU bus directly and generate the independent /6 tick.
         consume := started and divider = 5;
         if consume then divider := 0;
         elsif started then divider := divider+1; end if;
         if valid = '1' then
            work_done := work_done + to_integer(retired);
            started := true;
         end if;
         if consume then due := due+1; end if;
         wait for 1 ns;
         assert (target = '1') = consume report "TEST_FAIL: target gated or duplicated" severity failure;
         if missing = '1' then
            assert consume and work_done+missed < due report "TEST_FAIL: false miss" severity failure;
            missed := missed+1;
         end if;
         assert work_done+missed = due+lead
            report "TEST_FAIL: invented or discarded credits" severity failure;
      end procedure;
   begin
      enable <= '1';
      for i in 1 to 30000 loop cycle; end loop;
      assert active = '1' and lead >= 4094 and lead <= 4105 and missed = 0 severity failure;
      armed <= '1';
      for i in 1 to rate*11000 loop
         cycle;
         exit when ready = '1';
      end loop;
      assert ready = '1' and lead >= 311296 and lead <= 327690 severity failure;
      previous := lead;
      paused <= '1';
      for i in 1 to 6*260000 loop cycle; end loop;
      assert missed = 0 and lead = previous-260000
         report "TEST_FAIL: DMA stall not covered by earned lead" severity failure;
      -- Deliberately overrun the available lead. The miss counter must move.
      for i in 1 to 6*(lead+257) loop cycle; end loop;
      assert lead = 0 and missed = 257 report "TEST_FAIL: overrun not reported" severity failure;
      paused <= '0';
      for i in 1 to rate*11500 loop cycle; exit when ready = '1'; end loop;
      assert ready = '1' severity failure;
      armed <= '0';
      -- An accelerated refill interval can be shorter than 32 real /6
      -- ticks. Draining 311296 credits still needs at least 1867776 clocks.
      for i in 1 to rate*13000+6*327680 loop cycle; exit when lead <= 4105; end loop;
      assert lead <= 4105 and lead > 0 and missed = 257
         report "TEST_FAIL: ramp down lead=" & integer'image(lead) &
                " misses=" & integer'image(missed) severity failure;
      locked <= '0'; wait until rising_edge(clk); wait for 1 ns;
      assert lead = 0 and step = '1' severity failure;
      reset <= '1'; wait until rising_edge(clk); wait for 1 ns;
      assert active = '0' and lead = 0 and scheduled severity failure;
      report "PACING_PASS retired=" & integer'image(work_done) & " target=" &
             integer'image(due) & " forced_miss=" & integer'image(missed) severity note;
      report "TEST_PASS: tb_snapshot_pacing" severity note;
      finish;
   end process;
end architecture;
