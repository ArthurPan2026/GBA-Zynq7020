--------------------------------------------------------------------------------
-- @file gba_top.vhd
-- @module-contract
-- 职责: MiSTer GBA core 顶层，整合 CPU/GPU/APU/DMA/存储/外设和 savestate 接口。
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

library MEM;

use work.pProc_bus_gba.all;
use work.pReg_savestates.all;

entity gba_top is
   generic
   (
      native_wram_be : boolean := false;
      Softmap_GBA_Gamerom_ADDR : integer; -- count: 8388608    -- 32 Mbyte Data for GameRom
      Softmap_GBA_WRam_ADDR    : integer; -- count:   65536    -- 256 Kbyte Data for GBA WRam Large
      Softmap_GBA_FLASH_ADDR   : integer; -- count:  131072    -- 128/512 Kbyte Data for GBA Flash
      Softmap_GBA_EEPROM_ADDR  : integer; -- count:    8192    -- 8/32 Kbyte Data for GBA EEProm
      Softmap_SaveState_ADDR   : integer; -- count:  524288    -- 512 Kbyte Data for Savestate 
      Softmap_Rewind_ADDR      : integer; -- count:  524288*64 -- 64*512 Kbyte Data for Savestates
      is_simu                  : std_logic := '0';
      turbosound               : std_logic  -- sound buffer to play sound in turbo mode without sound pitched up
   );
   port 
   (
      clk100                : in     std_logic;  
      -- settings                 
      pause_req             : in std_logic := '0';
      paused_ack            : out std_logic;
      GBA_on                : in     std_logic;  -- switching from off to on = reset
      GBA_lockspeed         : in     std_logic;  -- 1 = 100% speed, 0 = max speed
      GBA_cputurbo          : in     std_logic;  -- 1 = cpu free running, all other 16 mhz
      GBA_flash_1m          : in     std_logic;  -- 1 when string "FLASH1M_V" is anywhere in gamepak
      CyclePrecalc          : in     std_logic_vector(15 downto 0); -- 100 seems to be ok to keep fullspeed for all games
      Underclock            : in     std_logic_vector(1 downto 0);
      MaxPakAddr            : in     std_logic_vector(24 downto 0); -- max byte address that will contain data, required for buggy games that read behind their own memory, e.g. zelda minish cap
      PerfEvents            : out std_logic_vector(23 downto 0) := (others => '0');
      CyclesMissing         : buffer std_logic_vector(31 downto 0); -- debug only for speed measurement, keep open
      CyclesVsyncSpeed      : out    std_logic_vector(31 downto 0); -- debug only for speed measurement, keep open
      SramFlashEnable       : in     std_logic;
      Sram32KMirrorTest     : in     std_logic;
      memory_remap          : in     std_logic;
      increaseSSHeaderCount : in     std_logic;
      save_state            : in     std_logic;
      load_state            : in     std_logic;
      interframe_blend      : in     std_logic_vector(1 downto 0); -- 0 = off, 1 = blend, 2 = 30hz
      maxpixels             : in     std_logic;                    -- limit pixels per line
      shade_mode            : in     std_logic_vector(2 downto 0); -- 0 = off, 1..4 modes
      hdmode2x_bg           : in     std_logic;
      hdmode2x_obj          : in     std_logic;
      specialmodule         : in     std_logic;                    -- 0 = off, 1 = use gamepak GPIO Port at address 0x080000C4..0x080000C8
      solar_in              : in     std_logic_vector(2 downto 0);
      tilt                  : in     std_logic;                    -- 0 = off, 1 = use tilt at address 0x0E008200, 0x0E008300, 0x0E008400, 0x0E008500
      rewind_on             : in     std_logic;
      rewind_active         : in     std_logic;
      savestate_number      : in     integer;
      -- RTC
      RTC_timestampNew      : in     std_logic;                     -- new current timestamp from system
      RTC_timestampIn       : in     std_logic_vector(31 downto 0); -- timestamp in seconds, current time
      RTC_timestampSaved    : in     std_logic_vector(31 downto 0); -- timestamp in seconds, saved time
      RTC_savedtimeIn       : in     std_logic_vector(41 downto 0); -- time structure, loaded
      RTC_saveLoaded        : in     std_logic;                     -- must be 0 when loading new game, should go and stay 1 when RTC was loaded and values are valid
      RTC_timestampOut      : out    std_logic_vector(31 downto 0); -- timestamp to be saved
      RTC_savedtimeOut      : out    std_logic_vector(41 downto 0); -- time structure to be saved
      RTC_inuse             : out    std_logic := '0';              -- will indicate that RTC is in use and should be saved on next saving
      -- cheats
      cheat_clear           : in     std_logic;
      cheats_enabled        : in     std_logic;
      cheat_on              : in     std_logic;
      cheat_in              : in     std_logic_vector(127 downto 0);
      cheats_active         : out    std_logic := '0';
      -- sdram interface
      sdram_read_ena        : out    std_logic;                     -- triggered once for read request 
      sdram_read_done       : in     std_logic := '0';              -- must be triggered once when sdram_read_data is valid after last read
      sdram_read_addr       : out    std_logic_vector(24 downto 0); -- all addresses are DWORD addresses!
      sdram_read_data       : in     std_logic_vector(31 downto 0); -- data from last request, valid when done = 1
      sdram_second_dword    : in     std_logic_vector(31 downto 0); -- second dword to be read for buffering/prefetch. Must be valid 1 cycle after done = 1
      -- other Memories           
      bus_out_be            : out std_logic_vector(3 downto 0) := "1111";
      bus_out_Din           : out    std_logic_vector(31 downto 0); -- data read from WRam Large, SRAM/Flash/EEPROM
      bus_out_Dout          : in     std_logic_vector(31 downto 0); -- data written to WRam Large, SRAM/Flash/EEPROM
      bus_out_Adr           : out    std_logic_vector(25 downto 0); -- all addresses are DWORD addresses!
      bus_out_rnw           : out    std_logic;                     -- read = 1, write = 0
      bus_out_ena           : out    std_logic;                     -- one cycle high for each action
      bus_out_done          : in     std_logic;                     -- should be one cycle high when write is done or read value is valid
      -- savestate           
      SAVE_out_Din          : out    std_logic_vector(63 downto 0); -- data read from savestate
      SAVE_out_Dout         : in     std_logic_vector(63 downto 0); -- data written to savestate
      SAVE_out_Adr          : out    std_logic_vector(25 downto 0); -- all addresses are DWORD addresses!
      SAVE_out_rnw          : out    std_logic;                     -- read = 1, write = 0
      SAVE_out_ena          : out    std_logic;                     -- one cycle high for each action
      SAVE_out_active       : out    std_logic;                     -- is high when access goes to savestate
      SAVE_out_be           : out    std_logic_vector(7 downto 0);
      SAVE_out_done         : in     std_logic;                     -- should be one cycle high when write is done or read value is valid
      -- Write to BIOS
      bios_wraddr           : in     std_logic_vector(11 downto 0) := (others => '0');
      bios_wrdata           : in     std_logic_vector(31 downto 0) := (others => '0');
      bios_wr               : in     std_logic := '0';
      -- save memory used
      save_eeprom           : out    std_logic;
      save_sram             : out    std_logic;
      save_flash            : out    std_logic;
      load_done             : out    std_logic;                     -- savestate successfully loaded
      -- Keys - all active high   
      KeyA                  : in     std_logic; 
      KeyB                  : in     std_logic;
      KeySelect             : in     std_logic;
      KeyStart              : in     std_logic;
      KeyRight              : in     std_logic;
      KeyLeft               : in     std_logic;
      KeyUp                 : in     std_logic;
      KeyDown               : in     std_logic;
      KeyR                  : in     std_logic;
      KeyL                  : in     std_logic;
      AnalogTiltX           : in     signed(7 downto 0);
      AnalogTiltY           : in     signed(7 downto 0);
      Rumble                : out    std_logic;
      -- debug interface          
      GBA_BusAddr           : in     std_logic_vector(27 downto 0);
      GBA_BusRnW            : in     std_logic;
      GBA_BusACC            : in     std_logic_vector(1 downto 0);
      GBA_BusWriteData      : in     std_logic_vector(31 downto 0);
      GBA_BusReadData       : out    std_logic_vector(31 downto 0);
      GBA_Bus_written       : in     std_logic;
      -- display data
      pixel_out_x           : out    integer range 0 to 239;
      pixel_out_y           : out    integer range 0 to 159;
      pixel_out_addr        : out    integer range 0 to 38399;       -- address for framebuffer 
      pixel_out_data        : out    std_logic_vector(17 downto 0);  -- RGB data for framebuffer 
      pixel_out_we          : out    std_logic;                      -- new pixel for framebuffer 
                                  
      largeimg_out_base     : out    std_logic_vector(31 downto 0) := x"38000000";            
      largeimg_out_addr     : buffer std_logic_vector(25 downto 0) := (others => '0');
      largeimg_out_data     : out    std_logic_vector(63 downto 0);
      largeimg_out_req      : out    std_logic := '0';
      largeimg_out_done     : in     std_logic;
      largeimg_newframe     : in     std_logic;
      largeimg_singlebuf    : in     std_logic;
      -- sound                             
      sound_out_left        : out    std_logic_vector(15 downto 0) := (others => '0');
      sound_out_right       : out    std_logic_vector(15 downto 0) := (others => '0');
      -- debug                    
      debug_cpu_pc          : out    std_logic_vector(31 downto 0);
      debug_cpu_mixed       : out    std_logic_vector(31 downto 0);
      debug_cpu_r0          : out    std_logic_vector(31 downto 0);
      debug_cpu_r1          : out    std_logic_vector(31 downto 0);
      debug_cpu_r2          : out    std_logic_vector(31 downto 0);
      debug_cpu_r4          : out    std_logic_vector(31 downto 0);
      debug_cpu_cpuset      : out    std_logic_vector(31 downto 0);
      debug_irq             : out    std_logic_vector(31 downto 0);
      debug_irq_ext         : out    std_logic_vector(31 downto 0);
      debug_dma             : out    std_logic_vector(31 downto 0);
      debug_mem             : out    std_logic_vector(31 downto 0);
      debug_vram_regs0      : out    std_logic_vector(31 downto 0);
      debug_vram_regs1      : out    std_logic_vector(31 downto 0);
      debug_vram_regs2      : out    std_logic_vector(31 downto 0);
      debug_vram_regs3      : out    std_logic_vector(31 downto 0);
      debug_vram_regs4      : out    std_logic_vector(31 downto 0);
      debug_vram_hits       : out    std_logic_vector(31 downto 0);
      debug_vram_ring0      : out    std_logic_vector(31 downto 0);
      debug_vram_ring1      : out    std_logic_vector(31 downto 0);
      debug_vram_ring2      : out    std_logic_vector(31 downto 0);
      debug_vram_ring3      : out    std_logic_vector(31 downto 0);
      debug_vram_dist0      : out    std_logic_vector(31 downto 0);
      debug_vram_dist1      : out    std_logic_vector(31 downto 0);
      debug_dma_tr0         : out    std_logic_vector(31 downto 0);
      debug_dma_tr1         : out    std_logic_vector(31 downto 0);
      debug_dma_tr2         : out    std_logic_vector(31 downto 0);
      debug_dma_tr3         : out    std_logic_vector(31 downto 0);
      debug_dma_tr4         : out    std_logic_vector(31 downto 0);
      debug_dma_tr5         : out    std_logic_vector(31 downto 0);
      debug_dma_tr6         : out    std_logic_vector(31 downto 0);
      debug_dma_tr7         : out    std_logic_vector(31 downto 0);
      debug_dma_tr8         : out    std_logic_vector(31 downto 0);
      debug_wait0           : out    std_logic_vector(31 downto 0);
      debug_wait1           : out    std_logic_vector(31 downto 0);
      debug_wait2           : out    std_logic_vector(31 downto 0);
      debug_wait3           : out    std_logic_vector(31 downto 0);
      -- 内部诊断端口：暴露关键控制信号到顶层用于硬件调试
      debug_internal        : out    std_logic_vector(31 downto 0)
   );
