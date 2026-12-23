# 把分散的HDMI视频单元替换成单一EmbeddedVideoIP复合IP。
proc evip_bd_disconnect_pin {pin_path} {
    set pin [get_bd_pins -quiet $pin_path]
    if {[llength $pin] == 0} { return }
    set nets [get_bd_nets -quiet -of_objects $pin]
    foreach net $nets {
        disconnect_bd_net $net $pin
    }
}

proc evip_bd_disconnect_intf {pin_path} {
    set pin [get_bd_intf_pins -quiet $pin_path]
    if {[llength $pin] == 0} { return }
    set nets [get_bd_intf_nets -quiet -of_objects $pin]
    foreach net $nets {
        disconnect_bd_intf_net $net $pin
    }
}

proc evip_bd_delete_cell {cell_name} {
    set cell [get_bd_cells -quiet $cell_name]
    if {[llength $cell] == 0} { return }
    foreach pin [get_bd_pins -quiet -of_objects $cell] {
        set nets [get_bd_nets -quiet -of_objects $pin]
        foreach net $nets {
            disconnect_bd_net $net $pin
        }
    }
    foreach pin [get_bd_intf_pins -quiet -of_objects $cell] {
        set nets [get_bd_intf_nets -quiet -of_objects $pin]
        foreach net $nets {
            disconnect_bd_intf_net $net $pin
        }
    }
    delete_bd_objs $cell
}

proc evip_bd_delete_ports {port_names} {
    foreach port_name $port_names {
        set port [get_bd_ports -quiet $port_name]
        if {[llength $port] > 0} {
            set nets [get_bd_nets -quiet -of_objects $port]
            foreach net $nets {
                disconnect_bd_net $net $port
            }
            delete_bd_objs $port
        }
    }
}

proc evip_validate_tmds_interface_repo {evip_ip_repo} {
    set interface_dir [file join $evip_ip_repo if tmds_v1_0]
    foreach filename {tmds.xml tmds_rtl.xml} {
        set definition [file join $interface_dir $filename]
        if {![file isfile $definition]} {
            error "EmbeddedVideoIP TMDS interface definition is missing: $definition"
        }
    }
}


