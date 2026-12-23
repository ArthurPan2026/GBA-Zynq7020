--------------------------------------------------------------------------------
-- @file gba_statemanager.vhd
-- @module-contract
-- 职责: 状态寄存器访问调度器，为 savestate 子系统提供统一编号读写窗口。
-- 上游: GBA core 内部总线/寄存器/状态信号。
-- 下游: 相邻 CPU/GPU/APU/DMA/memorymux 子系统。
-- 时钟域: clk100/clk 等，具体以 entity 端口命名为准。
-- 复位: 低有效复位 rst_n 或 core 内部复位信号，按模块端口定义生效。
-- 关键协议: 模块内部 valid/ready、写使能、读有效或单拍脉冲按端口命名和相邻状态机消费关系传递。
-- 设计注意点: 承担 MiSTer GBA core 中一个局部硬件职责，并通过内部总线与其它子模块协作；本注释只解释设计意图，不改变 RTL/XDC 功能。
--------------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all;     

entity gba_statemanager is
   generic
   (
      Softmap_SaveState_ADDR   : integer; -- count:  524288    -- 512 Kbyte Data for Savestate
      Softmap_Rewind_ADDR      : integer;
      TIME_CAPTURE             : positive := 100000000;
      TIME_REWIND              : positive := 50000000;
      FRAME_TIMEOUT            : positive := 4194304;
      CREDIT_TIMEOUT           : positive := 134217728
   );
   port 
   (
      clk100              : in    std_logic; 
      gb_on               : in    std_logic;

      rewind_on           : in    std_logic;
      rewind_active       : in    std_logic;
      
      savestate_number    : in    integer;
      save                : in    std_logic;  
      load                : in    std_logic;
      
      sleep_rewind        : out   std_logic := '0';
      vsync               : in    std_logic;  
      
      request_savestate   : out   std_logic := '0';
      request_loadstate   : out   std_logic := '0';
      request_address     : out   integer;
      request_busy        : in    std_logic;
      save_ready          : in    std_logic := '1'
   );
end entity;

architecture arch of gba_statemanager is

   constant SAVESTATESIZE : integer := 16#20000#; -- 131072 Dwords = 512kbyte
   constant REWIND_COUNT  : integer := 64;
   signal since_vblank   : natural range 0 to FRAME_TIMEOUT := 0;
   signal since_save     : natural range 0 to CREDIT_TIMEOUT := 0;
   signal issued         : std_logic := '0';

   signal save_1         : std_logic := '0';
   signal load_1         : std_logic := '0';
   signal save_buffer    : std_logic := '0';
   signal load_buffer    : std_logic := '0';
   
   signal rewind_enabled : std_logic := '0';
   signal rewind_load_next : std_logic := '0';
   
   signal timer_rewind   : integer range 0 to TIME_CAPTURE := 0;
   signal rewind_slow    : integer range 0 to TIME_REWIND := 0;
   signal savestatecount : integer range 0 to REWIND_COUNT := 0;
   signal savestatepos   : integer range 0 to REWIND_COUNT - 1 := 0;
   
   signal vsync_counter  : integer range 0 to 2 := 0;

