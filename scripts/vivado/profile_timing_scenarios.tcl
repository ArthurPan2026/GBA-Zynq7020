# Static per-profile timing scenarios, evaluated from one routed checkpoint.
# Each snapshot retains original timing constraints, removes the runtime multi-mode
# clock aliases, and lets Vivado derive the selected mode from the static CMB.

proc qor_generate_static_profile_xdc {snapshot output_xdc case_value} {
    set input [open $snapshot r]
    set output [open $output_xdc w]
    set skip_group 0
    set inserted_case 0
    set removed_profile_clocks 0
    while {[gets $input line] >= 0} {
        if {$skip_group} {
            if {![string match "*\\" $line]} { set skip_group 0 }
            continue
        }
        if {[regexp {^[[:space:]]*set_clock_groups[[:space:]]+-name[[:space:]]+evip_runtime_modes([[:space:]]|$)} $line]} {
            if {[string match "*\\" $line]} { set skip_group 1 }
            continue
        }
        if {[regexp {^[[:space:]]*create_generated_clock[[:space:]]+-name[[:space:]]+evip_[^[:space:]]+} $line]} {
            if {!$inserted_case} {
                # VIC 1 uses the VGA branch of the shared VGA/SD reference.
                # No GBA mode selects the SD input.
                puts $output {set_case_analysis 1 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/low_reference/S0}]}
                puts $output {set_case_analysis 0 [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/low_reference/S1}]}
                puts $output [format {set_case_analysis %s [get_pins -quiet -hier -filter {NAME =~ *video_output/clocks/serializer_mmcm/CLKINSEL}]} $case_value]
                set inserted_case 1
            }
            incr removed_profile_clocks
            continue
        }
        puts $output $line
    }
    close $input
    close $output
    if {!$inserted_case || $removed_profile_clocks != 20} {
        error "Static XDC replacement expected 20 runtime clocks, removed $removed_profile_clocks"
    }
}

proc qor_collect_profile_clocks {output_path} {
    set clocks {}
    set stream [open $output_path w]
    foreach {suffix pin_pattern} {
        serial *video_output/clocks/u_tmds_bufio/O
        serdes *video_output/clocks/u_serdes_bufr/O
        pixel *video_output/clocks/logic_pixel_buffer/O
        monitor *video_output/clocks/serial_monitor_buffer/O
    } {
        set pins [get_pins -quiet -hier -filter "NAME =~ $pin_pattern"]
        if {[llength $pins] != 1} {
            error "Expected one $suffix output clock pin; found [llength $pins]"
        }
        set pin_clocks [get_clocks -quiet -of_objects $pins]
        if {[llength $pin_clocks] != 1} {
            error "Expected one active $suffix clock after static input selection; found [llength $pin_clocks]"
        }
        set clock [lindex $pin_clocks 0]
        set name [get_property NAME $clock]
        set period [get_property PERIOD $clock]
        if {![string is double -strict $period]} {
            error "$suffix clock has a nonnumeric period"
        }
        puts $stream [format "%s_clock_name=%s" $suffix $name]
        puts $stream [format "%s_period_ns=%.6f" $suffix $period]
        lappend clocks $clock
    }
    close $stream
    return $clocks
}

proc qor_collect_serializer_data_pins {} {
    set pins {}
    foreach lane {0 1 2} {
        for {set bit 1} {$bit <= 8} {incr bit} {
            set pin_filter [format {NAME =~ *u_data%s_serdes/serializer_master/D%s} $lane $bit]
            set found [get_pins -quiet -hier -filter $pin_filter]
            if {[llength $found] != 1} {
                error "Expected one data-lane $lane master D$bit pin; found [llength $found]"
            }
            lappend pins [lindex $found 0]
        }
        foreach bit {3 4} {
            set pin_filter [format {NAME =~ *u_data%s_serdes/serializer_slave/D%s} $lane $bit]
            set found [get_pins -quiet -hier -filter $pin_filter]
            if {[llength $found] != 1} {
                error "Expected one data-lane $lane slave D$bit pin; found [llength $found]"
            }
            lappend pins [lindex $found 0]
        }
    }
    if {[llength $pins] != 30} {
        error "Expected exactly 30 TMDS data serializer D pins; found [llength $pins]"
    }
    return $pins
}