proc evip_bd_set_tx_config {cell} {
    global evip_supported_vics
    global evip_dvi_only evip_enable_hdmi_audio evip_audio_sample_rate_hz
    global evip_axi_addr_width evip_colorimetry evip_ycc_range

    set_property -dict [list \
        CONFIG.DIRECTION 0 \
        CONFIG.MANAGED_AUDIO 1 CONFIG.AUDIO_REALTIME 1 \
        CONFIG.AUDIO_TAGGED 1 CONFIG.EXTERNAL_AUDIO_REF 1 \
        CONFIG.SUPPORTED_VICS $evip_supported_vics \
        CONFIG.DVI_ONLY $evip_dvi_only \
        CONFIG.ENABLE_HDMI_AUDIO $evip_enable_hdmi_audio \
        CONFIG.AUDIO_SAMPLE_RATE_HZ $evip_audio_sample_rate_hz \
        CONFIG.AXI_ADDR_WIDTH $evip_axi_addr_width \
        CONFIG.COLORIMETRY $evip_colorimetry \
        CONFIG.YCC_RANGE $evip_ycc_range \
    ] $cell
}
proc evip_bd_configure_composite {} {
    global repo_root
    global evip_vlnv evip_subset_converter_vlnv
    global evip_dvi_only evip_enable_hdmi_audio evip_audio_sample_rate_hz
    global evip_axi_addr_width evip_colorimetry evip_ycc_range
    global evip_control_offset evip_video_cfg_control_offset
    global evip_video_cfg_control_range

    # A regenerated seed BD already contains the current composite IP and its
    # validated AXI address path. Keep that hierarchy intact on later rebuilds.
    set existing_pipeline [get_bd_cells -quiet hdmi_video_pipeline]
    set existing_clock [get_bd_cells -quiet hdmi_video_ctrl_clock]
    set existing_ctrl_ic [get_bd_cells -quiet hdmi_video_ctrl_ic]
    set existing_subset [get_bd_cells -quiet hdmi_xrgb_to_rbg]
    set existing_scaler [get_bd_cells -quiet hdmi_gba_nn_canvas]
    set existing_vpss [get_bd_cells -quiet hdmi_vpss]
    set existing_vpss_segs [get_bd_addr_segs -quiet -filter {NAME =~ *SEG_hdmi_vpss_*}]
    set existing_route [get_bd_cells -quiet hdmi_video_mode_route]
    set existing_pad [get_bd_cells -quiet hdmi_axis_frame_pad]
    set existing_gpio [get_bd_cells -quiet hdmi_video_cfg_gpio]
    set existing_cfg_slice [get_bd_cells -quiet hdmi_video_cfg_slice]
    set existing_cfg_bus_slice [get_bd_cells -quiet hdmi_video_cfg_bus_slice]
    if {[llength $existing_pipeline] && [get_property VLNV $existing_pipeline] ne $evip_vlnv} {
        evip_bd_disconnect_intf hdmi_video_pipeline/s_axis_audio_pcm
        upgrade_bd_cells -vlnv $evip_vlnv $existing_pipeline
        set existing_pipeline [get_bd_cells hdmi_video_pipeline]
    }
    set existing_stream_reset_slice [get_bd_cells -quiet hdmi_video_stream_reset_slice]
    if {[llength $existing_pipeline] == 1 && [llength $existing_clock] == 1 &&
        [llength $existing_ctrl_ic] == 1 && [llength $existing_subset] == 1 &&
        [llength $existing_scaler] == 1 && [llength $existing_vpss] == 0 &&
        [llength $existing_vpss_segs] == 0 &&
        [llength $existing_route] == 1 && [llength $existing_pad] == 0 &&
        [llength $existing_gpio] == 1 &&
        [llength $existing_cfg_slice] == 1 &&
        [llength $existing_cfg_bus_slice] == 1 &&
        [llength $existing_stream_reset_slice] == 1 &&
        [get_property VLNV $existing_pipeline] eq $evip_vlnv} {
        # The consumer may import a newer coreRevision under the same VLNV.
        # Upgrade this existing BD cell before writing parameters; otherwise
        # Vivado rejects set_property because the cell remains revision-locked.
        set evip_upgraded_cells [upgrade_bd_cells $existing_pipeline]
        set existing_pipeline [get_bd_cells -quiet hdmi_video_pipeline]
        if {[llength $existing_pipeline] != 1} {
            error "EmbeddedVideoIP cell disappeared during upgrade_bd_cells."
        }
        if {[get_property VLNV $existing_pipeline] ne $evip_vlnv} {
            error "EmbeddedVideoIP BD cell VLNV changed during core upgrade."
        }
        set_property CONFIG.NUM_MI {4} $existing_ctrl_ic
        evip_bd_set_tx_config $existing_pipeline
        # The fresh-BD path below marks the Verilog-2001 glue as FILE_TYPE
        # Verilog before creating module-ref cells. Keep the reuse path
        # consistent before refreshing the route module interface.
        set route_source [file join $repo_root src rtl video gba_axis_video_mode_route.sv]
        if {![file isfile $route_source]} {
            error "GBA video route source is missing: $route_source"
        }
        set route_source_objects [get_files -quiet -of_objects \
            [get_filesets sources_1] $route_source]
        if {[llength $route_source_objects] == 0} {
            add_files -norecurse -fileset sources_1 $route_source
            set route_source_objects [get_files -quiet -of_objects \
                [get_filesets sources_1] $route_source]
        }
        if {[llength $route_source_objects] != 1} {
            error "Expected exactly one GBA video route source: $route_source"
        }
        set_property FILE_TYPE {Verilog} $route_source_objects
        set route_bd_wrapper_source [file join $repo_root src rtl video gba_axis_video_mode_route_bd.v]
        if {![file isfile $route_bd_wrapper_source]} {
            error "GBA video route BD wrapper is missing: $route_bd_wrapper_source"
        }
        set route_bd_wrapper_objects [get_files -quiet -of_objects \
            [get_filesets sources_1] $route_bd_wrapper_source]
        if {[llength $route_bd_wrapper_objects] == 0} {
            add_files -norecurse -fileset sources_1 $route_bd_wrapper_source
            set route_bd_wrapper_objects [get_files -quiet -of_objects \
                [get_filesets sources_1] $route_bd_wrapper_source]
        }
        if {[llength $route_bd_wrapper_objects] != 1} {
            error "Expected exactly one GBA video route BD wrapper: $route_bd_wrapper_source"
        }
        set_property FILE_TYPE {Verilog} $route_bd_wrapper_objects
        update_compile_order -fileset sources_1
        delete_bd_objs $existing_route
        create_bd_cell -type module -reference gba_axis_video_mode_route_bd hdmi_video_mode_route
        set existing_route [get_bd_cells -quiet hdmi_video_mode_route]
        set existing_scaler [get_bd_cells -quiet hdmi_gba_nn_canvas]
        set_property -dict [list \
            CONFIG.C_IS_DUAL {1} \
            CONFIG.C_GPIO_WIDTH {5} \
            CONFIG.C_ALL_INPUTS {0} \
            CONFIG.C_ALL_OUTPUTS {1} \
            CONFIG.C_GPIO2_WIDTH {32} \
            CONFIG.C_ALL_INPUTS_2 {1} \
            CONFIG.C_ALL_OUTPUTS_2 {0} \
            CONFIG.C_DOUT_DEFAULT {0x0}] $existing_gpio
        set_property -dict [list \
            CONFIG.DIN_WIDTH {5} CONFIG.DIN_FROM {3} CONFIG.DIN_TO {3}] \
            $existing_cfg_slice
        set_property -dict [list \
            CONFIG.DIN_WIDTH {5} CONFIG.DIN_FROM {3} CONFIG.DIN_TO {0}] \
            $existing_cfg_bus_slice
        set_property -dict [list \
            CONFIG.DIN_WIDTH {5} CONFIG.DIN_FROM {4} CONFIG.DIN_TO {4}] \
            $existing_stream_reset_slice
        foreach pin [list \
            [get_bd_pins $existing_route/scaler_protocol_error_sticky] \
            [get_bd_pins $existing_route/debug_status] \
            [get_bd_pins $existing_gpio/gpio2_io_i]] {
            evip_bd_disconnect_pin $pin
        }
        # Module refresh can propagate the upstream XRGB width through the converter.
        set_property -dict [list CONFIG.M_TDATA_NUM_BYTES.VALUE_SRC USER \
            CONFIG.M_TDATA_NUM_BYTES 3 CONFIG.M_HAS_TKEEP 0 \
            CONFIG.TDATA_REMAP {tdata[23:16],tdata[7:0],tdata[15:8]}] $existing_subset
        connect_bd_intf_net [get_bd_intf_pins hdmi_xrgb_to_rbg/M_AXIS] \
            [get_bd_intf_pins $existing_route/s_axis_raw]
        connect_bd_intf_net [get_bd_intf_pins $existing_route/m_axis_scaler] \
            [get_bd_intf_pins $existing_scaler/s_axis]
        connect_bd_intf_net [get_bd_intf_pins $existing_scaler/m_axis] \
            [get_bd_intf_pins $existing_route/s_axis_scaled]
        connect_bd_intf_net [get_bd_intf_pins $existing_route/m_axis] \
            [get_bd_intf_pins hdmi_video_pipeline/s_axis_video]
        connect_bd_net [get_bd_pins hdmi_video_cfg_bus_slice/Dout] \
            [get_bd_pins $existing_route/cfg]
        connect_bd_net [get_bd_pins hdmi_video_stream_reset_slice/Dout] \
            [get_bd_pins $existing_route/stream_flushn]
        connect_bd_net [get_bd_pins $existing_scaler/protocol_error_sticky] \
            [get_bd_pins $existing_route/scaler_protocol_error_sticky]
        connect_bd_net [get_bd_pins $existing_route/debug_status] \
            [get_bd_pins $existing_gpio/gpio2_io_i]
        evip_bd_configure_150m_video
        return
    }

    # Recreate peripherals on the AXI fabric being replaced, including
    # the original vendor's audio cell and its external I2S ports.
    foreach seg [get_bd_addr_segs -quiet -filter {NAME == "SEG_audio_ctrl" || NAME == "SEG_led_ctrl"}] {
        delete_bd_objs $seg
    }
    foreach name {audio audio_ready led_ctrl} {evip_bd_delete_cell $name}
    evip_bd_delete_ports {mclk_out bclk tx_lrclk rx_lrclk tx_sdata rx_sdata codec_muten leds}
    # 先断开旧控制通道，再删除旧视频输出、VTC、Clock Wizard 和 TMDS 发送器。
    foreach path {
        axi_ctrl_ic/M03_AXI
        hdmi_video_ctrl_clock/S_AXI
        hdmi_video_ctrl_clock/M_AXI
        hdmi_vdma/M_AXIS_MM2S
        gba_pl_top_0/audio_pcm
    } {
        evip_bd_disconnect_intf $path
    }

    # The seed BD may already contain the previous composite IP address map.
    # Remove it before replacing the hierarchy so the new AXI path is rebuilt.
    set old_video_segs [get_bd_addr_segs -quiet -filter {NAME =~ *SEG_hdmi_video_*}]
    if {[llength $old_video_segs] > 0} {
        delete_bd_objs $old_video_segs
    }
    set old_vpss_segs [get_bd_addr_segs -quiet -filter {NAME =~ *SEG_hdmi_vpss_*}]
    if {[llength $old_vpss_segs] > 0} {
        delete_bd_objs $old_vpss_segs
    }
    foreach cell_name {
        hdmi_video_pipeline hdmi_video_ctrl_clock hdmi_video_ctrl_ic
        hdmi_xrgb_to_rbg hdmi_vpss hdmi_video_mode_route
        hdmi_gba_nn_canvas hdmi_axis_frame_pad hdmi_video_cfg_gpio hdmi_video_cfg_slice
        hdmi_video_cfg_bus_slice hdmi_video_stream_reset_slice
        hdmi_vid_out hdmi_tc
        hdmi_clk_gen hdmi_dvi_enc hdmi_vid_reset_inv rst_serial rst_pixel
        hdmi_rgb_pack hdmi_video_unused_zero32 hdmi_video_unused_zero1
    } {
        evip_bd_delete_cell $cell_name
    }
    foreach cell [get_bd_cells -quiet -filter {NAME =~ hdmi_rgb_pack_*}] {
        evip_bd_delete_cell [get_property NAME $cell]
    }

    # 保留现有 TMDS 外部接口，断开旧发送器的连接；稍后接入 EmbeddedVideoIP。
    set tmds_port [get_bd_intf_ports -quiet tmds_tx]
    if {[llength $tmds_port] > 0} {
        foreach net [get_bd_intf_nets -quiet -of_objects $tmds_port] {
            disconnect_bd_intf_net $net $tmds_port
        }
        # Recreate the external bus from the current project-owned VLNV so
        # Vivado does not retain the interface type from the previous IP seed.
        delete_bd_objs $tmds_port
    }

    # Install the GBA route and its fixed integer scaler. The scaler emits the
    # full canvas, while LVGL bypasses it and already supplies a native canvas.
    global repo_root
    set obsolete_pad_source [get_files -quiet -of_objects \
        [get_filesets sources_1] [file join $repo_root src rtl video gba_axis_frame_pad.sv]]
    if {[llength $obsolete_pad_source] > 0} {
        remove_files -fileset sources_1 $obsolete_pad_source
    }
    foreach source_file [list \
        [file join $repo_root src rtl video gba_axis_video_mode_route.sv] \
        [file join $repo_root src rtl video gba_axis_video_mode_route_bd.v] \
        [file join $repo_root src rtl video gba_axis_nn_canvas.sv]] {
        if {![file isfile $source_file]} {
            error "GBA video source is missing: $source_file"
        }
        set source_objects [get_files -quiet -of_objects [get_filesets sources_1] $source_file]
        if {[llength $source_objects] == 0} {
            add_files -norecurse -fileset sources_1 $source_file
            set source_objects [get_files -quiet -of_objects [get_filesets sources_1] $source_file]
        }
        if {[llength $source_objects] != 1} {
            error "Expected exactly one GBA video source: $source_file"
        }
        # The glue uses only Verilog-2001 constructs. Vivado BD module
        # references support Verilog/VHDL top files but reject SystemVerilog
        # tops; set the source type explicitly so create_bd_cell can resolve it.
        set_property FILE_TYPE {Verilog} $source_objects
    }
    update_compile_order -fileset sources_1

    create_bd_cell -type ip -vlnv $evip_vlnv hdmi_video_pipeline
    evip_bd_set_tx_config [get_bd_cells hdmi_video_pipeline]

    create_bd_cell -type ip -vlnv $evip_subset_converter_vlnv hdmi_xrgb_to_rbg
    set_property -dict [list \
        CONFIG.S_TDATA_NUM_BYTES.VALUE_SRC {USER} \
        CONFIG.S_TDATA_NUM_BYTES {4} \
        CONFIG.M_TDATA_NUM_BYTES.VALUE_SRC {USER} \
        CONFIG.M_TDATA_NUM_BYTES {3} \
        CONFIG.S_TUSER_WIDTH {1} \
        CONFIG.M_TUSER_WIDTH {1} \
        CONFIG.S_HAS_TKEEP {1} \
        CONFIG.M_HAS_TKEEP {0} \
        CONFIG.S_HAS_TLAST {1} \
        CONFIG.M_HAS_TLAST {1} \
        CONFIG.TDATA_REMAP {tdata[23:16],tdata[7:0],tdata[15:8]} \
        CONFIG.TUSER_REMAP {tuser[0]} \
        CONFIG.TLAST_REMAP {tlast[0]}] [get_bd_cells hdmi_xrgb_to_rbg]

    create_bd_cell -type module -reference gba_axis_video_mode_route_bd hdmi_video_mode_route
    create_bd_cell -type module -reference gba_axis_nn_canvas hdmi_gba_nn_canvas

    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 hdmi_video_cfg_gpio
    set_property -dict [list \
        CONFIG.C_IS_DUAL {1} \
        CONFIG.C_GPIO_WIDTH {5} \
        CONFIG.C_ALL_INPUTS {0} \
        CONFIG.C_ALL_OUTPUTS {1} \
        CONFIG.C_GPIO2_WIDTH {32} \
        CONFIG.C_ALL_INPUTS_2 {1} \
        CONFIG.C_ALL_OUTPUTS_2 {0} \
        CONFIG.C_DOUT_DEFAULT {0x0}] [get_bd_cells hdmi_video_cfg_gpio]
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlslice:1.0 hdmi_video_cfg_slice
    set_property -dict [list \
        CONFIG.DIN_WIDTH {5} \
        CONFIG.DIN_FROM {3} \
        CONFIG.DIN_TO {3}] [get_bd_cells hdmi_video_cfg_slice]
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlslice:1.0 hdmi_video_cfg_bus_slice
    set_property -dict [list \
        CONFIG.DIN_WIDTH {5} \
        CONFIG.DIN_FROM {3} \
        CONFIG.DIN_TO {0}] [get_bd_cells hdmi_video_cfg_bus_slice]
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlslice:1.0 hdmi_video_stream_reset_slice
    set_property -dict [list \
        CONFIG.DIN_WIDTH {5} \
        CONFIG.DIN_FROM {4} \
        CONFIG.DIN_TO {4}] [get_bd_cells hdmi_video_stream_reset_slice]

    # One 50-to-150 MHz clock crossing fans out to EVIP and the mode GPIO.
    set_property CONFIG.NUM_MI {4} [get_bd_cells axi_ctrl_ic]
    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_clock_converter:2.1 hdmi_video_ctrl_clock
    set_property -dict [list \
        CONFIG.PROTOCOL {AXI4LITE} \
        CONFIG.ADDR_WIDTH {32} \
        CONFIG.DATA_WIDTH {32} \
        CONFIG.ACLK_ASYNC {1}] [get_bd_cells hdmi_video_ctrl_clock]
    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 hdmi_video_ctrl_ic
    set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {4}] \
        [get_bd_cells hdmi_video_ctrl_ic]
    connect_bd_intf_net [get_bd_intf_pins axi_ctrl_ic/M03_AXI] \
        [get_bd_intf_pins hdmi_video_ctrl_clock/S_AXI]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_ctrl_clock/M_AXI] \
        [get_bd_intf_pins hdmi_video_ctrl_ic/S00_AXI]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_ctrl_ic/M00_AXI] \
        [get_bd_intf_pins hdmi_video_pipeline/s_axi]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_ctrl_ic/M01_AXI] \
        [get_bd_intf_pins hdmi_video_cfg_gpio/S_AXI]

    connect_bd_intf_net [get_bd_intf_pins hdmi_vdma/M_AXIS_MM2S] \
        [get_bd_intf_pins hdmi_xrgb_to_rbg/S_AXIS]
    connect_bd_intf_net [get_bd_intf_pins hdmi_xrgb_to_rbg/M_AXIS] \
        [get_bd_intf_pins hdmi_video_mode_route/s_axis_raw]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_mode_route/m_axis_scaler] \
        [get_bd_intf_pins hdmi_gba_nn_canvas/s_axis]
    connect_bd_intf_net [get_bd_intf_pins hdmi_gba_nn_canvas/m_axis] \
        [get_bd_intf_pins hdmi_video_mode_route/s_axis_scaled]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_mode_route/m_axis] \
        [get_bd_intf_pins hdmi_video_pipeline/s_axis_video]

    connect_bd_net [get_bd_pins hdmi_video_cfg_gpio/gpio_io_o] \
        [get_bd_pins hdmi_video_cfg_bus_slice/Din] \
        [get_bd_pins hdmi_video_cfg_slice/Din] \
        [get_bd_pins hdmi_video_stream_reset_slice/Din]
    connect_bd_net [get_bd_pins hdmi_video_cfg_bus_slice/Dout] \
        [get_bd_pins hdmi_video_mode_route/cfg] \
        [get_bd_pins hdmi_gba_nn_canvas/cfg]
    connect_bd_net [get_bd_pins hdmi_video_cfg_slice/Dout] \
        [get_bd_pins hdmi_gba_nn_canvas/aresetn]
    connect_bd_net [get_bd_pins hdmi_video_stream_reset_slice/Dout] \
        [get_bd_pins hdmi_xrgb_to_rbg/aresetn] \
        [get_bd_pins hdmi_video_mode_route/stream_flushn]
    connect_bd_net [get_bd_pins hdmi_gba_nn_canvas/protocol_error_sticky] \
        [get_bd_pins hdmi_video_mode_route/scaler_protocol_error_sticky]
    connect_bd_net [get_bd_pins hdmi_video_mode_route/debug_status] \
        [get_bd_pins hdmi_video_cfg_gpio/gpio2_io_i]

    connect_bd_net [get_bd_pins ps_core/FCLK_CLK0] \
        [get_bd_pins axi_ctrl_ic/M03_ACLK] \
        [get_bd_pins hdmi_video_ctrl_clock/s_axi_aclk] \
        [get_bd_pins hdmi_video_pipeline/hdmi_ref_clk]
    connect_bd_net [get_bd_pins rst_50M/peripheral_aresetn] \
        [get_bd_pins axi_ctrl_ic/M03_ARESETN] \
        [get_bd_pins hdmi_video_ctrl_clock/s_axi_aresetn]
    connect_bd_net [get_bd_pins ps_core/FCLK_CLK1] \
        [get_bd_pins hdmi_video_pipeline/aclk] \
        [get_bd_pins hdmi_video_ctrl_clock/m_axi_aclk] \
        [get_bd_pins hdmi_video_ctrl_ic/ACLK] \
        [get_bd_pins hdmi_video_ctrl_ic/S00_ACLK] \
        [get_bd_pins hdmi_video_ctrl_ic/M00_ACLK] \
        [get_bd_pins hdmi_video_ctrl_ic/M01_ACLK] \
        [get_bd_pins hdmi_xrgb_to_rbg/aclk] \
        [get_bd_pins hdmi_video_mode_route/aclk] \
        [get_bd_pins hdmi_gba_nn_canvas/aclk] \
        [get_bd_pins hdmi_video_cfg_gpio/s_axi_aclk]
    connect_bd_net [get_bd_pins rst_100M/peripheral_aresetn] \
        [get_bd_pins hdmi_video_pipeline/aresetn] \
        [get_bd_pins hdmi_video_ctrl_clock/m_axi_aresetn]
    connect_bd_net [get_bd_pins ps_core/FCLK_CLK1] \
        [get_bd_pins hdmi_video_pipeline/audio_pcm_clk]

    # HDMI DDC/HPD remains consumer PS management. Connect the TMDS bus as one
    # interface while retaining its existing physical lane port names in XDC.
    set tmds_pin [get_bd_intf_pins -quiet hdmi_video_pipeline/tmds_tx]
    if {[llength $tmds_pin] != 1} {
        error "EmbeddedVideoIP tmds_tx interface is missing from its packaged component."
    }
    set tmds_port [get_bd_intf_ports -quiet tmds_tx]
    if {[llength $tmds_port] == 0} {
        make_bd_intf_pins_external $tmds_pin
        set created_ports [get_bd_intf_ports -quiet tmds_tx*]
        if {[llength $created_ports] != 1} {
            error "Vivado did not create exactly one external TMDS interface."
        }
        set_property name tmds_tx [lindex $created_ports 0]
        set tmds_port [get_bd_intf_ports -quiet tmds_tx]
    }
    if {[llength $tmds_port] != 1} {
        error "Expected exactly one external tmds_tx interface."
    }
    foreach obj [list $tmds_pin $tmds_port] {
        foreach net [get_bd_intf_nets -quiet -of_objects $obj] {
            disconnect_bd_intf_net $net $obj
        }
    }
    connect_bd_intf_net $tmds_pin $tmds_port
    set tmds_nets [get_bd_intf_nets -quiet -of_objects $tmds_pin]
    if {[llength $tmds_nets] != 1 ||
        [lsearch -exact [get_bd_intf_ports -quiet -of_objects [lindex $tmds_nets 0]] $tmds_port] < 0} {
        error "EmbeddedVideoIP TMDS interface is not connected to the external BD port."
    }

    set video_core_seg [get_bd_addr_segs -quiet hdmi_video_pipeline/s_axi/reg0]
    set video_ps_seg [get_bd_addr_segs -quiet -filter \
        {NAME == "SEG_hdmi_video_pipeline_reg0"}]
    if {[llength $video_core_seg] == 0} {
        error "EmbeddedVideoIP s_axi/reg0 address segment is missing."
    }
    if {[llength $video_ps_seg] == 0} {
        create_bd_addr_seg -range 4K -offset $evip_control_offset \
            [get_bd_addr_spaces ps_core/Data] $video_core_seg \
            SEG_hdmi_video_pipeline_reg0
    } else {
        set_property offset $evip_control_offset $video_ps_seg
        set_property range 4K $video_ps_seg
    }

    set gpio_core_seg [get_bd_addr_segs -quiet -of_objects \
        [get_bd_intf_pins hdmi_video_cfg_gpio/S_AXI]]
    if {[llength $gpio_core_seg] == 0} {
        error "Video-mode GPIO AXI-Lite address segment is missing."
    }
    set gpio_ps_seg [get_bd_addr_segs -quiet -filter \
        {NAME == "SEG_hdmi_video_cfg_gpio_Reg"}]
    if {[llength $gpio_ps_seg] == 0} {
        create_bd_addr_seg -range $evip_video_cfg_control_range -offset $evip_video_cfg_control_offset \
            [get_bd_addr_spaces ps_core/Data] [lindex $gpio_core_seg 0] \
            SEG_hdmi_video_cfg_gpio_Reg
    } else {
        set_property offset $evip_video_cfg_control_offset $gpio_ps_seg
        set_property range $evip_video_cfg_control_range $gpio_ps_seg
    }

    evip_bd_configure_150m_video

    # 删除旧视频链路拆除后遗留的无驱动标量网和悬空AXI接口网。
    foreach net_name {
        hdmi_clk_gen_clk_out1 hdmi_clk_gen_clk_out2 hdmi_clk_gen_locked
        hdmi_vid_out_vtg_ce hdmi_vid_reset_inv_Res1
        hdmi_video_unused_zero1_dout1 hdmi_video_unused_zero32_dout1
        rst_pixel_peripheral_aresetn rst_pixel_peripheral_reset
        rst_serial_peripheral_aresetn
    } {
        set net [get_bd_nets -quiet $net_name]
        if {[llength $net] > 0 &&
            [llength [get_bd_pins -quiet -of_objects $net]] == 0 &&
            [llength [get_bd_ports -quiet -of_objects $net]] == 0} {
            delete_bd_objs $net
        }
    }
    foreach net_name {
        axi_ctrl_ic_M03_AXI hdmi_dvi_enc_TMDS hdmi_tc_vtiming_out
        hdmi_vdma_M_AXIS_MM2S hdmi_vid_out_vid_io_out
        hdmi_video_ctrl_clock_M_AXI1 hdmi_video_pipeline_M_AXIS_VIDEO_1
    } {
        set net [get_bd_intf_nets -quiet $net_name]
        if {[llength $net] > 0 &&
            [llength [get_bd_intf_pins -quiet -of_objects $net]] == 0 &&
            [llength [get_bd_intf_ports -quiet -of_objects $net]] == 0} {
            delete_bd_objs $net
        }
    }
}
# The 150 MHz GBA stream path emits a complete integer-scaled video canvas;
# LVGL already supplies a native canvas and bypasses the GBA scaler.
proc evip_bd_configure_150m_video {} {
    set_property -dict [list CONFIG.PCW_EN_CLK2_PORT {1} CONFIG.PCW_FPGA2_PERIPHERAL_FREQMHZ {150}] [get_bd_cells ps_core]
    if {[llength [get_bd_cells -quiet rst_video_150M]] == 0} {
        create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_video_150M
    }
    # PS FCLKs are available with the PS reset release; no external MMCM lock.
    if {[llength [get_bd_cells -quiet ps_fclk_locked]] == 0} {
        create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 ps_fclk_locked
        set_property -dict [list CONFIG.CONST_WIDTH {1} CONFIG.CONST_VAL {1}] [get_bd_cells ps_fclk_locked]
    }
    foreach pin {rst_100M/dcm_locked rst_video_150M/dcm_locked} {
        evip_bd_disconnect_pin $pin
        connect_bd_net [get_bd_pins ps_fclk_locked/dout] [get_bd_pins $pin]
    }
    evip_bd_disconnect_pin rst_video_150M/ext_reset_in
    connect_bd_net [get_bd_pins ps_core/FCLK_RESET0_N] [get_bd_pins rst_video_150M/ext_reset_in]
    foreach pin {
        hdmi_video_pipeline/aclk hdmi_video_ctrl_clock/m_axi_aclk
        hdmi_video_ctrl_ic/ACLK hdmi_video_ctrl_ic/S00_ACLK
        hdmi_video_ctrl_ic/M00_ACLK hdmi_video_ctrl_ic/M01_ACLK
        hdmi_xrgb_to_rbg/aclk hdmi_video_mode_route/aclk
        hdmi_gba_nn_canvas/aclk hdmi_video_cfg_gpio/s_axi_aclk
        hdmi_vdma/m_axi_mm2s_aclk hdmi_vdma/m_axis_mm2s_aclk
        hdmi_ddr_pc/aclk ps_core/S_AXI_HP3_ACLK rst_video_150M/slowest_sync_clk
    } {
        evip_bd_disconnect_pin $pin
        connect_bd_net [get_bd_pins ps_core/FCLK_CLK2] [get_bd_pins $pin]
    }
    foreach pin {
        hdmi_video_pipeline/aresetn hdmi_video_ctrl_clock/m_axi_aresetn
        hdmi_video_ctrl_ic/ARESETN hdmi_video_ctrl_ic/S00_ARESETN
        hdmi_video_ctrl_ic/M00_ARESETN hdmi_video_ctrl_ic/M01_ARESETN
        hdmi_video_mode_route/aresetn
        hdmi_video_cfg_gpio/s_axi_aresetn
        hdmi_ddr_pc/aresetn
    } {
        evip_bd_disconnect_pin $pin
        connect_bd_net [get_bd_pins rst_video_150M/peripheral_aresetn] [get_bd_pins $pin]
    }
}
# Zybo profile keeps EmbeddedVideoIP's scoped CDC exceptions active. The board
# XDC groups only PS root clocks; the IP XDC constrains Gray-bus CDC paths.
proc evip_bd_apply_z7_clock_constraints {} {
    set ip_cdc_xdc [get_files -all -quiet *embedded_video_ip_clocks.xdc]
    if {[llength $ip_cdc_xdc] != 1} {
        error {Zybo profile must locate exactly one EmbeddedVideoIP CDC XDC.}
    }
    set_property USED_IN_synthesis true $ip_cdc_xdc
    set_property USED_IN_implementation true $ip_cdc_xdc

    # The VGA Clock Wizard subcore XDC is redundant with the canonical scoped
    # EmbeddedVideoIP clock model. The HD PLL is RTL (not a Clock Wizard IP).
    set clk_wiz_vga_xdc [get_files -all -quiet *embedded_video_ip_video_out_clk_wiz_vga_0.xdc]
    foreach redundant_clock_xdc $clk_wiz_vga_xdc {
        set_property USED_IN_synthesis false $redundant_clock_xdc
        set_property USED_IN_implementation false $redundant_clock_xdc
    }
    set legacy_hd_clock_xdc [get_files -all -quiet *embedded_video_ip_video_out_clk_wiz_hd_0.xdc]
    if {[llength $legacy_hd_clock_xdc] > 0} {
        error {Stale HD Clock Wizard XDC remains after canonical package import.}
    }

    set board_xdc [get_files -quiet *zybo_z7_20.xdc]
    if {[llength $board_xdc] != 1} {
        error {Zybo profile must locate exactly one board XDC.}
    }
    set_property PROCESSING_ORDER LATE $board_xdc
}