end entity;

architecture arch of gba_top is

   constant SPEEDDIV    : integer := 6;
   constant DEBUG_NOCPU : std_logic := '0';  

   -- debug
   signal debug_bus_active : std_logic := '0';
   
   signal debug_bus_Adr        : std_logic_vector(27 downto 0);
   signal debug_bus_rnw        : std_logic;
   signal debug_bus_ena        : std_logic;
   signal debug_bus_acc        : std_logic_vector(1 downto 0);
   signal debug_bus_dout       : std_logic_vector(31 downto 0);
   
   -- save states
   signal SAVE_BusAddr         : std_logic_vector(27 downto 0);
   signal SAVE_BusRnW          : std_logic;
   signal SAVE_BusACC          : std_logic_vector(1 downto 0);
   signal SAVE_BusWriteData    : std_logic_vector(31 downto 0);
   signal SAVE_Bus_ena         : std_logic;
   
   signal savestate_bus        : proc_bus_gb_type;
   signal reset                : std_logic;
   signal video_mem_clear_busy : std_logic;
   signal video_mem_clear_blocked : std_logic;
   signal loading_savestate    : std_logic;
   signal sleep_savestate      : std_logic;
   
   signal cpu_jump             : std_logic;
   
   signal savestate_savestate  : std_logic := '0';
   signal savestate_loadstate  : std_logic := '0';
   signal savestate_address    : integer;
   signal savestate_busy       : std_logic;
   
   signal sleep_rewind         : std_logic;
   
   -- cheats
   signal Cheats_BusAddr       : std_logic_vector(27 downto 0);
   signal Cheats_BusRnW        : std_logic;
   signal Cheats_BusACC        : std_logic_vector(1 downto 0);
   signal Cheats_BusWriteData  : std_logic_vector(31 downto 0);
   signal Cheats_Bus_ena       : std_logic := '0';
   
   signal sleep_cheats         : std_logic;
   
   -- wiring  
   signal cpu_bus_Adr          : std_logic_vector(31 downto 0);
   signal cpu_bus_rnw          : std_logic;
   signal cpu_bus_ena          : std_logic;
   signal cpu_bus_acc          : std_logic_vector(1 downto 0);
   signal cpu_bus_dout         : std_logic_vector(31 downto 0);
   signal cpu_bus_din          : std_logic_vector(31 downto 0);
   signal cpu_bus_done         : std_logic;
   
   signal dma_bus_Adr          : std_logic_vector(27 downto 0);
   signal dma_bus_rnw          : std_logic;
   signal dma_bus_ena          : std_logic;
   signal dma_bus_acc          : std_logic_vector(1 downto 0);
   signal dma_bus_dout         : std_logic_vector(31 downto 0);
   signal dma_bus_din          : std_logic_vector(31 downto 0);
   signal dma_bus_done         : std_logic;
   signal dma_bus_unread       : std_logic;
   
   signal mem_bus_Adr          : std_logic_vector(31 downto 0);
   signal mem_bus_rnw          : std_logic;
   signal mem_bus_ena          : std_logic;
   signal mem_bus_acc          : std_logic_vector(1 downto 0);
   signal mem_bus_dout         : std_logic_vector(31 downto 0);
   signal mem_bus_din          : std_logic_vector(31 downto 0);
   signal mem_bus_done         : std_logic;
   signal mem_bus_unread       : std_logic;
   
   signal bus_lowbits          : std_logic_vector(1 downto 0); -- only required for sram access
                                          
   signal settle               : std_logic;
   
   signal bitmapdrawmode       : std_logic;
                               
   signal VRAM_Lo_addr         : integer range 0 to 16383;
   signal VRAM_Lo_datain       : std_logic_vector(31 downto 0);
   signal VRAM_Lo_dataout      : std_logic_vector(31 downto 0);
   signal VRAM_Lo_we           : std_logic;
   signal VRAM_Lo_be           : std_logic_vector(3 downto 0);
   signal VRAM_Hi_addr         : integer range 0 to 8191;
   signal VRAM_Hi_datain       : std_logic_vector(31 downto 0);
   signal VRAM_Hi_dataout      : std_logic_vector(31 downto 0);
   signal VRAM_Hi_we           : std_logic;
   signal VRAM_Hi_be           : std_logic_vector(3 downto 0);
   signal vram_blocked         : std_logic;
   signal vram_cycle           : std_logic;
                               
   signal OAMRAM_PROC_addr     : integer range 0 to 255;
   signal OAMRAM_PROC_datain   : std_logic_vector(31 downto 0);
   signal OAMRAM_PROC_dataout  : std_logic_vector(31 downto 0);
   signal OAMRAM_PROC_we       : std_logic_vector(3 downto 0);
   
   signal PALETTE_BG_addr      : integer range 0 to 128;
   signal PALETTE_BG_datain    : std_logic_vector(31 downto 0);
   signal PALETTE_BG_dataout   : std_logic_vector(31 downto 0);
   signal PALETTE_BG_we        : std_logic_vector(3 downto 0);
   signal PALETTE_OAM_addr     : integer range 0 to 128;
   signal PALETTE_OAM_datain   : std_logic_vector(31 downto 0);
   signal PALETTE_OAM_dataout  : std_logic_vector(31 downto 0);
   signal PALETTE_OAM_we       : std_logic_vector(3 downto 0);
   
   signal GPIO_done            : std_logic;
   signal GPIO_readEna         : std_logic;
   signal GPIO_readable        : std_logic;
   signal GPIO_Din             : std_logic_vector(3 downto 0);
   signal GPIO_Dout            : std_logic_vector(3 downto 0);
   signal GPIO_writeEna        : std_logic;
   signal GPIO_addr            : std_logic_vector(1 downto 0);
   
   signal gbaon                : std_logic := '0';
   signal core_cycle_started   : std_logic := '0';
   
   signal dma_on         : std_logic;
   signal CPU_bus_idle   : std_logic;
   signal dma_soon       : std_logic;
   
   signal dma_new_cycles   : std_logic; 
   signal dma_first_cycles : std_logic;
   signal dma_dword_cycles : std_logic;
   signal dma_toROM        : std_logic;
   signal dma_init_cycles  : std_logic;
   signal dma_cycles_adrup : std_logic_vector(3 downto 0); 
   
   signal gba_step : std_logic := '0';
   signal cpu_done : std_logic;
   signal cpu_stepsleft : unsigned(7 downto 0) := (others => '0');
   signal cpu_IRP       : std_logic := '0';
   signal cpu_halt_wake : std_logic := '0';
   signal new_halt      : std_logic := '0';
   
   signal PC_in_BIOS      : std_logic;
   signal lastread        : std_logic_vector(31 downto 0);
   signal lastread_dma    : std_logic_vector(31 downto 0);
   signal last_access_dma : std_logic := '0';
   
   signal new_cycles           : unsigned(7 downto 0);
   signal new_cycles_valid     : std_logic;      
   signal new_cycles_cpu       : unsigned(7 downto 0);
   signal new_cycles_valid_cpu : std_logic;   
   
   signal hblank_trigger : std_logic;
   signal vblank_trigger : std_logic;
   signal videodma_start : std_logic;
   signal videodma_stop  : std_logic;
   
   signal timer0_tick    : std_logic;
   signal timer1_tick    : std_logic;
   signal sound_dma_req  : std_logic_vector(1 downto 0);
   
   signal dma_eepromcount : unsigned(16 downto 0);
   
   signal MaxPakAddr_modified  : std_logic_vector(24 downto 0);
   
   -- debug wires
   signal DISPSTAT_debug  : std_logic_vector(31 downto 0);     
   signal debug_fifocount : integer;
   signal timerdebug0     : std_logic_vector(31 downto 0);
   signal timerdebug1     : std_logic_vector(31 downto 0);
   signal timerdebug2     : std_logic_vector(31 downto 0);
   signal timerdebug3     : std_logic_vector(31 downto 0);
   signal cyclenr         : integer;
   
   -- gb registers
   signal gb_bus      : proc_bus_gb_type;
   
   signal REG_IRP_IE  : std_logic_vector(work.pReg_gba_system.IRP_IE .upper downto work.pReg_gba_system.IRP_IE .lower) := (others => '0');
   signal REG_IRP_IF  : std_logic_vector(work.pReg_gba_system.IRP_IF .upper downto work.pReg_gba_system.IRP_IF .lower) := (others => '0');                                                                                                 
   signal REG_WAITCNT : std_logic_vector(work.pReg_gba_system.WAITCNT.upper downto work.pReg_gba_system.WAITCNT.lower) := (others => '0');                                                                                                                                                                                                   
   signal REG_IME     : std_logic_vector(work.pReg_gba_system.IME    .upper downto work.pReg_gba_system.IME    .lower) := (others => '0');                                                                                                   
   signal REG_POSTFLG : std_logic_vector(work.pReg_gba_system.POSTFLG.upper downto work.pReg_gba_system.POSTFLG.lower) := (others => '0');
   signal REG_HALTCNT : std_logic_vector(work.pReg_gba_system.HALTCNT.upper downto work.pReg_gba_system.HALTCNT.lower) := (others => '0');
   
   signal REG_HALTCNT_written : std_logic;
   signal WAITCNT_written     : std_logic;

   -- wait-path debug probes
   signal dbg_wait_ie_last      : std_logic_vector(15 downto 0) := (others => '0');
   signal dbg_wait_if_last      : std_logic_vector(15 downto 0) := (others => '0');
   signal dbg_wait_ime_last     : std_logic := '0';
   signal dbg_wait_prev_idle    : std_logic := '0';
   signal dbg_wait_ie_chg_cnt   : unsigned(15 downto 0) := (others => '0');
   signal dbg_wait_if_chg_cnt   : unsigned(15 downto 0) := (others => '0');
   signal dbg_wait_ime_chg_cnt  : unsigned(7 downto 0) := (others => '0');
   signal dbg_wait_wake_cnt     : unsigned(15 downto 0) := (others => '0');
   signal dbg_wait_last_src     : std_logic_vector(3 downto 0) := (others => '0');
   signal dbg_wait_last_ie      : std_logic_vector(15 downto 0) := (others => '0');
   signal dbg_wait_last_if      : std_logic_vector(15 downto 0) := (others => '0');
   
   -- IRP
   signal SAVESTATE_IRP : std_logic_vector(15 downto 0) := (others => '0');
   signal IRPFLags      : std_logic_vector(15 downto 0) := (others => '0');
   signal IF_written    : std_logic;
   
   signal IRP_HBlank  : std_logic;
   signal IRP_VBlank  : std_logic;
   signal IRP_LCDStat : std_logic;
   signal IRP_Timer   : std_logic_vector(3 downto 0);
   signal IRP_DMA     : std_logic_vector(3 downto 0);
   signal IRP_Serial  : std_logic;
   signal IRP_Joypad  : std_logic;
   -- signal IRP_Gamepak : std_logic; -- not implemented
   
   signal cycles_ahead    : integer range 0 to 524287 := 0;
   signal pause_hold, pause_safe, pause_boundary, snapshot_boundary, pause_enabled : std_logic;
   signal cpu_debug_local : std_logic_vector(31 downto 0);
   signal state_save_ready, step_paused : std_logic;
   signal new_missing     : std_logic := '0';
   signal new_exact_cycle : std_logic := '0';
   signal CyclesVsync     : unsigned(31 downto 0) := (others => '0');
   signal bench_slow      : integer range 0 to 1685375 := 0;
   
   -- large image out
   signal pixel_out_2x       : integer range 0 to 479; 
   signal pixel_out_data2x   : std_logic_vector(17 downto 0);  
   signal pixel_out_we2x     : std_logic := '0';   
   signal pixel2_out_x       : integer range 0 to 479;
   signal pixel2_out_data    : std_logic_vector(17 downto 0);  
   signal pixel2_out_we      : std_logic;
   
   signal pixel_write_addr   : integer range 0 to 239;
   signal pixel_write_data   : std_logic_vector(35 downto 0);
   signal pixel_write_ena    : std_logic := '0';
      
   signal pixel2_write_addr  : integer range 0 to 239;
   signal pixel2_write_data  : std_logic_vector(35 downto 0);
   signal pixel2_write_ena   : std_logic := '0';
   
   type tstate is
   (
      IDLE,
      READPIXEL,
      WRITEPIXEL
   );
   attribute fsm_encoding : string;
   signal state           : tstate := IDLE;
   attribute fsm_encoding of state : signal is "one_hot";
                          
   signal pixel_out_x_int   : integer range 0 to 239 := 0;
   signal pixel_out_y_int   : integer range 0 to 159 := 0;
   signal pixel_out_addr_int : integer range 0 to 38399 := 0;
   signal pixel_out_data_int : std_logic_vector(17 downto 0) := (others => '0');
   signal pixel_out_we_int   : std_logic := '0';
   signal pixel_out_y_1      : integer range 0 to 159 := 0;
   signal pixelpos           : integer range 0 to 240 := 0;
   signal pixelpos2          : integer range 0 to 240 := 0;
   signal pixelcnt           : integer range 0 to 3 := 0;
   signal firstpixel         : std_logic := '0';
   signal linebuffer_data    : std_logic_vector(35 downto 0);
   signal linebuffer2_data   : std_logic_vector(35 downto 0);
   signal pixeladdress       : integer range 0 to 262143;
   
   signal newframe_sreg    : std_logic_vector(2 downto 0) := (others => '0');
   signal current_frame    : integer range 0 to 2 := 0;
   signal frameoffset      : integer range 0 to 2 := 0;
   
