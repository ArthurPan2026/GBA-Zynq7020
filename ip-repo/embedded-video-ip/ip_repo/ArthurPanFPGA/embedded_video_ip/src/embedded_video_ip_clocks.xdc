# EmbeddedVideoIP CDC policy.
# Only first-stage asynchronous data synchronizers use D-pin false paths.
# Same-domain sync stages, Gray stage-2, and reset-release D paths remain timed.
# Async CLR/PRE pins are handled separately; Gray stage-1 uses max-delay/skew.
# The serializer MMCM output dividers change only while video logic is reset.
# Each legal mode has its own clock model; different modes never coexist.
# Resolve the two active MMCM input clocks and the auto-derived clocks
# directly attached to its four output pins. Each generated profile clock uses
# the auto clock that drives its buffer input, avoiding an upstream master alias.
set evip_vga_in [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKIN1}]
set evip_hd_in [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKIN2}]
set evip_hd_root [get_clocks -quiet -of_objects $evip_hd_in]
set evip_vga_root [get_clocks -quiet -of_objects [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/hd_reference/CLKOUT1}]]
set evip_sd_root [get_clocks -quiet -of_objects [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/hd_reference/CLKOUT2}]]
set evip_hd_root_name [get_property NAME $evip_hd_root]
set evip_vga_root_name [get_property NAME $evip_vga_root]
set evip_sd_root_name [get_property NAME $evip_sd_root]
set evip_mmcm_clkout0 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT0}]
set evip_mmcm_clkout1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT1}]
set evip_mmcm_clkout2 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT2}]
set evip_mmcm_clkout3 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT3}]
set evip_tmds_bufio_i [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_tmds_bufio/I}]
set evip_serdes_bufr_i [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_serdes_bufr/I}]
set evip_logic_pixel_i [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/logic_pixel_buffer/I}]
set evip_monitor_buffer_i [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serial_monitor_buffer/I}]
set evip_hd_serial_master [get_clocks -quiet -of_objects $evip_mmcm_clkout0 -filter "MASTER_CLOCK == $evip_hd_root_name"]
set evip_hd_serdes_master [get_clocks -quiet -of_objects $evip_mmcm_clkout1 -filter "MASTER_CLOCK == $evip_hd_root_name"]
set evip_hd_pixel_master [get_clocks -quiet -of_objects $evip_mmcm_clkout2 -filter "MASTER_CLOCK == $evip_hd_root_name"]
set evip_hd_monitor_master [get_clocks -quiet -of_objects $evip_mmcm_clkout3 -filter "MASTER_CLOCK == $evip_hd_root_name"]
set evip_vga_serial_master [get_clocks -quiet -of_objects $evip_mmcm_clkout0 -filter "MASTER_CLOCK == $evip_vga_root_name"]
set evip_sd_serial_master [get_clocks -quiet -of_objects $evip_mmcm_clkout0 -filter "MASTER_CLOCK == $evip_sd_root_name"]
set evip_vga_serdes_master [get_clocks -quiet -of_objects $evip_mmcm_clkout1 -filter "MASTER_CLOCK == $evip_vga_root_name"]
set evip_sd_serdes_master [get_clocks -quiet -of_objects $evip_mmcm_clkout1 -filter "MASTER_CLOCK == $evip_sd_root_name"]
set evip_vga_pixel_master [get_clocks -quiet -of_objects $evip_mmcm_clkout2 -filter "MASTER_CLOCK == $evip_vga_root_name"]
set evip_sd_pixel_master [get_clocks -quiet -of_objects $evip_mmcm_clkout2 -filter "MASTER_CLOCK == $evip_sd_root_name"]
set evip_vga_monitor_master [get_clocks -quiet -of_objects $evip_mmcm_clkout3 -filter "MASTER_CLOCK == $evip_vga_root_name"]
set evip_sd_monitor_master [get_clocks -quiet -of_objects $evip_mmcm_clkout3 -filter "MASTER_CLOCK == $evip_sd_root_name"]

