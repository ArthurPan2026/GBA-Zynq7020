-- Verify the memory-visible end marker used by the PS. A sampled
-- bus_out_active is allowed to be low while a snapshot is in progress.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.pProc_bus_gba.all;

entity tb_state_commit is end entity;

architecture sim of tb_state_commit is
    constant WORDS : natural := 16#18346#;
    constant BASE_WORD : natural := 16#1000000# + 2 * 16#20000#;
    signal clk, save, busy, enable, active, rnw, ack : std_logic := '0';
    signal internal, registers : proc_bus_gb_type := (
        (others => 'Z'), (others => 'Z'), (others => 'Z'), 'Z', 'Z', 'Z', "ZZ", "ZZZZ", 'Z');
    signal data : std_logic_vector(63 downto 0);
    signal address : std_logic_vector(25 downto 0);
    signal be : std_logic_vector(7 downto 0);
    signal source_enable, source_done : std_logic := '0';
    signal written, gaps, delay : natural := 0;
    signal committed : boolean := false;
begin
    clk <= not clk after 5 ns;
    internal.done <= '1';
    internal.Dout <= x"A5A50100";
    -- An MMIO write coincides with the single-cycle request. Both the
    -- request and the new register value must survive the same edge.
    registers.ena <= save;
    registers.rnw <= '0';
    registers.adr <= (others => '0');
    registers.bEna <= "1111";
    registers.Din <= x"55AACC33";
    source_done <= source_enable when rising_edge(clk);

    dut : entity work.gba_savestates
        generic map (Softmap_GBA_WRam_ADDR => 131072, Softmap_GBA_FLASH_ADDR => 0,
                     Softmap_GBA_EEPROM_ADDR => 32768)
        port map (clk100 => clk, gb_on => '1', reset => open, load_done => open,
                  increaseSSHeaderCount => '0', save => save, load => '0',
                  savestate_address => BASE_WORD, savestate_busy => busy, cpu_jump => '1',
                  internal_bus_out => internal, loading_savestate => open,
                  saving_savestate => open, sleep_savestate => open, bus_ena_in => '0',
                  gb_bus => registers, SAVE_BusAddr => open, SAVE_BusRnW => open,
                  SAVE_BusACC => open, SAVE_BusWriteData => open, SAVE_Bus_ena => source_enable,
                  SAVE_BusReadData => x"13572468", SAVE_BusReadDone => source_done,
                  bus_out_Din => data, bus_out_Dout => (others => '0'),
                  bus_out_Adr => address, bus_out_rnw => rnw, bus_out_ena => enable,
                  bus_out_active => active, bus_out_be => be, bus_out_done => ack);

    sink : process(clk)
        variable addr : natural;
    begin
        if rising_edge(clk) then
            ack <= '0';
            if busy = '1' and active = '0' and written > 0 and not committed then
                gaps <= gaps + 1;
            end if;
            if delay > 0 then
                assert enable = '0' and busy = '1' and active = '1'
                    report "TEST_FAIL: transfer dropped or overlapped" severity failure;
                if delay = 1 then ack <= '1'; end if;
                delay <= delay - 1;
            end if;
            if enable = '1' then
                addr := to_integer(unsigned(address));
                assert not committed and busy = '1' and active = '1' and rnw = '0'
                    report "TEST_FAIL: unexpected access after commit" severity failure;
                if addr = BASE_WORD+2+68 then
                    assert data(31 downto 0) = x"55AACC33"
                        report "TEST_FAIL: simultaneous MMIO write lost" severity failure;
                end if;
                if addr = BASE_WORD then
                    assert written = WORDS-2 and be = x"F0" and
                           unsigned(data(63 downto 32)) = WORDS
                        report "TEST_FAIL: early or invalid completion marker" severity failure;
                    committed <= true;
                    delay <= 37;
                else
                    assert addr = BASE_WORD + 2 + written and be = x"FF" and written < WORDS-2
                        report "TEST_FAIL: missing, repeated or out-of-range payload beat" severity failure;
                    written <= written + 2;
                    delay <= 1 + ((written / 2) mod 7);
                end if;
            end if;
        end if;
    end process;

    stimulus : process
    begin
        wait until rising_edge(clk) and busy = '0';
        save <= '1';
        wait until rising_edge(clk);
        save <= '0';
        wait for 1 ns;
        assert busy = '1' report "TEST_FAIL: simultaneous save request lost" severity failure;
        wait until rising_edge(clk) and busy = '0';
        wait for 150 ns;
        assert committed and written = WORDS-2 and gaps > 0 and delay = 0
            report "TEST_FAIL: missing commit or no bus activity gaps" severity failure;
        report "STATE_COMMIT_PASS payload_words=" & integer'image(written) &
               " inactive_cycles=" & integer'image(gaps) severity note;
        report "TEST_PASS: tb_state_commit" severity note;
        finish;
    end process;

    watchdog : process
    begin
        wait for 30 ms;
        assert false report "TEST_FAIL: state commit timeout" severity failure;
        wait;
    end process;
end architecture;