proc qor_write_profile_clock_metrics {profile_clocks output_path endpoint_output_path} {
    set limit 100000
    set setup_paths [get_timing_paths -quiet -setup -no_report_unconstrained \
        -from $profile_clocks -to $profile_clocks -max_paths $limit -nworst 1]
    set hold_paths [get_timing_paths -quiet -hold -no_report_unconstrained \
        -from $profile_clocks -to $profile_clocks -max_paths $limit -nworst 1]
    if {[llength $setup_paths] == 0 || [llength $hold_paths] == 0} {
        error "Static profile has no fully timed setup or hold paths"
    }
    if {[llength $setup_paths] >= $limit || [llength $hold_paths] >= $limit} {
        error "Static profile path collection reached the configured cap"
    }
    set setup_wns 1.0e30
    set setup_tns 0.0
    set setup_fail_count 0
    foreach path $setup_paths {
        set slack [get_property SLACK $path]
        if {![string is double -strict $slack]} { error "Profile setup path has nonnumeric slack" }
        if {$slack < $setup_wns} { set setup_wns $slack }
        if {$slack < 0.0} { set setup_tns [expr {$setup_tns + $slack}]; incr setup_fail_count }
    }
    set hold_whs 1.0e30
    set hold_ths 0.0
    set hold_fail_count 0
    foreach path $hold_paths {
        set slack [get_property SLACK $path]
        if {![string is double -strict $slack]} { error "Profile hold path has nonnumeric slack" }
        if {$slack < $hold_whs} { set hold_whs $slack }
        if {$slack < 0.0} { set hold_ths [expr {$hold_ths + $slack}]; incr hold_fail_count }
    }

    # Each 10-bit TMDS symbol uses master D1-D8 and slave D3-D4 on each data lane.
    set pixel_clock [lindex $profile_clocks 2]
    set data_pins [qor_collect_serializer_data_pins]
    set data_setup_paths [get_timing_paths -quiet -setup -no_report_unconstrained \
        -from $pixel_clock -to $data_pins -max_paths $limit -nworst 1]
    set data_hold_paths [get_timing_paths -quiet -hold -no_report_unconstrained \
        -from $pixel_clock -to $data_pins -max_paths $limit -nworst 1]
    set data_ignored_setup [get_timing_paths -quiet -setup -user_ignored \
        -from $pixel_clock -to $data_pins -max_paths $limit -nworst 1]
    set data_ignored_hold [get_timing_paths -quiet -hold -user_ignored \
        -from $pixel_clock -to $data_pins -max_paths $limit -nworst 1]

    set gain_source_cells [get_cells -quiet -hier -filter {NAME =~ *u_audio_gain_cdc/src_gain_hold_reg*}]
    set gain_meta_cells [get_cells -quiet -hier -filter {NAME =~ *u_audio_gain_cdc/gain_meta_reg*}]
    if {[llength $gain_source_cells] != 17 || [llength $gain_meta_cells] != 17} {
        error "Expected 17 source and 17 gain_meta cells for bundled-data timing"
    }
    set gain_paths [get_timing_paths -quiet -setup -no_report_unconstrained \
        -from $gain_source_cells -to $gain_meta_cells -max_paths $limit -nworst 1]
    set gain_ignored [get_timing_paths -quiet -setup -user_ignored \
        -from $gain_source_cells -to $gain_meta_cells -max_paths $limit -nworst 1]

    set data_setup_wns -999999.0
    if {[llength $data_setup_paths] > 0} {
        set data_setup_wns 1.0e30
        foreach path $data_setup_paths {
            set slack [get_property SLACK $path]
            if {![string is double -strict $slack]} { error "Serializer setup path has nonnumeric slack" }
            if {$slack < $data_setup_wns} { set data_setup_wns $slack }
        }
    }
    set data_hold_whs -999999.0
    if {[llength $data_hold_paths] > 0} {
        set data_hold_whs 1.0e30
        foreach path $data_hold_paths {
            set slack [get_property SLACK $path]
            if {![string is double -strict $slack]} { error "Serializer hold path has nonnumeric slack" }
            if {$slack < $data_hold_whs} { set data_hold_whs $slack }
        }
    }

    set gain_bundle_wns -999999.0
    set gain_bundle_requirement -1.0
    if {[llength $gain_paths] > 0} {
        set gain_bundle_wns 1.0e30
        foreach path $gain_paths {
            set slack [get_property SLACK $path]
            if {![string is double -strict $slack]} { error "Gain bundle path has nonnumeric slack" }
            if {$slack < $gain_bundle_wns} { set gain_bundle_wns $slack }
        }
        set gain_bundle_requirement [get_property REQUIREMENT [lindex $gain_paths 0]]
    }

    set endpoint_stream [open $endpoint_output_path w]
    puts $endpoint_stream "kind\tendpoint\tslack_ns"
    foreach {kind paths} [list setup $data_setup_paths hold $data_hold_paths] {
        foreach path $paths {
            set endpoint_pin [get_property ENDPOINT_PIN $path]
            set endpoint_name [get_property NAME $endpoint_pin]
            set slack [get_property SLACK $path]
            puts $endpoint_stream [format "%s\t%s\t%.6f" $kind $endpoint_name $slack]
        }
    }
    close $endpoint_stream

    set stream [open $output_path w]
    puts $stream "setup_wns_ns=[format %.6f $setup_wns]"
    puts $stream "setup_tns_ns=[format %.6f $setup_tns]"
    puts $stream "setup_fail_count=$setup_fail_count"
    puts $stream "hold_whs_ns=[format %.6f $hold_whs]"
    puts $stream "hold_ths_ns=[format %.6f $hold_ths]"
    puts $stream "hold_fail_count=$hold_fail_count"
    puts $stream "setup_path_count=[llength $setup_paths]"
    puts $stream "hold_path_count=[llength $hold_paths]"
    puts $stream "serializer_data_setup_wns_ns=[format %.6f $data_setup_wns]"
    puts $stream "serializer_data_hold_whs_ns=[format %.6f $data_hold_whs]"
    puts $stream "serializer_data_setup_path_count=[llength $data_setup_paths]"
    puts $stream "serializer_data_hold_path_count=[llength $data_hold_paths]"
    puts $stream "serializer_data_ignored_setup_count=[llength $data_ignored_setup]"
    puts $stream "serializer_data_ignored_hold_count=[llength $data_ignored_hold]"
    puts $stream "gain_bundle_path_count=[llength $gain_paths]"
    puts $stream "gain_bundle_wns_ns=[format %.6f $gain_bundle_wns]"
    puts $stream "gain_bundle_requirement_ns=[format %.6f $gain_bundle_requirement]"
    puts $stream "gain_bundle_ignored_count=[llength $gain_ignored]"
    close $stream
}