set evip_hd_pixel_raw_name [get_property NAME $evip_hd_serdes_master]
set evip_vga_pixel_raw_name [get_property NAME $evip_vga_serdes_master]
set evip_sd_pixel_raw_name [get_property NAME $evip_sd_serdes_master]
set evip_serializer_auto_pins [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKFBOUT || NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT0 || NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT1 || NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT2 || NAME =~ *video_output/clocks/serializer_mmcm/CLKOUT3 || NAME =~ *video_output/clocks/u_serdes_bufr/O}]
set evip_hd_auto_clocks [get_clocks -quiet -of_objects $evip_serializer_auto_pins -filter "NAME !~ evip_* && (MASTER_CLOCK == $evip_hd_root_name || MASTER_CLOCK == $evip_hd_pixel_raw_name)"]
set evip_vga_auto_clocks [get_clocks -quiet -of_objects $evip_serializer_auto_pins -filter "NAME !~ evip_* && (MASTER_CLOCK == $evip_vga_root_name || MASTER_CLOCK == $evip_vga_pixel_raw_name)"]
set evip_sd_auto_clocks [get_clocks -quiet -of_objects $evip_serializer_auto_pins -filter "NAME !~ evip_* && (MASTER_CLOCK == $evip_sd_root_name || MASTER_CLOCK == $evip_sd_pixel_raw_name)"]


create_generated_clock -name evip_480_serial -add -source $evip_tmds_bufio_i -master_clock $evip_vga_serial_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_tmds_bufio/O}]
create_generated_clock -name evip_sd_serial -add -source $evip_tmds_bufio_i -master_clock $evip_sd_serial_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_tmds_bufio/O}]
create_generated_clock -name evip_480_serdes -add -source $evip_serdes_bufr_i -master_clock $evip_vga_serdes_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_serdes_bufr/O}]
create_generated_clock -name evip_sd_serdes -add -source $evip_serdes_bufr_i -master_clock $evip_sd_serdes_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_serdes_bufr/O}]
create_generated_clock -name evip_480_pixel -add -source $evip_logic_pixel_i -master_clock $evip_vga_pixel_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/logic_pixel_buffer/O}]
create_generated_clock -name evip_sd_pixel -add -source $evip_logic_pixel_i -master_clock $evip_sd_pixel_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/logic_pixel_buffer/O}]
create_generated_clock -name evip_480_monitor -add -source $evip_monitor_buffer_i -master_clock $evip_vga_monitor_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serial_monitor_buffer/O}]
create_generated_clock -name evip_sd_monitor -add -source $evip_monitor_buffer_i -master_clock $evip_sd_monitor_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serial_monitor_buffer/O}]
create_generated_clock -name evip_720_serial -add -source $evip_tmds_bufio_i -master_clock $evip_hd_serial_master -multiply_by 4 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_tmds_bufio/O}]
create_generated_clock -name evip_720_serdes -add -source $evip_serdes_bufr_i -master_clock $evip_hd_serdes_master -multiply_by 4 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_serdes_bufr/O}]
create_generated_clock -name evip_720_pixel -add -source $evip_logic_pixel_i -master_clock $evip_hd_pixel_master -multiply_by 4 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/logic_pixel_buffer/O}]
create_generated_clock -name evip_720_monitor -add -source $evip_monitor_buffer_i -master_clock $evip_hd_monitor_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serial_monitor_buffer/O}]
create_generated_clock -name evip_1080p30_serial -add -source $evip_tmds_bufio_i -master_clock $evip_hd_serial_master -multiply_by 4 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_tmds_bufio/O}]
create_generated_clock -name evip_1080p30_serdes -add -source $evip_serdes_bufr_i -master_clock $evip_hd_serdes_master -multiply_by 4 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_serdes_bufr/O}]
create_generated_clock -name evip_1080p30_pixel -add -source $evip_logic_pixel_i -master_clock $evip_hd_pixel_master -multiply_by 4 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/logic_pixel_buffer/O}]
create_generated_clock -name evip_1080p30_monitor -add -source $evip_monitor_buffer_i -master_clock $evip_hd_monitor_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serial_monitor_buffer/O}]
create_generated_clock -name evip_1080p60_serial -add -source $evip_tmds_bufio_i -master_clock $evip_hd_serial_master -multiply_by 8 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_tmds_bufio/O}]
create_generated_clock -name evip_1080p60_serdes -add -source $evip_serdes_bufr_i -master_clock $evip_hd_serdes_master -multiply_by 8 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/u_serdes_bufr/O}]
create_generated_clock -name evip_1080p60_pixel -add -source $evip_logic_pixel_i -master_clock $evip_hd_pixel_master -multiply_by 8 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/logic_pixel_buffer/O}]
create_generated_clock -name evip_1080p60_monitor -add -source $evip_monitor_buffer_i -master_clock $evip_hd_monitor_master -multiply_by 1 -divide_by 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serial_monitor_buffer/O}]
# BEGIN EVIP_RUNTIME_PROFILE_GROUPS
# Each dynamic profile is selected only while the serializer MMCM is reset.
set_clock_groups -name evip_runtime_modes -physically_exclusive \
  -group [get_clocks evip_480_*] -group [get_clocks evip_720_*] \
  -group [get_clocks evip_1080p30_*] -group [get_clocks evip_1080p60_*] \
  -group $evip_hd_auto_clocks \
  -group [get_clocks evip_sd_*] -group $evip_sd_auto_clocks \
  -group $evip_vga_auto_clocks
