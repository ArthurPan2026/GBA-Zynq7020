library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_gba_storage is end entity;
architecture bench of tb_gba_storage is
   signal clk100, merge_pixel_we_1, wr, rd, full, empty : std_logic := '0';
   signal pixelout_addr_1 : integer range 0 to 38399 := 0;
   signal merge_pixeldata_out_1 : std_logic_vector(14 downto 0);
   signal din, dout : std_logic_vector(127 downto 0);
   -- These two excerpts are checked against gba_gpu_drawer before simulation.
   type tPixelArray is array(natural range <>) of std_logic_vector(14 downto 0);
   signal history_main : tPixelArray(0 to 32767) := (others => (others => '0'));
   signal history_q : tPixelArray(0 to 3);
   signal history_bank : integer range 0 to 3 := 0;
   attribute ram_style : string;
   attribute ram_style of history_main : signal is "block";

   signal pixel_smooth : std_logic_vector(14 downto 0);
begin
   -- History is retained across blanking and software reset as before.
   process(clk100)
   begin
      if rising_edge(clk100) then
         history_bank <= 0;
         if pixelout_addr_1 < 32768 then
            history_q(0) <= history_main(pixelout_addr_1 mod 32768);
            if merge_pixel_we_1 = '1' then
               history_main(pixelout_addr_1 mod 32768) <= merge_pixeldata_out_1(14 downto 0);
            end if;
         else
            history_bank <= 1 + (pixelout_addr_1 mod 8192) / 2048;
         end if;
      end if;
   end process;
   history_tails: for b in 1 to 3 generate
      signal tail : tPixelArray(0 to 2047) := (others => (others => '0'));
      attribute ram_style of tail : signal is "block";
   begin
      process(clk100)
      begin
         if rising_edge(clk100) then
            if pixelout_addr_1 / 2048 = 15 + b then
               history_q(b) <= tail(pixelout_addr_1 mod 2048);
               if merge_pixel_we_1 = '1' then
                  tail(pixelout_addr_1 mod 2048) <= merge_pixeldata_out_1(14 downto 0);
               end if;
            end if;
         end if;
      end process;
   end generate;
   pixel_smooth <= history_q(history_bank);

   fifo : entity work.SyncFifo
      generic map(32, 128, 0, "distributed")
      port map(clk100, '0', din, wr, full, open, dout, rd, empty);
   process
      variable reference : tPixelArray(0 to 38399) := (others => (others => '0'));
      variable a : integer;
      variable x : unsigned(31 downto 0) := x"41c637ad";
      type queue is array(0 to 31) of std_logic_vector(127 downto 0);
      variable q : queue;
      variable first, used : integer := 0;
      variable push, pop : boolean;
   begin
      for i in 0 to 999999 loop
         x := x xor shift_left(x,13);
         x := x xor shift_right(x,17);
         x := x xor shift_left(x,5);
         a := to_integer(x(29 downto 0)) mod 38400;
         if i < 76800 then a := i mod 38400;
         elsif i < 153600 then a := 38399 - ((i-76800)/2);
         end if;
         pixelout_addr_1 <= a;
         merge_pixeldata_out_1 <= std_logic_vector(x(14 downto 0));
         if i < 38400 then merge_pixel_we_1 <= '1';
         elsif i < 76800 then merge_pixel_we_1 <= '0';
         else merge_pixel_we_1 <= x(31); end if;
         din <= std_logic_vector(x & (not x) & x & (not x));
         if i < 40 then wr <= '1'; rd <= '0';
         elsif i < 80 then wr <= '0'; rd <= '1';
         else wr <= x(10); rd <= x(0); end if;
         wait for 5 ns;
         assert (full='1') = (used=31) and (empty='1') = (used=0)
            report "FIFO flags" severity failure;
         push := wr='1' and used<31;
         pop := rd='1' and used>0;
         clk100 <= '1'; wait for 5 ns;
         assert pixel_smooth = reference(a)
            report "history mismatch " & integer'image(i) & " at " & integer'image(a) severity failure;
         if merge_pixel_we_1='1' then reference(a) := merge_pixeldata_out_1; end if;
         if pop then
            assert dout=q(first) report "FIFO order" severity failure;
            first := (first+1) mod 32;
            used := used-1;
         end if;
         if push then
            q((first+used) mod 32) := din;
            used := used+1;
         end if;
         clk100 <= '0';
      end loop;
      report "TEST_PASS: 1000000 history and cheat FIFO cycles" severity note;
      wait;
   end process;
end architecture;