proc qor_report_static_profile_scenarios {checkpoint report_root policy_file python_cmd cache_script {clocks_only 0}} {
    set output [run_cache_tool $python_cmd $cache_script profile-values --policy $policy_file]
    set lines [split $output "\n"]
    set report_root [file normalize $report_root]
    file mkdir $report_root
    set scenario_count 0
    foreach line $lines {
        if {$line eq {}} { continue }
        set fields [split $line "\t"]
        if {[llength $fields] != 18} {
            error "Malformed QoR profile manifest row: $line"
        }
        lassign $fields profile_id profile_name clock_prefix ref_pin ref_clock case_value \
            divide0 divide1 divide2 divide3 pixel_clock_hz ref_period_ns h_total h_active \
            h_sync_start v_total v_active v_sync_start
        set scenario_dir [file join $report_root $profile_name]
        file mkdir $scenario_dir
        set config_stream [open [file join $scenario_dir profile_config.tsv] w]
        foreach {key value} [list \
            profile_id $profile_id profile_name $profile_name clock_prefix $clock_prefix \
            ref_pin $ref_pin ref_clock $ref_clock case_value $case_value \
            clkout0_divide_f $divide0 clkout1_divide $divide1 \
            clkout2_divide $divide2 clkout3_divide $divide3 \
            pixel_clock_hz $pixel_clock_hz ref_period_ns $ref_period_ns \
            h_total $h_total h_active $h_active h_sync_start $h_sync_start \
            v_total $v_total v_active $v_active v_sync_start $v_sync_start] {
            puts $config_stream "$key=$value"
        }
        close $config_stream

        open_checkpoint $checkpoint
        set mmcm_cells [get_cells -quiet -hier -filter {REF_NAME == MMCME2_ADV && NAME =~ *serializer_mmcm}]
        if {[llength $mmcm_cells] != 1} {
            error "Profile $profile_name expected one serializer_mmcm MMCME2_ADV"
        }
        set mmcm [lindex $mmcm_cells 0]
        if {[get_property CLKFBOUT_MULT_F $mmcm] != 54.0 || [get_property DIVCLK_DIVIDE $mmcm] != 1} {
            error "Unexpected V2.1 serializer feedback multiplier or input divider"
        }
        set_property CLKOUT0_DIVIDE_F [format %.1f $divide0] $mmcm
        set_property CLKOUT1_DIVIDE $divide1 $mmcm
        set_property CLKOUT2_DIVIDE $divide2 $mmcm
        set_property CLKOUT3_DIVIDE $divide3 $mmcm

        set original_snapshot [file join $scenario_dir original_timing_constraints.xdc]
        set static_profile_xdc [file join $scenario_dir static_profile.xdc]
        # The DCP owns pin mapping, placement and waivers across reset_timing.
        write_xdc -force -type timing -file $original_snapshot
        # The RTL selects CLKIN1 with !applied_mode[0]. Vivado can absorb
        # the inversion into the primitive. Case analysis drives the pin.
        set inv [get_property IS_CLKINSEL_INVERTED $mmcm]
        if {$inv ni {0 1 1'b0 1'b1}} { error "Unknown CLKINSEL inversion: $inv" }
        set pin_value [expr {$case_value ^ [string index $inv end]}]
        qor_generate_static_profile_xdc $original_snapshot $static_profile_xdc $pin_value
        reset_timing
        read_xdc -no_add $static_profile_xdc
        update_timing

        set clock_map [file join $scenario_dir profile_clock_map.tsv]
        set profile_clocks [qor_collect_profile_clocks $clock_map]
        set master [get_property MASTER_CLOCK [lindex $profile_clocks 0]]
        if {$master ne $ref_clock} {
            error "$profile_name selected $master instead of $ref_clock"
        }
        puts "Verified $profile_name master=$master CLKINSEL=$pin_value inversion=$inv"
        foreach clock $profile_clocks divider [list $divide0 $divide1 $divide2 $divide3] {
            set actual [get_property PERIOD $clock]
            set expected [expr {$ref_period_ns * $divider / 54.0}]
            if {abs($actual - $expected) > 0.003} {
                error "$profile_name $clock period $actual ns, expected $expected ns"
            }
        }
        if {$clocks_only} {
            close_design
            incr scenario_count
            continue
        }
        qor_write_profile_clock_metrics $profile_clocks \
            [file join $scenario_dir profile_timing_metrics.tsv] \
            [file join $scenario_dir serializer_data_paths.tsv]
        report_timing_summary -delay_type min_max -file [file join $scenario_dir timing_summary.rpt]
        report_methodology -file [file join $scenario_dir methodology.rpt]
        report_cdc -details -file [file join $scenario_dir cdc.rpt]
        report_bus_skew -warn_on_violation -file [file join $scenario_dir bus_skew.rpt]
        report_clocks -file [file join $scenario_dir clocks.rpt]
        report_clock_interaction -file [file join $scenario_dir clock_interaction.rpt]
        report_drc -file [file join $scenario_dir drc.rpt]
        close_design
        incr scenario_count
    }
    if {$scenario_count != 4} {
        error "Expected four static timing scenarios, generated $scenario_count"
    }
    if {$clocks_only} {
        log_step "Pre-placement reference selection and output periods verified for four modes"
    } else {
        log_step "Generated four profile-specific timing, CDC, clock-interaction, bus-skew, methodology, and DRC reports from one routed checkpoint"
    }
    return $scenario_count
}