begin 
   
   -- Issue only at a display boundary. Once a request has left the
   -- scheduler the downstream FSM needs a clock to assert busy. Its DDR
   -- address must stay fixed for that entire transaction.
   process(clk100)
      variable frame_boundary, can_save : boolean;
   begin
      if rising_edge(clk100) then
         request_savestate <= '0';
         request_loadstate <= '0';
         issued <= '0';
         sleep_rewind <= '0';
         save_1 <= save;
         load_1 <= load;
         if gb_on = '0' then
            save_buffer <= '0';
            load_buffer <= '0';
            rewind_enabled <= '0';
            rewind_load_next <= '0';
            timer_rewind <= 0;
            rewind_slow <= 0;
            vsync_counter <= 0;
            since_vblank <= 0;
            since_save <= 0;
            savestatecount <= 0;
            savestatepos <= 0;
         else
            -- A stalled display must still be recoverable by a manual load.
            frame_boundary := vsync = '1' or since_vblank = FRAME_TIMEOUT;
            can_save := rewind_on = '0' or save_ready = '1' or since_save = CREDIT_TIMEOUT;
            if vsync = '1' then
               since_vblank <= 0;
            elsif since_vblank < FRAME_TIMEOUT then
               since_vblank <= since_vblank+1;
            end if;
            if rewind_on = '0' or rewind_active = '1' or request_busy = '1' then
               since_save <= 0;
            elsif since_save < CREDIT_TIMEOUT then
               since_save <= since_save+1;
            end if;

            if save = '1' and save_1 = '0' then
               save_buffer <= '1';
            end if;
            if load = '1' and load_1 = '0' then
               load_buffer <= '1';
            end if;
            if rewind_on = '0' then
               rewind_enabled <= '0';
               timer_rewind <= 0;
            elsif rewind_active = '1' then
               timer_rewind <= 0;
            elsif timer_rewind < TIME_CAPTURE then
               timer_rewind <= timer_rewind+1;
            end if;

            -- Count boundaries after the press, never stop mid-raster
            -- because a pair of VBlanks happened before R3 was pressed.
            if rewind_on = '0' or rewind_active = '0' then
               rewind_slow <= 0;
               vsync_counter <= 0;
               rewind_load_next <= '0';
            else
               if rewind_slow < TIME_REWIND then
                  rewind_slow <= rewind_slow+1;
               end if;
               if vsync_counter < 2 and vsync = '1' then
                  vsync_counter <= vsync_counter+1;
               elsif vsync_counter = 2 and request_busy = '0' and
                     save_buffer = '0' and load_buffer = '0' then
                  sleep_rewind <= '1';
               end if;
            end if;

            if request_busy = '0' and issued = '0' then
               if load_buffer = '1' and frame_boundary then
                  request_address <= Softmap_SaveState_ADDR + (savestate_number * SAVESTATESIZE);
                  request_loadstate <= '1';
                  issued <= '1';
                  load_buffer <= '0';
               elsif save_buffer = '1' and frame_boundary and
                     (can_save or rewind_active = '1') then
                  request_address <= Softmap_SaveState_ADDR + (savestate_number * SAVESTATESIZE);
                  request_savestate <= '1';
                  issued <= '1';
                  save_buffer <= '0';
                  since_save <= 0;
               elsif rewind_on = '1' and rewind_active = '1' and rewind_enabled = '1' then
                  if rewind_load_next = '1' then
                     request_address <= Softmap_Rewind_ADDR + (savestatepos * SAVESTATESIZE);
                     request_loadstate <= '1';
                     issued <= '1';
                     rewind_load_next <= '0';
                     vsync_counter <= 0;
                  elsif rewind_slow = TIME_REWIND and
                        (vsync_counter = 2 or since_vblank = FRAME_TIMEOUT) then
                     if savestatecount > 1 then
                        savestatecount <= savestatecount-1;
                        if savestatepos > 0 then
                           savestatepos <= savestatepos-1;
                        else
                           savestatepos <= REWIND_COUNT-1;
                        end if;
                        rewind_load_next <= '1';
                     end if;
                     rewind_slow <= 0;
                  end if;
               elsif rewind_on = '1' and rewind_active = '0' and vsync = '1' and can_save and
                     save_buffer = '0' and load_buffer = '0' and
                     (rewind_enabled = '0' or timer_rewind = TIME_CAPTURE) then
                  request_savestate <= '1';
                  issued <= '1';
                  timer_rewind <= 0;
                  since_save <= 0;
                  if rewind_enabled = '0' then
                     request_address <= Softmap_Rewind_ADDR;
                     rewind_enabled <= '1';
                     savestatecount <= 1;
                     savestatepos <= 1;
                  else
                     request_address <= Softmap_Rewind_ADDR + (savestatepos * SAVESTATESIZE);
                     if savestatecount < REWIND_COUNT then
                        savestatecount <= savestatecount+1;
                     end if;
                     if savestatepos < REWIND_COUNT-1 then
                        savestatepos <= savestatepos+1;
                     else
                        savestatepos <= 0;
                     end if;
                  end if;
               end if;
            end if;
         end if;
      end if;
   end process;
  

end architecture;

-- The game can run ahead of real time only by retiring cycles. During a
-- snapshot the divider keeps ticking and spends exactly one credit per tick.
-- Keep this block with the state scheduler so the same RTL can be simulated
-- without a CPU, a memory controller or a generated Vivado block design.
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity gba_snapshot_pacer is
   generic (
      DIVISOR        : positive := 6;
      RAMP_TICKS     : positive := 8192;
      RAMP_CYCLES    : positive := 32;
      SAVE_THRESHOLD : positive := 311296;
      LEAD_LIMIT     : positive := 327680
   );
   port (
      clk100, gb_on, reset, locked, turbo, paused : in std_logic;
      rewind_on, rewind_active : in std_logic;
      precalc : in std_logic_vector(15 downto 0);
      retired : in unsigned(7 downto 0);
      retired_valid : in std_logic;
      step, started, target, missing, save_ready : out std_logic := '0';
      ahead : out natural range 0 to 524287;
      freeze_time : in std_logic := '0'
   );
