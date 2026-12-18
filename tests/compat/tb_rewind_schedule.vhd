-- Board-rate integration check. The two instantiated DUTs use production generics.
-- A synthetic CPU retires three cycles per accepted step. A DDR model holds
-- busy for a realistic save interval, without simulating cartridge contents.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_rewind_schedule is
end entity;

architecture test of tb_rewind_schedule is
   constant USER_BASE : natural := 16#01000000#;
   constant RING_BASE : natural := 16#01400000#;
   constant STRIDE    : natural := 16#00020000#;
   constant NORMAL    : natural := 16384;
   constant FRAME     : natural := 280896;
   signal clk, armed, busy, vblank, manual : std_logic := '0';
   signal step, active, tick, missing, enough, wr, rd, asleep : std_logic;
   signal addr : integer;
   signal lead : natural range 0 to 524287;
   signal valid : std_logic;
begin
   clk <= not clk after 5 ns;
   valid <= step and not busy;
   pacing : entity work.gba_snapshot_pacer
      port map (clk, '1', '0', '1', '0', busy, armed, '0',
                std_logic_vector(to_unsigned(NORMAL, 16)), to_unsigned(3, 8),
                valid, step, active, tick, missing, enough, lead);
   capture : entity work.gba_statemanager
      generic map (USER_BASE, RING_BASE)
      port map (clk, '1', armed, '0', 7, manual, '0', asleep, vblank,
                wr, rd, addr, busy, enough);
   process
      variable cycles, balance, ret, targets, div, next_frame, delay : natural := 0;
      variable sequence_no, started, last, expected, prev_addr : natural := 0;
      variable clock_due, boundary, ready : boolean;
   begin
      next_frame := FRAME;
      loop
         wait until rising_edge(clk);
         cycles := cycles + 1;
         clock_due := ret /= 0 and div = 5;
         if clock_due then
            targets := targets + 1;
            div := 0;
         elsif ret /= 0 then
            div := div + 1;
         end if;
         if valid = '1' then ret := ret + 3; end if;
         assert ret >= targets report "TEST_FAIL: insufficient work" severity failure;
         balance := ret - targets;
         boundary := vblank = '1';
         ready := enough = '1';
         vblank <= '0';
         if ret >= next_frame then
            vblank <= '1';
            next_frame := next_frame + FRAME;
         end if;
         wait for 1 ns;
         assert (tick = '1') = clock_due and missing = '0' and balance = lead
            report "TEST_FAIL: /6 accounting while busy" severity failure;
         assert rd = '0' and asleep = '0' and lead <= 327690 severity failure;
         if cycles = 60000 then
            assert lead >= NORMAL-2 and lead <= NORMAL+6 severity failure;
            armed <= '1';
         end if;
         manual <= '0';
         if delay > 0 then
            assert wr = '0' and addr = prev_addr report "TEST_FAIL: busy overlap" severity failure;
            if sequence_no = 1 and delay = 34567 then
               manual <= '1'; -- PS slot 7 is queued during the ring write.
            end if;
            delay := delay - 1;
            if delay = 0 then
               busy <= '0';
               if sequence_no = 3 then
                  armed <= '0';
                  last := cycles;
               end if;
            else
               busy <= '1';
            end if;
         elsif wr = '1' then
            sequence_no := sequence_no + 1;
            assert boundary and ready and armed = '1'
               report "TEST_FAIL: capture outside safe window" severity failure;
            case sequence_no is
               when 1 => expected := RING_BASE;
               when 2 => expected := USER_BASE + 7*STRIDE;
               when 3 => expected := RING_BASE + STRIDE;
               when others => report "TEST_FAIL: extra write" severity failure;
            end case;
            assert addr = expected report "TEST_FAIL: wrong destination" severity failure;
            report "SAVE sequence=" & integer'image(sequence_no) &
                   " tick=" & integer'image(cycles) & " lead=" & integer'image(lead);
            prev_addr := addr;
            started := cycles;
            delay := 6*260000 + 1;
         elsif last /= 0 and lead <= NORMAL+6 then
            assert sequence_no = 3 and cycles > started+6*260000 and lead > 0 severity failure;
            report "SCHEDULE_PASS ring=2 checkpoint=1 missed=0 normal=16384 retired=" &
                   integer'image(ret) & " target=" & integer'image(targets) &
                   " lead=" & integer'image(lead);
            report "TEST_PASS: tb_rewind_schedule";
            finish;
         end if;
         assert cycles < 360000000 report "TEST_FAIL: schedule watchdog" severity failure;
      end loop;
   end process;
end architecture;