# END EVIP_RUNTIME_PROFILE_GROUPS

set evip_first_stage_d_pins [get_pins -quiet -of_objects [get_cells -quiet -hier -filter {ASYNC_REG == TRUE && NAME =~ *meta* && NAME !~ *gain_meta_reg* && NAME !~ *phy_errors_meta_reg*}] -filter {REF_PIN_NAME == D}]

set_false_path -quiet \
  -from [get_clocks -quiet -of_objects [get_ports -quiet aclk]] \
  -to $evip_first_stage_d_pins
set_false_path -quiet \
  -from [get_clocks -quiet -of_objects [get_ports -quiet audio_pcm_clk]] \
  -to $evip_first_stage_d_pins
set_false_path -quiet \
  -from [get_clocks -quiet -include_generated_clocks -of_objects [get_ports -quiet hdmi_ref_clk]] \
  -to $evip_first_stage_d_pins
set_false_path -quiet \
  -from [get_clocks -quiet evip_*] \
  -to $evip_first_stage_d_pins

# MMCM LOCKED is asynchronous; exclude only the first stage of each lock synchronizer.
set_false_path -quiet -to [get_pins -quiet -hier -filter {NAME =~ *lock_sync_reg?0?/D}]

set_false_path -quiet \
  -from [get_clocks -quiet -of_objects [get_ports -quiet aclk]] \
  -to [get_pins -quiet -of_objects [get_cells -quiet -hier -filter {ASYNC_REG == TRUE}] -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set_false_path -quiet \
  -from [get_clocks -quiet -of_objects [get_ports -quiet audio_pcm_clk]] \
  -to [get_pins -quiet -of_objects [get_cells -quiet -hier -filter {ASYNC_REG == TRUE}] -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set_false_path -quiet \
  -from [get_clocks -quiet -include_generated_clocks -of_objects [get_ports -quiet hdmi_ref_clk]] \
  -to [get_pins -quiet -of_objects [get_cells -quiet -hier -filter {ASYNC_REG == TRUE}] -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set_false_path -quiet \
  -from [get_clocks -quiet evip_*] \
  -to [get_pins -quiet -of_objects [get_cells -quiet -hier -filter {ASYNC_REG == TRUE}] -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]

# Audio samples become visible in the pixel domain only after the write pointer
# has crossed the FIFO's two-stage synchronizer. The distributed-RAM data bus is
# therefore an asynchronous FIFO payload path, not a same-edge clock path. Keep
# the exception limited to the capture registers; Gray pointers stay constrained.
set_false_path -quiet \
  -from [get_clocks -quiet -of_objects [get_ports -quiet audio_pcm_clk]] \
  -to [get_pins -quiet -hier -filter {NAME =~ *gain_sample_left_reg*/D || NAME =~ *gain_sample_right_reg*/D}]

# Bound both directions of the asynchronous FIFO Gray-pointer bus.
# Video FIFO pointers cross independent AXI and runtime pixel clocks.
set video_gray [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr*src_gray_ff_reg*}]
set video_sync [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr*dest_graysync_ff_reg*}]
set_max_delay -quiet -datapath_only 5.0 -from $video_gray -to $video_sync
# Each XPM pointer (including count replicas) is an independent Gray bus.
set_bus_skew -quiet 4.0 -from [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.rd_pntr_cdc_inst/src_gray_ff_reg*}] -to [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.rd_pntr_cdc_inst/dest_graysync_ff_reg*}]
set_bus_skew -quiet 4.0 -from [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.rd_pntr_cdc_dc_inst/src_gray_ff_reg*}] -to [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.rd_pntr_cdc_dc_inst/dest_graysync_ff_reg*}]
set_bus_skew -quiet 4.0 -from [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.wr_pntr_cdc_inst/src_gray_ff_reg*}] -to [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.wr_pntr_cdc_inst/dest_graysync_ff_reg*}]
set_bus_skew -quiet 4.0 -from [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.wr_pntr_cdc_dc_inst/src_gray_ff_reg*}] -to [get_cells -quiet -hier -filter {NAME =~ *gen_cdc_pntr.wr_pntr_cdc_dc_inst/dest_graysync_ff_reg*}]
# Limit only the asynchronous input to stage zero of each XPM synchronizer.
set video_status_src [get_cells -hier -filter {NAME =~ *SYNC_INST/locked_reg* || NAME =~ *gen_rst_ic.fifo_wr_rst_ic_reg* || NAME =~ *gen_rst_ic.fifo_rd_rst_ic_reg*}]
set_max_delay -datapath_only 5.0 -from $video_status_src -to [get_pins -hier -regexp {.*(CDC_SINGLE_LOCKED_INST/xpm_cdc_single_inst|xpm_fifo_rst_inst/gen_rst_ic\.(wrst_rd|rrst_wr)_inst)/syncstages_ff_reg\[0\]/D}]
set evip_audio_gray_bus_skew_ns 5.500
# rd_gray is clocked by the pixel source; 1080p60 is the fastest mode (6.734 ns).
set_max_delay -quiet -datapath_only 6.734 \
  -from [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/rd_gray_reg*}] \
  -to [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/rd_gray_wsync1_reg*}]