end entity;

architecture rtl of gba_snapshot_pacer is
   signal active : std_logic := '0';
   signal divider : natural range 0 to DIVISOR-1 := 0;
   signal lead : natural range 0 to 524287 := 0;
   signal ramp : natural range 0 to RAMP_TICKS-1 := 0;
   signal ceiling : natural range 0 to 524287 := 0;
   signal ramping : std_logic := '0';
begin
   assert SAVE_THRESHOLD <= LEAD_LIMIT and LEAD_LIMIT < 524287-1024
      report "Invalid save credit limits" severity failure;

   ahead <= lead;
   started <= active;
   process(clk100)
      variable balance : natural range 0 to 524287;
      variable normal : natural range 0 to 65535;
   begin
      if rising_edge(clk100) then
         normal := to_integer(unsigned(precalc));
         missing <= '0';
         target <= '0';
         if gb_on = '0' or reset = '1' then
            active <= '0';
            divider <= 0;
            lead <= 0;
         else
            balance := lead;
            if retired_valid = '1' then
               balance := balance + to_integer(retired);
               active <= '1';
            end if;
            if active = '1' and freeze_time = '0' then
               if divider = DIVISOR-1 then
                  divider <= 0;
                  target <= '1';
                  if balance > 0 then
                     balance := balance-1;
                  else
                     missing <= '1';
                  end if;
               else
                  divider <= divider+1;
               end if;
            end if;
            if locked = '1' then
               lead <= balance;
            else
               lead <= 0;
            end if;
         end if;

         -- These registers govern issuance only. They never add credits or
         -- inhibit measurement, even while the state DMA has stopped the CPU.
         if gb_on = '0' or reset = '1' or locked = '0' or turbo = '1' or
            rewind_active = '1' or (rewind_on = '0' and ramping = '0') then
            ramp <= 0;
            ceiling <= normal;
            ramping <= '0';
         elsif ramp < RAMP_TICKS-1 then
            ramp <= ramp+1;
         else
            ramp <= 0;
            if rewind_on = '1' then
               ramping <= '1';
               if lead >= LEAD_LIMIT-RAMP_CYCLES then
                  ceiling <= LEAD_LIMIT;
               elsif lead < normal then
                  ceiling <= normal+RAMP_CYCLES;
               else
                  ceiling <= lead+RAMP_CYCLES;
               end if;
            elsif lead > normal+RAMP_CYCLES then
               ceiling <= lead-RAMP_CYCLES;
            else
               ceiling <= normal;
               ramping <= '0';
            end if;
         end if;
         save_ready <= '0';
         if locked = '0' or turbo = '1' or lead >= SAVE_THRESHOLD then
            save_ready <= '1';
         end if;
         step <= '0';
         if paused = '0' and (locked = '0' or turbo = '1' or
            (ramping = '0' and lead < normal) or
            (ramping = '1' and lead < ceiling)) then
            step <= '1';
         end if;
      end if;
   end process;
end architecture;






library IEEE;
use IEEE.std_logic_1164.all;

-- Acquire a snapshot-compatible boundary, then wait out outstanding memory.
entity gba_pause_boundary is
   port (
      clk, enabled, request, boundary, dma, maintenance : in std_logic;
      issue, completion, retired : in std_logic;
      hold, acknowledged : out std_logic
   );
end entity;

architecture rtl of gba_pause_boundary is
   signal locked, outstanding : std_logic := '0';
   signal quiet : natural range 0 to 100 := 0;
begin
   hold <= locked;
   acknowledged <= '1' when quiet = 100 else '0';
   process(clk)
   begin
      if rising_edge(clk) then
         if enabled = '0' then
            outstanding <= '0';
         elsif issue = '1' then
            outstanding <= '1';
         elsif completion = '1' then
            outstanding <= '0';
         end if;
         if enabled = '0' or request = '0' then
            locked <= '0';
            quiet <= 0;
         elsif locked = '0' then
            if boundary = '1' and dma = '0' and maintenance = '0' then
               locked <= '1';
            end if;
         elsif quiet < 100 then
            if dma = '1' then
               -- Let a newly triggered DMA drain, then reacquire.
               locked <= '0';
               quiet <= 0;
            elsif issue = '1' or outstanding = '1' or retired = '1' then
               quiet <= 0;
            else
               quiet <= quiet + 1;
            end if;
         end if;
      end if;
   end process;
end architecture;