begin 

   pixel_out_x    <= pixel_out_x_int;
   pixel_out_y    <= pixel_out_y_int;
   pixel_out_addr <= pixel_out_addr_int;
   pixel_out_data <= pixel_out_data_int;
   pixel_out_we   <= pixel_out_we_int;

   -- debug_internal 信号打包：暴露关键内部控制信号
   -- bit 0: gbaon (registered GBA_on)
   -- bit 1: reset (from savestate module, single-cycle pulse)
   -- bit 2: new_cycles_valid (CPU producing cycles for GPU)
   -- bit 3: gba_step (CPU stepping enabled)
   -- bit 4: sleep_savestate
   -- bit 5: sleep_cheats
   -- bit 6: sleep_rewind
   -- bit 7: loading_savestate
   -- bit 8: settle (from statemanager)
   -- bit 9: pixel_out_we_int
   -- bit 10: cpu_done
   -- bit 11: dma_on
   -- bit 12: GBA_on (raw input, before register)
   -- bit 13: GBA_lockspeed
   -- bit[23:16]: new_cycles(7:0) snapshot
   -- bit[31:24]: cycles_ahead(7:0) snapshot
   debug_internal(0)  <= gbaon;
   debug_internal(1)  <= reset;
   debug_internal(2)  <= new_cycles_valid;
   debug_internal(3)  <= gba_step;
   debug_internal(4)  <= sleep_savestate;
   debug_internal(5)  <= sleep_cheats;
   debug_internal(6)  <= sleep_rewind;
   debug_internal(7)  <= loading_savestate;
   debug_internal(8)  <= settle;
   debug_internal(9)  <= pixel_out_we_int;
   debug_internal(10) <= cpu_done;
   debug_internal(11) <= dma_on;
   debug_internal(12) <= GBA_on;
   debug_internal(13) <= GBA_lockspeed;
   debug_internal(15 downto 14) <= (others => '0');
   debug_internal(23 downto 16) <= std_logic_vector(new_cycles);
   debug_internal(31 downto 24) <= std_logic_vector(to_unsigned(cycles_ahead mod 256, 8));

   -- dummy modules
   igba_reservedregs : entity work.gba_reservedregs
   port map
   (
      clk100 => clk100,
      gb_bus => gb_bus
   );
   
   igba_serial       : entity work.gba_serial       
   port map 
   ( 
      clk100            => clk100,
      gb_bus            => gb_bus,
      
      new_cycles        => new_cycles,      
      new_cycles_valid  => new_cycles_valid,
                         
      IRP_Serial        => IRP_Serial
   );
   
   -- real modules
   igba_joypad : entity work.gba_joypad
   port map
   (
      clk100     => clk100,
      gb_bus     => gb_bus,
      IRP_Joypad => IRP_Joypad,
                 
      KeyA       => KeyA,
      KeyB       => KeyB,
      KeySelect  => KeySelect,
      KeyStart   => KeyStart,
      KeyRight   => KeyRight,
      KeyLeft    => KeyLeft,
      KeyUp      => KeyUp,
      KeyDown    => KeyDown,
      KeyR       => KeyR,
      KeyL       => KeyL,

      cpu_done   => cpu_done  
   );
   
   mem_bus_Adr  <= x"0" & debug_bus_Adr when debug_bus_active = '1' else cpu_bus_Adr when (gbaon = '1' and cpu_bus_ena = '1') else x"0" & dma_bus_Adr;
   mem_bus_rnw  <= debug_bus_rnw when debug_bus_active = '1' else cpu_bus_rnw when (gbaon = '1' and cpu_bus_ena = '1') else dma_bus_rnw;
   mem_bus_ena  <= debug_bus_ena when debug_bus_active = '1' else cpu_bus_ena when (gbaon = '1' and cpu_bus_ena = '1') else dma_bus_ena when gbaon = '1' else '0';
   mem_bus_acc  <= debug_bus_acc when debug_bus_active = '1' else cpu_bus_acc when (gbaon = '1' and cpu_bus_ena = '1') else dma_bus_acc;
   mem_bus_dout <= debug_bus_dout when debug_bus_active = '1' else cpu_bus_dout when (gbaon = '1' and cpu_bus_ena = '1') else dma_bus_dout;
   video_mem_clear_blocked <= savestate_busy or debug_bus_active or GBA_Bus_written or SAVE_Bus_ena or Cheats_Bus_ena;
       
   -- @process-purpose: 在 clk100 时钟域维护GBA core 顶层集成模块的寄存器状态，使总线事件、内部状态机和对外输出在同一拍更新。
   -- @process-mechanism: (cpu_done = '1')、(dma_bus_ena = '1') 作为有效时选择对应处理分支；默认分支清除单拍脉冲并保持寄存器，触发条件满足时在时钟沿锁存 last_access_dma，形成下游可采样的同步状态、单拍脉冲或握手响应。
   -- @process-result: 结果是 DMA 聚合器和 IRQ 逻辑只消费通道级 valid/idle/bus_ena 信号，具体启动条件和等待周期留在本状态机内部。
   process (clk100)
   begin       
      if rising_edge(clk100) then
      
         if (cpu_done = '1') then
            last_access_dma <= '0';
         elsif (dma_bus_ena = '1') then
            last_access_dma <= '1';
         end if;

      end if;
   end process;
                      
   ------------- debug bus
   process (clk100)
   begin
      if rising_edge(clk100) then
   
         debug_bus_ena    <= '0';
         if (GBA_Bus_written = '1') then
            debug_bus_active <= '1';
            debug_bus_Adr    <= GBA_BusAddr;
            debug_bus_rnw    <= GBA_BusRnW;
            debug_bus_ena    <= '1';
            debug_bus_acc    <= GBA_BusACC;
            debug_bus_dout   <= GBA_BusWriteData;
         elsif (SAVE_Bus_ena = '1') then
            debug_bus_active <= '1';
            debug_bus_Adr    <= SAVE_BusAddr;
            debug_bus_rnw    <= SAVE_BusRnW;
            debug_bus_ena    <= '1';
            debug_bus_acc    <= SAVE_BusACC;
            debug_bus_dout   <= SAVE_BusWriteData;
         elsif (Cheats_Bus_ena = '1') then
            debug_bus_active <= '1';
            debug_bus_Adr    <= Cheats_BusAddr;
            debug_bus_rnw    <= Cheats_BusRnW;
            debug_bus_ena    <= '1';
            debug_bus_acc    <= Cheats_BusACC;
            debug_bus_dout   <= Cheats_BusWriteData;
         end if;
         
         if (debug_bus_active = '1' and mem_bus_done = '1') then
            GBA_BusReadData  <= mem_bus_din;
            debug_bus_active <= '0';
         end if;
         
      end if;
   end process;
   
   dma_bus_din    <= mem_bus_din;
   dma_bus_done   <= mem_bus_done;
   dma_bus_unread <= mem_bus_unread;
   
   cpu_bus_din  <= mem_bus_din;
   cpu_bus_done <= mem_bus_done;
   
   igba_savestates : entity work.gba_savestates
   generic map
   (
      Softmap_GBA_WRam_ADDR    => Softmap_GBA_WRam_ADDR,  
      Softmap_GBA_FLASH_ADDR   => Softmap_GBA_FLASH_ADDR, 
      Softmap_GBA_EEPROM_ADDR  => Softmap_GBA_EEPROM_ADDR,
      is_simu                  => is_simu                
   )
   port map
   (
      clk100                => clk100,
      gb_on                 => gbaon,
      reset                 => reset,
  
      load_done             => load_done,
                        
      increaseSSHeaderCount => increaseSSHeaderCount,
      save                  => savestate_savestate,
      load                  => savestate_loadstate,
      savestate_address     => savestate_address,
      savestate_busy        => savestate_busy,      

      cpu_jump              => snapshot_boundary,

      internal_bus_out      => savestate_bus,
      loading_savestate     => loading_savestate,
      --saving_savestate      => saving_savestate,
      sleep_savestate       => sleep_savestate,
      bus_ena_in            => mem_bus_ena,

      gb_bus                => gb_bus,

      SAVE_BusAddr          => SAVE_BusAddr,     
      SAVE_BusRnW           => SAVE_BusRnW,      
      SAVE_BusACC           => SAVE_BusACC,      
      SAVE_BusWriteData     => SAVE_BusWriteData,
      SAVE_Bus_ena          => SAVE_Bus_ena,     
                                             
      SAVE_BusReadData      => mem_bus_din, 
      SAVE_BusReadDone      => mem_bus_done, 
                                            
      bus_out_Din           => SAVE_out_Din,   
      bus_out_Dout          => SAVE_out_Dout,  
      bus_out_Adr           => SAVE_out_Adr,   
      bus_out_rnw           => SAVE_out_rnw,   
      bus_out_ena           => SAVE_out_ena,   
      bus_out_active        => SAVE_out_active,
      bus_out_be            => SAVE_out_be,
      bus_out_done          => SAVE_out_done  
   );
   
   igba_statemanager : entity work.gba_statemanager
   generic map
   (
      Softmap_SaveState_ADDR   => Softmap_SaveState_ADDR,
      Softmap_Rewind_ADDR      => Softmap_Rewind_ADDR   
   )
   port map
   (
      clk100              => clk100,
      gb_on               => gbaon,

      rewind_on           => rewind_on,    
      rewind_active       => rewind_active,
      
      savestate_number    => savestate_number,
      save                => save_state,
      load                => load_state,
      
      sleep_rewind        => sleep_rewind,
      vsync               => vblank_trigger,       
      
      request_savestate   => savestate_savestate,
      request_loadstate   => savestate_loadstate,
      request_address     => savestate_address,  
      request_busy        => savestate_busy,
      save_ready          => state_save_ready
   );
   
   igba_cheats : entity work.gba_cheats
   port map
   (
      clk100         => clk100,
      gb_on          => GBA_on,
                      
      cheat_clear    => cheat_clear,
      cheats_enabled => cheats_enabled,
      cheat_on       => cheat_on,
      cheat_in       => cheat_in,
      cheats_active  => cheats_active,
                     
      vsync          => vblank_trigger,
                     
      bus_ena_in     => mem_bus_ena,
      sleep_cheats   => sleep_cheats,
                    
      BusAddr        => Cheats_BusAddr,     
      BusRnW         => Cheats_BusRnW,      
      BusACC         => Cheats_BusACC,      
      BusWriteData   => Cheats_BusWriteData,
      Bus_ena        => Cheats_Bus_ena,     
      BusReadData    => mem_bus_din, 
      BusDone        => mem_bus_done
   );
   
   igba_gpioRTCSolarGyro : entity work.gba_gpioRTCSolarGyro
   port map
   (
      GPIO_readable        => GPIO_readable,
      clk100               => clk100, 
      reset                => reset,
      GBA_on               => GBA_on,
                                         
      savestate_bus        => savestate_bus,
                                         
      GPIO_readEna         => GPIO_readEna, 
      GPIO_done            => GPIO_done,   
      GPIO_Din             => GPIO_Din,     
      GPIO_Dout            => GPIO_Dout,    
      GPIO_writeEna        => GPIO_writeEna,
      GPIO_addr            => GPIO_addr,
      
      vblank_trigger       => vblank_trigger,
      RTC_timestampNew     => RTC_timestampNew,
      RTC_timestampIn      => RTC_timestampIn,   
      RTC_timestampSaved   => RTC_timestampSaved,
      RTC_savedtimeIn      => RTC_savedtimeIn,   
      RTC_saveLoaded       => RTC_saveLoaded,    
      RTC_timestampOut     => RTC_timestampOut,  
      RTC_savedtimeOut     => RTC_savedtimeOut,  
      RTC_inuse            => RTC_inuse,         

      rumble               => Rumble,
      AnalogX              => AnalogTiltX,
      solar_in             => solar_in
   );
   
   process (clk100)
   begin
      if rising_edge(clk100) then
   
         if (memory_remap = '1') then
            MaxPakAddr_modified <= (others => '1');
         else
            MaxPakAddr_modified <= MaxPakAddr;
         end if;
         
      end if;
   end process;
   
   igba_memorymux : entity work.gba_memorymux
   generic map
   (
      native_wram_be => native_wram_be,
      is_simu                  => is_simu,
      Softmap_GBA_Gamerom_ADDR => Softmap_GBA_Gamerom_ADDR,
      Softmap_GBA_WRam_ADDR    => Softmap_GBA_WRam_ADDR,
      Softmap_GBA_FLASH_ADDR   => Softmap_GBA_FLASH_ADDR,
      Softmap_GBA_EEPROM_ADDR  => Softmap_GBA_EEPROM_ADDR
   )
   port map
   (
      clk100               => clk100,
      gb_on                => gbaon, 
      reset                => reset,
      video_mem_clear_blocked => video_mem_clear_blocked,
      video_mem_clear_bus_active => debug_bus_active,
      video_mem_clear_busy => video_mem_clear_busy,
                           
      savestate_bus        => savestate_bus,
      
      sdram_read_ena       => sdram_read_ena,    
      sdram_read_done      => sdram_read_done,    
      sdram_read_addr      => sdram_read_addr,   
      sdram_read_data      => sdram_read_data,   
      sdram_second_dword   => sdram_second_dword,
      
      bus_out_be            => bus_out_be,
      bus_out_Din          => bus_out_Din,  
      bus_out_Dout         => bus_out_Dout,
      bus_out_Adr          => bus_out_Adr,  
      bus_out_rnw          => bus_out_rnw,  
      bus_out_ena          => bus_out_ena,  
      bus_out_done         => bus_out_done,
      
      gb_bus_out           => gb_bus,
      
      bios_wraddr          => bios_wraddr,
      bios_wrdata          => bios_wrdata,
      bios_wr              => bios_wr,

      mem_bus_Adr          => mem_bus_Adr, 
      mem_bus_rnw          => mem_bus_rnw, 
      mem_bus_ena          => mem_bus_ena, 
      mem_bus_acc          => mem_bus_acc, 
      mem_bus_dout         => mem_bus_dout,
      mem_bus_din          => mem_bus_din, 
      mem_bus_done         => mem_bus_done,
      mem_bus_unread       => mem_bus_unread,
      
      bus_lowbits          => bus_lowbits,
      
      dma_soon             => dma_soon,
      settle               => settle,
      
      save_eeprom          => save_eeprom,
      save_sram            => save_sram,  
      save_flash           => save_flash, 
      
      new_cycles           => new_cycles,      
      new_cycles_valid     => new_cycles_valid,
      
      PC_in_BIOS           => PC_in_BIOS,
      lastread             => lastread,
      lastread_dma         => lastread_dma,
      last_access_dma      => last_access_dma,
      
      dma_eepromcount      => dma_eepromcount,
      flash_1m             => GBA_flash_1m,
      MaxPakAddr           => MaxPakAddr_modified,
      SramFlashEnable      => SramFlashEnable,
      memory_remap         => memory_remap,
      bitmapdrawmode       => bitmapdrawmode,
      
      VRAM_Lo_addr         => VRAM_Lo_addr,   
      VRAM_Lo_datain       => VRAM_Lo_datain, 
      VRAM_Lo_dataout      => VRAM_Lo_dataout,
      VRAM_Lo_we           => VRAM_Lo_we,     
      VRAM_Lo_be           => VRAM_Lo_be,     
      VRAM_Hi_addr         => VRAM_Hi_addr,   
      VRAM_Hi_datain       => VRAM_Hi_datain, 
      VRAM_Hi_dataout      => VRAM_Hi_dataout,
      VRAM_Hi_we           => VRAM_Hi_we,     
      VRAM_Hi_be           => VRAM_Hi_be, 
      vram_blocked         => vram_blocked,    
      vram_cycle           => vram_cycle,

      OAMRAM_PROC_addr     => OAMRAM_PROC_addr,   
      OAMRAM_PROC_datain   => OAMRAM_PROC_datain, 
      OAMRAM_PROC_dataout  => OAMRAM_PROC_dataout,
      OAMRAM_PROC_we       => OAMRAM_PROC_we,
      
      PALETTE_BG_addr      => PALETTE_BG_addr,    
      PALETTE_BG_datain    => PALETTE_BG_datain,  
      PALETTE_BG_dataout   => PALETTE_BG_dataout, 
      PALETTE_BG_we        => PALETTE_BG_we,      
      PALETTE_OAM_addr     => PALETTE_OAM_addr,   
      PALETTE_OAM_datain   => PALETTE_OAM_datain, 
      PALETTE_OAM_dataout  => PALETTE_OAM_dataout,
      PALETTE_OAM_we       => PALETTE_OAM_we,

      specialmodule        => specialmodule,
      GPIO_readable        => GPIO_readable,
      GPIO_readEna         => GPIO_readEna,
      GPIO_done            => GPIO_done,    
      GPIO_Din             => GPIO_Din,     
      GPIO_Dout            => GPIO_Dout,    
      GPIO_writeEna        => GPIO_writeEna,
      GPIO_addr            => GPIO_addr,    
      
      tilt                 => tilt,       
      AnalogTiltX          => AnalogTiltX,
      AnalogTiltY          => AnalogTiltY,

      debug_mem            => debug_mem,
      debug_vram_regs0     => debug_vram_regs0,
      debug_vram_regs1     => debug_vram_regs1,
      debug_vram_regs2     => debug_vram_regs2,
      debug_vram_regs3     => debug_vram_regs3,
      debug_vram_regs4     => debug_vram_regs4,
      debug_vram_hits      => debug_vram_hits,
      debug_vram_ring0     => debug_vram_ring0,
      debug_vram_ring1     => debug_vram_ring1,
      debug_vram_ring2     => debug_vram_ring2,
      debug_vram_ring3     => debug_vram_ring3,
      debug_vram_dist0     => debug_vram_dist0,
      debug_vram_dist1     => debug_vram_dist1
   );
   
   igba_dma : entity work.gba_dma
   port map
   (
      clk100              => clk100,
      reset               => reset,
                           
      savestate_bus       => savestate_bus,
      loading_savestate   => loading_savestate,
      
      gb_bus              => gb_bus,
      
      new_cycles          => new_cycles,      
      new_cycles_valid    => new_cycles_valid,
      
      IRP_DMA             => IRP_DMA,
      lastread_dma        => lastread_dma,
      
      dma_on              => dma_on,
      CPU_bus_idle        => CPU_bus_idle,
      do_step             => gba_step,
      dma_soon            => dma_soon,
      
      sound_dma_req       => sound_dma_req,
      hblank_trigger      => hblank_trigger,
      vblank_trigger      => vblank_trigger,
      videodma_start      => videodma_start,
      videodma_stop       => videodma_stop ,   
      
      dma_new_cycles      => dma_new_cycles,  
      dma_first_cycles    => dma_first_cycles,
      dma_dword_cycles    => dma_dword_cycles,
      dma_toROM           => dma_toROM,
      dma_init_cycles     => dma_init_cycles,
      dma_cycles_adrup    => dma_cycles_adrup,
      
      dma_eepromcount     => dma_eepromcount,
      
      dma_bus_Adr         => dma_bus_Adr, 
      dma_bus_rnw         => dma_bus_rnw, 
      dma_bus_ena         => dma_bus_ena, 
      dma_bus_acc         => dma_bus_acc, 
      dma_bus_dout        => dma_bus_dout,
      dma_bus_din         => dma_bus_din, 
      dma_bus_done        => dma_bus_done,
      dma_bus_unread      => dma_bus_unread,
      
      debug_dma           => debug_dma,
      debug_dma_tr0       => debug_dma_tr0,
      debug_dma_tr1       => debug_dma_tr1,
      debug_dma_tr2       => debug_dma_tr2,
      debug_dma_tr3       => debug_dma_tr3,
      debug_dma_tr4       => debug_dma_tr4,
      debug_dma_tr5       => debug_dma_tr5,
      debug_dma_tr6       => debug_dma_tr6,
      debug_dma_tr7       => debug_dma_tr7,
      debug_dma_tr8       => debug_dma_tr8
   );
   
   igba_sound : entity work.gba_sound        
   generic map
   (
      turbosound => turbosound
   )   
   port map 
   ( 
      clk100               => clk100,
      gb_on                => gbaon,
      reset                => reset,
      
      savestate_bus        => savestate_bus,
      loading_savestate    => loading_savestate,
      
      gb_bus               => gb_bus,
      
      lockspeed            => GBA_lockspeed,
      bus_cycles           => new_cycles,
      bus_cycles_valid     => new_cycles_valid,
      
      timer0_tick          => timer0_tick,
      timer1_tick          => timer1_tick,
      sound_dma_req        => sound_dma_req,
      
      sound_out_left       => sound_out_left,
      sound_out_right      => sound_out_right,
      
      debug_fifocount      => debug_fifocount
   );
   
   igba_gpu : entity work.gba_gpu
   generic map
   (
      is_simu => is_simu
   )
   port map
   (
      clk100               => clk100,
      gb_on                => gbaon,
      reset                => reset,
      
      savestate_bus        => savestate_bus,

      gb_bus               => gb_bus,

      lockspeed            => GBA_lockspeed,
      interframe_blend     => interframe_blend,
      maxpixels            => maxpixels,
      shade_mode           => shade_mode,
      hdmode2x_bg          => hdmode2x_bg,
      hdmode2x_obj         => hdmode2x_obj,
      
      bitmapdrawmode       => bitmapdrawmode,

      pixel_out_x          => pixel_out_x_int,
      pixel_out_2x         => pixel_out_2x, 
      pixel_out_y          => pixel_out_y_int,
      pixel_out_addr       => pixel_out_addr_int,
      pixel_out_data       => pixel_out_data_int,
      pixel_out_we         => pixel_out_we_int,  
       
      pixel2_out_x         => pixel2_out_x,   
      pixel2_out_data      => pixel2_out_data,
      pixel2_out_we        => pixel2_out_we,  
      
      new_cycles           => new_cycles,      
      new_cycles_valid     => new_cycles_valid,
              
      IRP_HBlank           => IRP_HBlank,
      IRP_VBlank           => IRP_VBlank,      
      IRP_LCDStat          => IRP_LCDStat,  

      hblank_trigger       => hblank_trigger,
      vblank_trigger       => vblank_trigger,
      videodma_start       => videodma_start,
      videodma_stop        => videodma_stop ,   
                        
      VRAM_Lo_addr         => VRAM_Lo_addr,   
      VRAM_Lo_datain       => VRAM_Lo_datain, 
      VRAM_Lo_dataout      => VRAM_Lo_dataout,
      VRAM_Lo_we           => VRAM_Lo_we,     
      VRAM_Lo_be           => VRAM_Lo_be,     
      VRAM_Hi_addr         => VRAM_Hi_addr,   
      VRAM_Hi_datain       => VRAM_Hi_datain, 
      VRAM_Hi_dataout      => VRAM_Hi_dataout,
      VRAM_Hi_we           => VRAM_Hi_we,        
      VRAM_Hi_be           => VRAM_Hi_be,  
      vram_blocked         => vram_blocked,        
                         
      OAMRAM_PROC_addr     => OAMRAM_PROC_addr,   
      OAMRAM_PROC_datain   => OAMRAM_PROC_datain, 
      OAMRAM_PROC_dataout  => OAMRAM_PROC_dataout,
      OAMRAM_PROC_we       => OAMRAM_PROC_we,  

      PALETTE_BG_addr      => PALETTE_BG_addr,    
      PALETTE_BG_datain    => PALETTE_BG_datain,  
      PALETTE_BG_dataout   => PALETTE_BG_dataout, 
      PALETTE_BG_we        => PALETTE_BG_we,      
      PALETTE_OAM_addr     => PALETTE_OAM_addr,   
      PALETTE_OAM_datain   => PALETTE_OAM_datain, 
      PALETTE_OAM_dataout  => PALETTE_OAM_dataout,
      PALETTE_OAM_we       => PALETTE_OAM_we,            
   
      DISPSTAT_debug       => DISPSTAT_debug       
   );
   
   igba_timer : entity work.gba_timer
   generic map
   (
      is_simu => is_simu
   )
   port map
   (
      clk100            => clk100,
      gb_on             => gbaon,
      reset             => reset,
                            
      savestate_bus     => savestate_bus,
      loading_savestate => loading_savestate,
      
      gb_bus            => gb_bus,
      new_cycles        => new_cycles,      
      new_cycles_valid  => new_cycles_valid,
      IRP_Timer         => IRP_Timer,
                        
      timer0_tick       => timer0_tick,
      timer1_tick       => timer1_tick,
                        
      debugout0         => timerdebug0,
      debugout1         => timerdebug1,
      debugout2         => timerdebug2,
      debugout3         => timerdebug3
   );
   
   igba_cpu : entity work.gba_cpu
   generic map
   (
      is_simu => is_simu
   )
   port map
   (
      clk100           => clk100, 
      gb_on            => gbaon,
      reset            => reset,
      
      savestate_bus    => savestate_bus,
      
      gb_bus_Adr       => cpu_bus_Adr, 
      gb_bus_rnw       => cpu_bus_rnw, 
      gb_bus_ena       => cpu_bus_ena, 
      gb_bus_acc       => cpu_bus_acc, 
      gb_bus_dout      => cpu_bus_dout,
      gb_bus_din       => cpu_bus_din, 
      gb_bus_done      => cpu_bus_done,
      
      bus_lowbits      => bus_lowbits,
      
      wait_cnt_value   => unsigned(REG_WAITCNT),
      wait_cnt_update  => WAITCNT_written,
      
      Underclock       => Underclock,
      
      settle           => settle,
      dma_on           => dma_on,
      do_step          => gba_step,
      done             => cpu_done,
      CPU_bus_idle     => CPU_bus_idle,
      PC_in_BIOS       => PC_in_BIOS,
      lastread         => lastread,
      jump_out         => cpu_jump,
      
      new_cycles_out   => new_cycles_cpu,
      new_cycles_valid => new_cycles_valid_cpu,
      
      dma_new_cycles   => dma_new_cycles,  
      dma_first_cycles => dma_first_cycles,
      dma_dword_cycles => dma_dword_cycles,
      dma_toROM        => dma_toROM,
      dma_init_cycles  => dma_init_cycles,
      dma_cycles_adrup => dma_cycles_adrup,
      
      IRP_in           => IRPFLags,
      cpu_IRP          => cpu_IRP,
      new_halt         => new_halt,
      halt_wake        => cpu_halt_wake,
      
      DISPSTAT_debug   => DISPSTAT_debug,
      debug_fifocount  => debug_fifocount,
      timerdebug0      => timerdebug0,
      timerdebug1      => timerdebug1,
      timerdebug2      => timerdebug2,
      timerdebug3      => timerdebug3,
      
      debug_cpu_pc     => debug_cpu_pc,   
      debug_cpu_mixed  => cpu_debug_local,
      debug_cpu_r0     => debug_cpu_r0,
      debug_cpu_r1     => debug_cpu_r1,
      debug_cpu_r2     => debug_cpu_r2,
      debug_cpu_r4     => debug_cpu_r4,
      debug_cpu_cpuset => debug_cpu_cpuset
   );
   
   new_cycles       <= x"01"           when GBA_cputurbo = '1' or DEBUG_NOCPU = '1' or vram_cycle = '1' else new_cycles_cpu      ;
   new_cycles_valid <= new_exact_cycle when GBA_cputurbo = '1' or DEBUG_NOCPU = '1' or vram_cycle = '1' else new_cycles_valid_cpu;
   
   iREG_IRP_IE  : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.IRP_IE)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => REG_IRP_IE,
      Dout     => REG_IRP_IE,
      written  => open,
      bEna     => open
   );
   iREG_IRP_IF  : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.IRP_IF)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => IRPFLags,
      Dout     => REG_IRP_IF,
      written  => IF_written,
      bEna     => open
   );
   iREG_WAITCNT : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.WAITCNT)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => REG_WAITCNT,
      Dout     => REG_WAITCNT,
      written  => WAITCNT_written,
      bEna     => open
   );
   iREG_ISCGB   : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.ISCGB)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => "0",
      Dout     => open,
      written  => open,
      bEna     => open
   );
   iREG_IME     : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.IME)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => REG_IME,
      Dout     => REG_IME,
      written  => open,
      bEna     => open
   );
   iREG_POSTFLG : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.POSTFLG)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => REG_POSTFLG,
      Dout     => REG_POSTFLG,
      written  => open,
      bEna     => open
   );
   iREG_HALTCNT : entity work.eProcReg_gba
   generic map (Reg => work.pReg_gba_system.HALTCNT)
   port map (
      clk      => clk100,
      proc_bus => gb_bus,
      Din      => (REG_HALTCNT'range => '0'),
      Dout     => REG_HALTCNT,
      written  => REG_HALTCNT_written,
      bEna     => open
   );

   iSAVESTATE_IRP   : entity work.eProcReg_gba
   generic map (Reg => REG_SAVESTATE_IRP)
   port map (
      clk      => clk100,
      proc_bus => savestate_bus,
      Din      => IRPFLags,
      Dout     => SAVESTATE_IRP,
      written  => open,
      bEna     => open
   );

   debug_irq(15 downto 0)  <= IRPFLags;
   debug_irq(16)           <= REG_IME(0);
   debug_irq(24 downto 17) <= DISPSTAT_debug(23 downto 16); -- VCOUNT
   debug_irq(31 downto 25) <= DISPSTAT_debug(6 downto 0);   -- DISPSTAT low flags/IRQ enable bits
   debug_irq_ext(15 downto 0)  <= REG_IRP_IE;
   debug_irq_ext(31 downto 16) <= IRPFLags and REG_IRP_IE;
   debug_wait0 <= std_logic_vector(dbg_wait_ie_chg_cnt) & std_logic_vector(dbg_wait_if_chg_cnt);
   debug_wait1(31 downto 16) <= std_logic_vector(dbg_wait_wake_cnt);
   debug_wait1(15 downto 8)  <= std_logic_vector(dbg_wait_ime_chg_cnt);
   debug_wait1(7 downto 4)   <= dbg_wait_last_src;
   debug_wait1(3)            <= REG_IME(0);
   debug_wait1(2)            <= cpu_IRP;
   debug_wait1(1)            <= dma_on;
   debug_wait1(0)            <= CPU_bus_idle;
   debug_wait2 <= dbg_wait_last_ie & dbg_wait_last_if;
   debug_wait3 <= REG_IRP_IE & IRPFLags;

   ------------- interrupt
   process (clk100)
      variable irp_next : std_logic_vector(15 downto 0);
   begin
      if rising_edge(clk100) then
   
         gbaon <= GBA_on and not video_mem_clear_busy;
   
         if (reset = '1') then -- reset
   
            IRPFLags <= SAVESTATE_IRP;
            dbg_wait_ie_last <= (others => '0');
            dbg_wait_if_last <= (others => '0');
            dbg_wait_ime_last <= '0';
            dbg_wait_prev_idle <= '0';
            dbg_wait_ie_chg_cnt <= (others => '0');
            dbg_wait_if_chg_cnt <= (others => '0');
            dbg_wait_ime_chg_cnt <= (others => '0');
            dbg_wait_wake_cnt <= (others => '0');
            dbg_wait_last_src <= (others => '0');
            dbg_wait_last_ie <= (others => '0');
            dbg_wait_last_if <= (others => '0');
   
         elsif (gbaon = '1') then

            irp_next := IRPFLags;

            if (IF_written = '1') then
               irp_next := irp_next and not REG_IRP_IF;
            end if;
      
            if (IRP_VBlank = '1')   then irp_next( 0) := '1'; end if;
            if (IRP_HBlank = '1')   then irp_next( 1) := '1'; end if;
            if (IRP_LCDStat = '1')  then irp_next( 2) := '1'; end if;
            if (IRP_Timer(0) = '1') then irp_next( 3) := '1'; end if;
            if (IRP_Timer(1) = '1') then irp_next( 4) := '1'; end if;
            if (IRP_Timer(2) = '1') then irp_next( 5) := '1'; end if;
            if (IRP_Timer(3) = '1') then irp_next( 6) := '1'; end if;
            if (IRP_Serial = '1')   then irp_next( 7) := '1'; end if;
            if (IRP_DMA(0) = '1')   then irp_next( 8) := '1'; end if;
            if (IRP_DMA(1) = '1')   then irp_next( 9) := '1'; end if;
            if (IRP_DMA(2) = '1')   then irp_next(10) := '1'; end if;
            if (IRP_DMA(3) = '1')   then irp_next(11) := '1'; end if;
            if (IRP_Joypad = '1')   then irp_next(12) := '1'; end if;
            --if (IRP_Gamepak = '1')  then IRPFLags(13) <= '1'; end if; -- not implemented

            -- 兼容兜底：
            -- IRP_VBlank 在集成时序下若偶发丢拍，会导致 BIOS IntrWait/HALT
            -- 无法被唤醒（典型现象：PC 停在 0x000004A8，IF 低 16 位长期为 0）。
            -- 这里直接用 GPU 的 vblank_trigger 脉冲补打一拍 IF.bit0。
            -- 仍然受 DISPSTAT.VBlank IRQ enable(bit3) 约束，保持与硬件语义一致。
            if (vblank_trigger = '1' and DISPSTAT_debug(3) = '1') then
               irp_next(0) := '1';
            end if;

            IRPFLags <= irp_next;
            
            cpu_IRP       <= '0';
            cpu_halt_wake <= '0';
            if ((irp_next and REG_IRP_IE) /= x"0000") then
               cpu_halt_wake <= '1';
               if (REG_IME(0) = '1') then
                  cpu_IRP <= '1';
               end if;
            end if;
            
            new_halt <= '0';
            if (REG_HALTCNT_written = '1' and loading_savestate = '0') then
               if (REG_HALTCNT(15) = '0') then
                  new_halt <= '1';
               end if;
            end if;

            if (REG_IRP_IE /= dbg_wait_ie_last) then
               dbg_wait_ie_last <= REG_IRP_IE;
               if (dbg_wait_ie_chg_cnt /= to_unsigned(16#FFFF#, dbg_wait_ie_chg_cnt'length)) then
                  dbg_wait_ie_chg_cnt <= dbg_wait_ie_chg_cnt + 1;
               end if;
            end if;
            if (irp_next /= dbg_wait_if_last) then
               dbg_wait_if_last <= irp_next;
               if (dbg_wait_if_chg_cnt /= to_unsigned(16#FFFF#, dbg_wait_if_chg_cnt'length)) then
                  dbg_wait_if_chg_cnt <= dbg_wait_if_chg_cnt + 1;
               end if;
            end if;
            if (REG_IME(0) /= dbg_wait_ime_last) then
               dbg_wait_ime_last <= REG_IME(0);
               if (dbg_wait_ime_chg_cnt /= to_unsigned(16#FF#, dbg_wait_ime_chg_cnt'length)) then
                  dbg_wait_ime_chg_cnt <= dbg_wait_ime_chg_cnt + 1;
               end if;
            end if;

            if (dbg_wait_prev_idle = '1' and CPU_bus_idle = '0') then
               if (dbg_wait_wake_cnt /= to_unsigned(16#FFFF#, dbg_wait_wake_cnt'length)) then
                  dbg_wait_wake_cnt <= dbg_wait_wake_cnt + 1;
               end if;
               dbg_wait_last_ie <= REG_IRP_IE;
               dbg_wait_last_if <= irp_next;
               dbg_wait_last_src <= x"0";
               if (((irp_next and REG_IRP_IE) /= x"0000") and REG_IME(0) = '1') then
                  dbg_wait_last_src <= x"1"; -- IRQ wake
               elsif (dma_on = '1') then
                  dbg_wait_last_src <= x"2"; -- DMA path wake
               elsif (IRP_DMA /= "0000") then
                  dbg_wait_last_src <= x"3"; -- DMA IRQ pending
               elsif (IRP_Timer /= "0000") then
                  dbg_wait_last_src <= x"4"; -- timer IRQ pending
               elsif (IRP_VBlank = '1' or IRP_HBlank = '1' or IRP_LCDStat = '1') then
                  dbg_wait_last_src <= x"5"; -- LCD IRQ pending
               elsif (new_halt = '1') then
                  dbg_wait_last_src <= x"6"; -- HALT transition
               end if;
            end if;
            dbg_wait_prev_idle <= CPU_bus_idle;
            
         end if;

      end if;
   end process;
   
   -- Sample the registered events on the same edge as CyclesMissing.
   PerfEvents <= std_logic_vector(to_unsigned(cycles_ahead,19)) &
                 core_cycle_started & reset & gbaon & new_missing & new_exact_cycle;
   debug_cpu_mixed <= cpu_debug_local;
   pause_boundary <= cpu_jump or cpu_debug_local(0);
   snapshot_boundary <= cpu_jump or pause_safe;
   pause_enabled <= gbaon and GBA_on;
   paused_ack <= pause_safe;
   ipause : entity work.gba_pause_boundary
      port map (clk => clk100, enabled => pause_enabled, request => pause_req,
                boundary => pause_boundary, dma => dma_on, maintenance => savestate_busy,
                issue => mem_bus_ena, completion => mem_bus_done, retired => new_cycles_valid_cpu,
                hold => pause_hold, acknowledged => pause_safe);

   step_paused <= pause_hold or DEBUG_NOCPU or sleep_savestate or sleep_cheats or sleep_rewind;
   ipacer : entity work.gba_snapshot_pacer
   generic map (DIVISOR => SPEEDDIV)
   port map (
      clk100 => clk100, gb_on => gbaon, reset => reset, locked => GBA_lockspeed,
      turbo => GBA_cputurbo, freeze_time => pause_hold, paused => step_paused, precalc => CyclePrecalc,
      rewind_on => rewind_on, rewind_active => rewind_active,
      retired => new_cycles, retired_valid => new_cycles_valid,
      step => gba_step, started => core_cycle_started, ahead => cycles_ahead,
      target => new_exact_cycle, missing => new_missing, save_ready => state_save_ready
   );

   process(clk100)
   begin
      if rising_edge(clk100) then
         if gbaon = '0' or reset = '1' or GBA_lockspeed = '0' then
            CyclesMissing <= (others => '0');
         elsif new_missing = '1' then
            CyclesMissing <= std_logic_vector(unsigned(CyclesMissing) + 1);
         end if;

         if (bench_slow < 1685375) then -- vsync time
            bench_slow <= bench_slow + 1;
         end if;
         if (bench_slow = 1685375) then
            CyclesVsyncSpeed <= std_logic_vector(CyclesVsync);
            CyclesVsync      <= (others => '0');
            bench_slow       <= 0;
         elsif (new_cycles_valid = '1') then
            CyclesVsync <= CyclesVsync + new_cycles;
         end if;
   
      end if;
   end process;
   
   -- large pixel out
   process (clk100)
   begin
      if rising_edge(clk100) then
         
         pixel_write_ena <= '0';
         if (pixel_out_we_int = '1') then
            pixel_write_addr <= pixel_out_2x / 2;
            if (pixel_out_2x mod 2 = 0) then
               pixel_write_data(17 downto 0) <= pixel_out_data_int;
            else
               pixel_write_data(35 downto 18) <= pixel_out_data_int;
               pixel_write_ena <= '1';
            end if;
         end if;
         
         pixel2_write_ena <= '0';
         if (pixel2_out_we = '1') then
            pixel2_write_addr <= pixel2_out_x / 2;
            if (pixel2_out_x mod 2 = 0) then
               pixel2_write_data(17 downto 0) <= pixel2_out_data;
            else
               pixel2_write_data(35 downto 18) <= pixel2_out_data;
               pixel2_write_ena <= '1';
            end if;
         end if;
   
      end if;
   end process;
   
   
   ilinebuffer_hd0: entity MEM.SyncRamDual
   generic map
   (
      DATA_WIDTH => 36,
      ADDR_WIDTH => 8
   )
   port map
   (
      clk        => clk100,
      
      addr_a     => pixel_write_addr,
      datain_a   => pixel_write_data,
      dataout_a  => open,
      we_a       => pixel_write_ena,
      re_a       => '0',
               
      addr_b     => pixelpos,
      datain_b   => (35 downto 0 => '0'),
      dataout_b  => linebuffer_data,
      we_b       => '0',
      re_b       => '1'
   );
   
   ilinebuffer_hd1: entity MEM.SyncRamDual
   generic map
   (
      DATA_WIDTH => 36,
      ADDR_WIDTH => 8
   )
   port map
   (
      clk        => clk100,
      
      addr_a     => pixel2_write_addr,
      datain_a   => pixel2_write_data,
      dataout_a  => open,
      we_a       => pixel2_write_ena,
      re_a       => '0',
               
      addr_b     => pixelpos2,
      datain_b   => (35 downto 0 => '0'),
      dataout_b  => linebuffer2_data,
      we_b       => '0',
      re_b       => '1'
   );
   
   process (clk100)
   begin
      if rising_edge(clk100) then
         
         largeimg_out_req <= '0';
         
         newframe_sreg <= newframe_sreg(1 downto 0) & largeimg_newframe;
         if (newframe_sreg(2 downto 1) = "01") then
            largeimg_out_base <= (std_logic_vector(to_unsigned(16#38000000# + frameoffset * 16#400000#, 32)));
         end if;
         
         case (state) is
         
            when IDLE =>
               -- largeimg_out_* is reused by the external HDMI framebuffer path
               -- even when hdmode2x is disabled, so the line packer must keep
               -- draining completed 480x320 line pairs in normal mode too.
               if (pixel_out_y_1 /= pixel_out_y_int and pixel_write_ena = '1') then
                  pixel_out_y_1     <= pixel_out_y_int;
                  state             <= READPIXEL;
                  pixelpos          <= 0;
                  pixelpos2         <= 0;
                  pixeladdress      <= pixel_out_y_int * 1024;
                  if (pixel_out_y_int = 0) then
                     frameoffset <= current_frame;
                     --if (largeimg_singlebuf = '0') then
                        if (current_frame < 2) then
                           current_frame <= current_frame + 1;
                        else
                           current_frame <= 0;
                        end if;
                     --end if;
                  end if;
               end if;
               
            when READPIXEL => 
               state      <= WRITEPIXEL;
               firstpixel <= '1';
         
            when WRITEPIXEL =>
               firstpixel <= '0';
               if (largeimg_out_done = '1' or firstpixel = '1') then
                  
                  if (pixelcnt = 0) then
                     pixelcnt <= 1;
                     pixelpos <= pixelpos + 1;
                  else
                     pixelcnt  <= 0;
                     pixelpos2 <= pixelpos2 + 1;
                     if (pixelpos2 < 239) then
                        pixeladdress <= pixeladdress + 2;
                     else
                        state <= IDLE;
                     end if;
                  end if;

                  largeimg_out_req  <= '1';
                  case (pixelcnt) is
                     when 0 => 
                        largeimg_out_addr <= "1" & std_logic_vector(to_unsigned(pixeladdress + current_frame * 16#100000#, 25));
                        largeimg_out_data(31 downto  0) <= x"00" & linebuffer_data( 5 downto  0) & linebuffer_data( 5 downto  4) & linebuffer_data(11 downto  6) & linebuffer_data(11 downto 10) & linebuffer_data(17 downto 12) & linebuffer_data(17 downto 16);
                        largeimg_out_data(63 downto 32) <= x"00" & linebuffer_data(23 downto 18) & linebuffer_data(23 downto 22) & linebuffer_data(29 downto 24) & linebuffer_data(29 downto 28) & linebuffer_data(35 downto 30) & linebuffer_data(35 downto 34);
                     when 1 => 
                        largeimg_out_addr <= "1" & std_logic_vector(to_unsigned(pixeladdress + 512 + current_frame * 16#100000#, 25));
                        largeimg_out_data(31 downto  0) <= x"00" & linebuffer2_data( 5 downto  0) & linebuffer2_data( 5 downto  4) & linebuffer2_data(11 downto  6) & linebuffer2_data(11 downto 10) & linebuffer2_data(17 downto 12) & linebuffer2_data(17 downto 16);
                        largeimg_out_data(63 downto 32) <= x"00" & linebuffer2_data(23 downto 18) & linebuffer2_data(23 downto 22) & linebuffer2_data(29 downto 24) & linebuffer2_data(29 downto 28) & linebuffer2_data(35 downto 30) & linebuffer2_data(35 downto 34);
                     when others => null;
                  end case;
                  
               end if;
         
         end case;
         
         
   
      end if;
   end process;
   

end architecture;







-- Zynq Verilog 顶层混编适配包装层：保留原 gba_top integer 接口不变，仅将跨语言端口转为等效位宽 std_logic_vector 以便 XSim/Vivado 严格模式联合仿真
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity gba_top_zynq is
   generic
   (
      Softmap_GBA_Gamerom_ADDR : integer;
      Softmap_GBA_WRam_ADDR    : integer;
      Softmap_GBA_FLASH_ADDR   : integer;
      Softmap_GBA_EEPROM_ADDR  : integer;
      Softmap_SaveState_ADDR   : integer;
      Softmap_Rewind_ADDR      : integer;
      is_simu                  : integer := 0;
      turbosound               : integer := 0
   );
   port
   (
      clk100                : in     std_logic;
      pause_req             : in std_logic := '0';
      paused_ack            : out std_logic;
      GBA_on                : in     std_logic;
      GBA_lockspeed         : in     std_logic;
      GBA_cputurbo          : in     std_logic;
      GBA_flash_1m          : in     std_logic;
      CyclePrecalc          : in     std_logic_vector(15 downto 0);
      Underclock            : in     std_logic_vector(1 downto 0);
      MaxPakAddr            : in     std_logic_vector(24 downto 0);
      PerfEvents            : out std_logic_vector(23 downto 0) := (others => '0');
      CyclesMissing         : out    std_logic_vector(31 downto 0);
      CyclesVsyncSpeed      : out    std_logic_vector(31 downto 0);
      SramFlashEnable       : in     std_logic;
      Sram32KMirrorTest     : in     std_logic;
      memory_remap          : in     std_logic;
      increaseSSHeaderCount : in     std_logic;
      save_state            : in     std_logic;
      load_state            : in     std_logic;
      interframe_blend      : in     std_logic_vector(1 downto 0);
      maxpixels             : in     std_logic;
      shade_mode            : in     std_logic_vector(2 downto 0);
      hdmode2x_bg           : in     std_logic;
      hdmode2x_obj          : in     std_logic;
      specialmodule         : in     std_logic;
      solar_in              : in     std_logic_vector(2 downto 0);
      tilt                  : in     std_logic;
      rewind_on             : in     std_logic;
      rewind_active         : in     std_logic;
      savestate_number      : in     std_logic_vector(31 downto 0);
      RTC_timestampNew      : in     std_logic;
      RTC_timestampIn       : in     std_logic_vector(31 downto 0);
      RTC_timestampSaved    : in     std_logic_vector(31 downto 0);
      RTC_savedtimeIn       : in     std_logic_vector(41 downto 0);
      RTC_saveLoaded        : in     std_logic;
      RTC_timestampOut      : out    std_logic_vector(31 downto 0);
      RTC_savedtimeOut      : out    std_logic_vector(41 downto 0);
      RTC_inuse             : out    std_logic;
      cheat_clear           : in     std_logic;
      cheats_enabled        : in     std_logic;
      cheat_on              : in     std_logic;
      cheat_in              : in     std_logic_vector(127 downto 0);
      cheats_active         : out    std_logic;
      sdram_read_ena        : out    std_logic;
      sdram_read_done       : in     std_logic;
      sdram_read_addr       : out    std_logic_vector(24 downto 0);
      sdram_read_data       : in     std_logic_vector(31 downto 0);
      sdram_second_dword    : in     std_logic_vector(31 downto 0);
      bus_out_be            : out std_logic_vector(3 downto 0) := "1111";
      bus_out_Din           : out    std_logic_vector(31 downto 0);
      bus_out_Dout          : in     std_logic_vector(31 downto 0);
      bus_out_Adr           : out    std_logic_vector(25 downto 0);
      bus_out_rnw           : out    std_logic;
      bus_out_ena           : out    std_logic;
      bus_out_done          : in     std_logic;
      SAVE_out_Din          : out    std_logic_vector(63 downto 0);
      SAVE_out_Dout         : in     std_logic_vector(63 downto 0);
      SAVE_out_Adr          : out    std_logic_vector(25 downto 0);
      SAVE_out_rnw          : out    std_logic;
      SAVE_out_ena          : out    std_logic;
      SAVE_out_active       : out    std_logic;
      SAVE_out_be           : out    std_logic_vector(7 downto 0);
      SAVE_out_done         : in     std_logic;
      bios_wraddr           : in     std_logic_vector(11 downto 0);
      bios_wrdata           : in     std_logic_vector(31 downto 0);
      bios_wr               : in     std_logic;
      save_eeprom           : out    std_logic;
      save_sram             : out    std_logic;
      save_flash            : out    std_logic;
      load_done             : out    std_logic;
      KeyA                  : in     std_logic;
      KeyB                  : in     std_logic;
      KeySelect             : in     std_logic;
      KeyStart              : in     std_logic;
      KeyRight              : in     std_logic;
      KeyLeft               : in     std_logic;
      KeyUp                 : in     std_logic;
      KeyDown               : in     std_logic;
      KeyR                  : in     std_logic;
      KeyL                  : in     std_logic;
      AnalogTiltX           : in     signed(7 downto 0);
      AnalogTiltY           : in     signed(7 downto 0);
      Rumble                : out    std_logic;
      GBA_BusAddr           : in     std_logic_vector(27 downto 0);
      GBA_BusRnW            : in     std_logic;
      GBA_BusACC            : in     std_logic_vector(1 downto 0);
      GBA_BusWriteData      : in     std_logic_vector(31 downto 0);
      GBA_BusReadData       : out    std_logic_vector(31 downto 0);
      GBA_Bus_written       : in     std_logic;
      pixel_out_x           : out    std_logic_vector(7 downto 0);
      pixel_out_y           : out    std_logic_vector(7 downto 0);
      pixel_out_addr        : out    std_logic_vector(15 downto 0);
      pixel_out_data        : out    std_logic_vector(17 downto 0);
      pixel_out_we          : out    std_logic;
      largeimg_out_base     : out    std_logic_vector(31 downto 0);
      largeimg_out_addr     : out    std_logic_vector(25 downto 0);
      largeimg_out_data     : out    std_logic_vector(63 downto 0);
      largeimg_out_req      : out    std_logic;
      largeimg_out_done     : in     std_logic;
      largeimg_newframe     : in     std_logic;
      largeimg_singlebuf    : in     std_logic;
      sound_out_left        : out    std_logic_vector(15 downto 0);
      sound_out_right       : out    std_logic_vector(15 downto 0);
      debug_cpu_pc          : out    std_logic_vector(31 downto 0);
      debug_cpu_mixed       : out    std_logic_vector(31 downto 0);
      debug_cpu_r0          : out    std_logic_vector(31 downto 0);
      debug_cpu_r1          : out    std_logic_vector(31 downto 0);
      debug_cpu_r2          : out    std_logic_vector(31 downto 0);
      debug_cpu_r4          : out    std_logic_vector(31 downto 0);
      debug_cpu_cpuset      : out    std_logic_vector(31 downto 0);
      debug_irq             : out    std_logic_vector(31 downto 0);
      debug_irq_ext         : out    std_logic_vector(31 downto 0);
      debug_dma             : out    std_logic_vector(31 downto 0);
      debug_mem             : out    std_logic_vector(31 downto 0);
      debug_vram_regs0      : out    std_logic_vector(31 downto 0);
      debug_vram_regs1      : out    std_logic_vector(31 downto 0);
      debug_vram_regs2      : out    std_logic_vector(31 downto 0);
      debug_vram_regs3      : out    std_logic_vector(31 downto 0);
      debug_vram_regs4      : out    std_logic_vector(31 downto 0);
      debug_vram_hits       : out    std_logic_vector(31 downto 0);
      debug_vram_ring0      : out    std_logic_vector(31 downto 0);
      debug_vram_ring1      : out    std_logic_vector(31 downto 0);
      debug_vram_ring2      : out    std_logic_vector(31 downto 0);
      debug_vram_ring3      : out    std_logic_vector(31 downto 0);
      debug_vram_dist0      : out    std_logic_vector(31 downto 0);
      debug_vram_dist1      : out    std_logic_vector(31 downto 0);
      debug_dma_tr0         : out    std_logic_vector(31 downto 0);
      debug_dma_tr1         : out    std_logic_vector(31 downto 0);
      debug_dma_tr2         : out    std_logic_vector(31 downto 0);
      debug_dma_tr3         : out    std_logic_vector(31 downto 0);
      debug_dma_tr4         : out    std_logic_vector(31 downto 0);
      debug_dma_tr5         : out    std_logic_vector(31 downto 0);
      debug_dma_tr6         : out    std_logic_vector(31 downto 0);
      debug_dma_tr7         : out    std_logic_vector(31 downto 0);
      debug_dma_tr8         : out    std_logic_vector(31 downto 0);
      debug_wait0           : out    std_logic_vector(31 downto 0);
      debug_wait1           : out    std_logic_vector(31 downto 0);
      debug_wait2           : out    std_logic_vector(31 downto 0);
      debug_wait3           : out    std_logic_vector(31 downto 0);
      debug_internal        : out    std_logic_vector(31 downto 0)
   );
end entity;

architecture arch of gba_top_zynq is
   function int_to_sl(v : integer) return std_logic is
   begin
      if (v /= 0) then
         return '1';
      else
         return '0';
      end if;
   end function;

   signal pixel_out_x_int      : integer range 0 to 239;
   signal pixel_out_y_int      : integer range 0 to 159;
   signal pixel_out_addr_int   : integer range 0 to 38399;
   signal savestate_num_int    : integer;
   signal cycles_missing_int   : std_logic_vector(31 downto 0);
   signal largeimg_out_addr_i  : std_logic_vector(25 downto 0);
begin
   savestate_num_int <= to_integer(unsigned(savestate_number(2 downto 0)));
   pixel_out_x       <= std_logic_vector(to_unsigned(pixel_out_x_int, 8));
   pixel_out_y       <= std_logic_vector(to_unsigned(pixel_out_y_int, 8));
   pixel_out_addr    <= std_logic_vector(to_unsigned(pixel_out_addr_int, 16));
   CyclesMissing     <= cycles_missing_int;
   largeimg_out_addr <= largeimg_out_addr_i;

   u_gba_top : entity work.gba_top
      generic map (
         native_wram_be => true,
         Softmap_GBA_Gamerom_ADDR => Softmap_GBA_Gamerom_ADDR,
         Softmap_GBA_WRam_ADDR    => Softmap_GBA_WRam_ADDR,
         Softmap_GBA_FLASH_ADDR   => Softmap_GBA_FLASH_ADDR,
         Softmap_GBA_EEPROM_ADDR  => Softmap_GBA_EEPROM_ADDR,
         Softmap_SaveState_ADDR   => Softmap_SaveState_ADDR,
         Softmap_Rewind_ADDR      => Softmap_Rewind_ADDR,
         is_simu                  => int_to_sl(is_simu),
         turbosound               => int_to_sl(turbosound)
      )
      port map (
         clk100                => clk100,
         pause_req             => pause_req,
         paused_ack            => paused_ack,
         GBA_on                => GBA_on,
         GBA_lockspeed         => GBA_lockspeed,
         GBA_cputurbo          => GBA_cputurbo,
         GBA_flash_1m          => GBA_flash_1m,
         CyclePrecalc          => CyclePrecalc,
         Underclock            => Underclock,
         MaxPakAddr            => MaxPakAddr,
         PerfEvents            => PerfEvents,
         CyclesMissing         => cycles_missing_int,
         CyclesVsyncSpeed      => CyclesVsyncSpeed,
         SramFlashEnable       => SramFlashEnable,
         Sram32KMirrorTest     => Sram32KMirrorTest,
         memory_remap          => memory_remap,
         increaseSSHeaderCount => increaseSSHeaderCount,
         save_state            => save_state,
         load_state            => load_state,
         interframe_blend      => interframe_blend,
         maxpixels             => maxpixels,
         shade_mode            => shade_mode,
         hdmode2x_bg           => hdmode2x_bg,
         hdmode2x_obj          => hdmode2x_obj,
         specialmodule         => specialmodule,
         solar_in              => solar_in,
         tilt                  => tilt,
         rewind_on             => rewind_on,
         rewind_active         => rewind_active,
         savestate_number      => savestate_num_int,
         RTC_timestampNew      => RTC_timestampNew,
         RTC_timestampIn       => RTC_timestampIn,
         RTC_timestampSaved    => RTC_timestampSaved,
         RTC_savedtimeIn       => RTC_savedtimeIn,
         RTC_saveLoaded        => RTC_saveLoaded,
         RTC_timestampOut      => RTC_timestampOut,
         RTC_savedtimeOut      => RTC_savedtimeOut,
         RTC_inuse             => RTC_inuse,
         cheat_clear           => cheat_clear,
         cheats_enabled        => cheats_enabled,
         cheat_on              => cheat_on,
         cheat_in              => cheat_in,
         cheats_active         => cheats_active,
         sdram_read_ena        => sdram_read_ena,
         sdram_read_done       => sdram_read_done,
         sdram_read_addr       => sdram_read_addr,
         sdram_read_data       => sdram_read_data,
         sdram_second_dword    => sdram_second_dword,
         bus_out_be            => bus_out_be,
         bus_out_Din           => bus_out_Din,
         bus_out_Dout          => bus_out_Dout,
         bus_out_Adr           => bus_out_Adr,
         bus_out_rnw           => bus_out_rnw,
         bus_out_ena           => bus_out_ena,
         bus_out_done          => bus_out_done,
         SAVE_out_Din          => SAVE_out_Din,
         SAVE_out_Dout         => SAVE_out_Dout,
         SAVE_out_Adr          => SAVE_out_Adr,
         SAVE_out_rnw          => SAVE_out_rnw,
         SAVE_out_ena          => SAVE_out_ena,
         SAVE_out_active       => SAVE_out_active,
         SAVE_out_be           => SAVE_out_be,
         SAVE_out_done         => SAVE_out_done,
         bios_wraddr           => bios_wraddr,
         bios_wrdata           => bios_wrdata,
         bios_wr               => bios_wr,
         save_eeprom           => save_eeprom,
         save_sram             => save_sram,
         save_flash            => save_flash,
         load_done             => load_done,
         KeyA                  => KeyA,
         KeyB                  => KeyB,
         KeySelect             => KeySelect,
         KeyStart              => KeyStart,
         KeyRight              => KeyRight,
         KeyLeft               => KeyLeft,
         KeyUp                 => KeyUp,
         KeyDown               => KeyDown,
         KeyR                  => KeyR,
         KeyL                  => KeyL,
         AnalogTiltX           => AnalogTiltX,
         AnalogTiltY           => AnalogTiltY,
         Rumble                => Rumble,
         GBA_BusAddr           => GBA_BusAddr,
         GBA_BusRnW            => GBA_BusRnW,
         GBA_BusACC            => GBA_BusACC,
         GBA_BusWriteData      => GBA_BusWriteData,
         GBA_BusReadData       => GBA_BusReadData,
         GBA_Bus_written       => GBA_Bus_written,
         pixel_out_x           => pixel_out_x_int,
         pixel_out_y           => pixel_out_y_int,
         pixel_out_addr        => pixel_out_addr_int,
         pixel_out_data        => pixel_out_data,
         pixel_out_we          => pixel_out_we,
         largeimg_out_base     => largeimg_out_base,
         largeimg_out_addr     => largeimg_out_addr_i,
         largeimg_out_data     => largeimg_out_data,
         largeimg_out_req      => largeimg_out_req,
         largeimg_out_done     => largeimg_out_done,
         largeimg_newframe     => largeimg_newframe,
         largeimg_singlebuf    => largeimg_singlebuf,
         sound_out_left        => sound_out_left,
         sound_out_right       => sound_out_right,
         debug_cpu_pc          => debug_cpu_pc,
         debug_cpu_mixed       => debug_cpu_mixed,
         debug_cpu_r0          => debug_cpu_r0,
         debug_cpu_r1          => debug_cpu_r1,
         debug_cpu_r2          => debug_cpu_r2,
         debug_cpu_r4          => debug_cpu_r4,
         debug_cpu_cpuset      => debug_cpu_cpuset,
         debug_irq             => debug_irq,
         debug_irq_ext         => debug_irq_ext,
         debug_dma             => debug_dma,
         debug_mem             => debug_mem,
         debug_vram_regs0      => debug_vram_regs0,
         debug_vram_regs1      => debug_vram_regs1,
         debug_vram_regs2      => debug_vram_regs2,
         debug_vram_regs3      => debug_vram_regs3,
         debug_vram_regs4      => debug_vram_regs4,
         debug_vram_hits       => debug_vram_hits,
         debug_vram_ring0      => debug_vram_ring0,
         debug_vram_ring1      => debug_vram_ring1,
         debug_vram_ring2      => debug_vram_ring2,
         debug_vram_ring3      => debug_vram_ring3,
         debug_vram_dist0      => debug_vram_dist0,
         debug_vram_dist1      => debug_vram_dist1,
         debug_dma_tr0         => debug_dma_tr0,
         debug_dma_tr1         => debug_dma_tr1,
         debug_dma_tr2         => debug_dma_tr2,
         debug_dma_tr3         => debug_dma_tr3,
         debug_dma_tr4         => debug_dma_tr4,
         debug_dma_tr5         => debug_dma_tr5,
         debug_dma_tr6         => debug_dma_tr6,
         debug_dma_tr7         => debug_dma_tr7,
         debug_dma_tr8         => debug_dma_tr8,
         debug_wait0           => debug_wait0,
         debug_wait1           => debug_wait1,
         debug_wait2           => debug_wait2,
         debug_wait3           => debug_wait3,
         debug_internal        => debug_internal
      );
end architecture;