set_bus_skew -quiet $evip_audio_gray_bus_skew_ns \
  -from [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/rd_gray_reg*}] \
  -to [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/rd_gray_wsync1_reg*}]
set_max_delay -quiet -datapath_only 8.000 \
  -from [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/wr_gray_reg*}] \
  -to [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/wr_gray_rsync1_reg*}]
set_bus_skew -quiet $evip_audio_gray_bus_skew_ns \
  -from [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/wr_gray_reg*}] \
  -to [get_cells -quiet -hier -filter {NAME =~ *u_audio_fifo/wr_gray_rsync1_reg*}]

# Request synchronization takes two pixel edges; settle the held payload by
# the following edge. Bound source-to-stage-one delay to 12ns (<2*Tpixel=13.468ns).
set evip_audio_gain_bus_skew_ns 5.500
set_max_delay -quiet -datapath_only 12.000 \
  -from [get_cells -quiet -hier -filter {NAME =~ *u_audio_gain_cdc/src_gain_hold_reg*}] \
  -to [get_cells -quiet -hier -filter {NAME =~ *u_audio_gain_cdc/gain_meta_reg*}]
set_bus_skew -quiet $evip_audio_gain_bus_skew_ns \
  -from [get_cells -quiet -hier -filter {NAME =~ *u_audio_gain_cdc/src_gain_hold_reg*}] \
  -to [get_cells -quiet -hier -filter {NAME =~ *u_audio_gain_cdc/gain_meta_reg*}]

# Runtime audio control and status are separate held-data handshakes.
foreach bridge {command_sync status_sync} {
  set held [get_cells -quiet -hier -filter "NAME =~ *$bridge/src_gain_hold_reg*"]
  set sampled [get_cells -quiet -hier -filter "NAME =~ *$bridge/gain_meta_reg*"]
  if {[llength $held] && [llength $sampled]} {
    set_max_delay -datapath_only 8.000 -from $held -to $sampled
    set_bus_skew 5.500 -from $held -to $sampled
  }
}
# Limit only the first sampling edge of the three single-bit event chains.
set evip_audio_events [get_pins -quiet -hier -regexp {.*(measure/edge_sync|u_audio_packet_source/.*req_sync|engine/accept_sync)_reg\[0\]/D}]
if {[llength $evip_audio_events]} {
  set_max_delay -datapath_only 6.000 -to $evip_audio_events
}

# CLKINSEL selects the active MMCM reference only while the MMCM is reset.
set_false_path -quiet -to [get_pins -quiet -hier -filter {NAME =~ *serializer_mmcm/CLKINSEL}]