# Both the regenerated seed and the fresh video hierarchy use this adapter.
proc gba_bd_wire_pcm {} {
    if {[llength [get_bd_cells -quiet pcm_split]]} {
        update_module_reference [get_ips zynq_gba_system_pcm_split_0]
        return
    }
    foreach pin {gba_pl_top_0/audio_pcm audio/s_axis_pcm_tx audio/m_axis_pcm_monitor hdmi_video_pipeline/s_axis_audio_pcm} {
        evip_bd_disconnect_intf $pin
    }
    evip_bd_disconnect_pin gba_pl_top_0/audio_sample_ce
    create_bd_cell -type module -reference gba_audio_fanout pcm_split
    foreach {src dst} {
        ps_core/FCLK_CLK1 pcm_split/clk
        rst_100M/peripheral_aresetn pcm_split/aresetn
        pcm_split/sample_ce gba_pl_top_0/audio_sample_ce
        pcm_split/sample_ce hdmi_video_pipeline/audio_ref_ce
        pcm_split/ref_valid hdmi_video_pipeline/audio_ref_valid
        pcm_split/sync_ack hdmi_video_pipeline/audio_sync_ack
        audio_ready/dout audio/m_axis_pcm_monitor_tready
    } { connect_bd_net [get_bd_pins $src] [get_bd_pins $dst] }
    foreach {src dst} {
        gba_pl_top_0/audio_pcm pcm_split/s_axis
        pcm_split/hp_axis audio/s_axis_pcm_tx
        pcm_split/hdmi_axis hdmi_video_pipeline/s_axis_audio_pcm
    } { connect_bd_intf_net [get_bd_intf_pins $src] [get_bd_intf_pins $dst] }
}
proc gba_bd_connect_audio {} {
    set profile {CONFIG.CLOCK_SOURCE 1 CONFIG.RATE 48000 CONFIG.BITS 24 CONFIG.SLOT 32 CONFIG.DEPTH 32 CONFIG.RX_DEPTH 16 CONFIG.MON_DEPTH 32 CONFIG.ENABLE_TX 1 CONFIG.ENABLE_RX 1 CONFIG.ENABLE_MONITOR 1}
    if {[llength [get_bd_cells -quiet audio]]} {
        upgrade_bd_cells [get_bd_cells audio]
        set_property -dict $profile [get_bd_cells audio]
        foreach pin {hdmi_video_pipeline/audio_pcm_clk hdmi_video_ctrl_ic/M02_ACLK audio/aclk} {
            evip_bd_disconnect_pin $pin
            connect_bd_net [get_bd_pins ps_core/FCLK_CLK1] [get_bd_pins $pin]
        }
        gba_bd_wire_pcm
        return
    }
    evip_bd_disconnect_intf gba_pl_top_0/audio_pcm
    evip_bd_disconnect_intf hdmi_video_pipeline/s_axis_audio_pcm
    create_bd_cell -type ip -vlnv ArthurPanFPGA:audio:embedded_audio_ip:1.0 audio
    set_property -dict $profile [get_bd_cells audio]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_ctrl_ic/M02_AXI] [get_bd_intf_pins audio/s_axi]
    connect_bd_net [get_bd_pins audio/errors] [get_bd_pins gba_pl_top_0/audio_errors]
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 audio_ready
    connect_bd_net [get_bd_pins audio_ready/dout] [get_bd_pins audio/m_axis_pcm_rx_tready]
    gba_bd_wire_pcm
    foreach pin {mclk_out bclk tx_lrclk rx_lrclk tx_sdata rx_sdata codec_muten} {
        set direction [expr {$pin eq "rx_sdata" ? "I" : "O"}]
        connect_bd_net [create_bd_port -dir $direction $pin] [get_bd_pins audio/$pin]
    }
    create_bd_addr_seg -range 4K -offset 0x43020000 [get_bd_addr_spaces ps_core/Data] \
        [lindex [get_bd_addr_segs -of_objects [get_bd_intf_pins audio/s_axi]] 0] SEG_audio_ctrl
    connect_bd_net [get_bd_pins ps_core/FCLK_CLK1] \
        [get_bd_pins hdmi_video_ctrl_ic/M02_ACLK] [get_bd_pins audio/aclk]
    connect_bd_net [get_bd_pins ps_core/FCLK_CLK1] [get_bd_pins audio/audio_ref_clk]
    connect_bd_net [get_bd_pins rst_100M/peripheral_aresetn] [get_bd_pins hdmi_video_ctrl_ic/M02_ARESETN] \
        [get_bd_pins audio/aresetn]
}

proc gba_bd_connect_led {} {
    if {[llength [get_bd_cells -quiet led_ctrl]]} {return}
    evip_bd_delete_ports {leds}
    create_bd_cell -type ip -vlnv local.control:peripheral:LedController:1.0 led_ctrl
    set bus [get_bd_intf_pins led_ctrl/s_axi]
    connect_bd_intf_net [get_bd_intf_pins hdmi_video_ctrl_ic/M03_AXI] $bus
    connect_bd_net [get_bd_pins ps_core/FCLK_CLK1] [get_bd_pins hdmi_video_ctrl_ic/M03_ACLK] \
        [get_bd_pins led_ctrl/s_axi_aclk]
    connect_bd_net [get_bd_pins rst_100M/peripheral_aresetn] [get_bd_pins hdmi_video_ctrl_ic/M03_ARESETN] \
        [get_bd_pins led_ctrl/s_axi_aresetn]
    connect_bd_net [create_bd_port -dir O -from 9 -to 0 leds] [get_bd_pins led_ctrl/led]
    create_bd_addr_seg -range 4K -offset 0x43030000 [get_bd_addr_spaces ps_core/Data] \
        [lindex [get_bd_addr_segs -of_objects $bus] 0] SEG_led_ctrl
}
