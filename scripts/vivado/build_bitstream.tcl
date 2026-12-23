#=============================================================================
# build_bitstream.tcl — single-pass project build → bitstream → XSA export.
# Skips synthesis / implementation when inputs haven't changed.
#=============================================================================
set build_script_file [file normalize [info script]]
set script_dir [file dirname $build_script_file]
set repo_root  [file normalize [file join $script_dir .. ..]]
if {[info exists ::env(ZYNQ_GBA_REPO_ROOT)] && $::env(ZYNQ_GBA_REPO_ROOT) ne {}} {
    set repo_root [file normalize $::env(ZYNQ_GBA_REPO_ROOT)]
}
set out_root [file normalize [file join $repo_root build fpga-flow vivado hardware]]
if {[info exists ::env(ZYNQ_GBA_OUT_DIR)] && $::env(ZYNQ_GBA_OUT_DIR) ne {}} {
    set out_root [file normalize $::env(ZYNQ_GBA_OUT_DIR)]
}
set canonical_project_dir [file normalize [file join $repo_root vivado]]
set canonical_project_file [file join $canonical_project_dir gba-zynq7020.xpr]
set project_dir $canonical_project_dir
set project_copy_mode 0
if {[info exists ::env(ZYNQ_GBA_PROJECT_DIR)] && $::env(ZYNQ_GBA_PROJECT_DIR) ne {}} {
    set project_dir [file normalize $::env(ZYNQ_GBA_PROJECT_DIR)]
    set project_copy_mode 1
}
set routed_only 0
if {[info exists ::env(ZYNQ_GBA_ROUTED_ONLY)]} {
    set routed_only $::env(ZYNQ_GBA_ROUTED_ONLY)
    if {$routed_only ni {0 1}} {error "ZYNQ_GBA_ROUTED_ONLY expects 0 or 1"}
}
if {$routed_only && $project_copy_mode} {
    error "GBA_ROUTED_ONLY_MISS: copying the project would discard implementation results"
}
if {$project_copy_mode && [info exists ::env(ZYNQ_GBA_INCREMENTAL_DCP)] &&
    $::env(ZYNQ_GBA_INCREMENTAL_DCP) ne {}} {
    error "GBA_INCREMENTAL_MISS: project copy mode excludes incremental implementation"
}
file mkdir $out_root
file mkdir [file dirname $project_dir]

set project_name "gba-zynq7020"
set xsa_file      [file join $out_root zynq_gba_system_wrapper.xsa]
set project_file  [file join $project_dir ${project_name}.xpr]
set cache_script  [file join $repo_root scripts flow incremental_build_cache.py]
source [file join $script_dir embedded_video_ip_consumer.tcl]
source [file join $script_dir embedded_video_ip_bd.tcl]
source [file join $script_dir hold_margin.tcl]
source [file join $script_dir check_managed_audio.tcl]
source [file join $script_dir profile_timing_scenarios.tcl]

set evip_root [file normalize [file join $repo_root ip-repo embedded-video-ip]]
set evip_version_file [file join $evip_root VERSION]
set evip_ip_repo [file join $evip_root ip_repo]
set evip_component [file join $evip_ip_repo ArthurPanFPGA embedded_video_ip component.xml]
if {![file isfile $evip_version_file] || ![file isfile $evip_component]} {
    error "EmbeddedVideoIP release package is missing: $evip_root"
}
set evip_fd [open $evip_version_file r]
set evip_version [string trim [read $evip_fd]]
close $evip_fd
if {$evip_version ne $evip_expected_version} {
    error "GBA expects EmbeddedVideoIP $evip_expected_version; found $evip_version"
}
foreach interface_file {tmds.xml tmds_rtl.xml} {
    if {![file isfile [file join $evip_ip_repo if tmds_v1_0 $interface_file]]} {
        error "EmbeddedVideoIP interface file is missing: $interface_file"
    }
}

#-----------------------------------------------------------------------------
# Utilities
#-----------------------------------------------------------------------------
proc log_step {msg} { puts "--- $msg ---" }

proc resolve_python {} {
    if {[info exists ::env(ZYNQ_GBA_PYTHON)] && $::env(ZYNQ_GBA_PYTHON) ne {} && [file executable $::env(ZYNQ_GBA_PYTHON)]} {
        return [list $::env(ZYNQ_GBA_PYTHON)]
    }
    foreach candidate {python3.15 python3 python py} {
        set executable [auto_execok $candidate]
        if {$executable ne ""} { return $executable }
    }
    error "Python 3 is required by the content-addressed build cache."
}

proc run_cache_tool {python_cmd cache_script args} {
    set had_pythonhome [info exists ::env(PYTHONHOME)]
    set had_pythonpath [info exists ::env(PYTHONPATH)]
    if {$had_pythonhome} { set saved_pythonhome $::env(PYTHONHOME) }
    if {$had_pythonpath} { set saved_pythonpath $::env(PYTHONPATH) }
    unset -nocomplain ::env(PYTHONHOME) ::env(PYTHONPATH)
    set failed [catch {
        exec {*}$python_cmd $cache_script {*}$args
    } result options]
    if {$had_pythonhome} { set ::env(PYTHONHOME) $saved_pythonhome }
    if {$had_pythonpath} { set ::env(PYTHONPATH) $saved_pythonpath }
    if {$failed} {
        return -options $options $result
    }
    return [string trim $result]
}

proc resume_checkpoint_matches {repo_root python_cmd cache_script manifest state version stage checkpoint} {
    if {![file isfile $state] || ![file isfile $checkpoint]} {
        return 0
    }
    set output [run_cache_tool $python_cmd $cache_script design-resume-check \
        --root $repo_root --manifest $manifest --state $state \
        --vivado-version $version --stage $stage --checkpoint $checkpoint]
    return [expr {[string first "match\t" $output] == 0}]
}

proc resume_checkpoint_record {repo_root python_cmd cache_script manifest state version stage checkpoint} {
    if {![file isfile $checkpoint]} {
        error "Cannot record missing $stage checkpoint: $checkpoint"
    }
    return [run_cache_tool $python_cmd $cache_script design-resume-record \
        --root $repo_root --manifest $manifest --state $state \
        --vivado-version $version --stage $stage --checkpoint $checkpoint]
}

proc resume_force_up_to_date {run label} {
    if {[lsearch -exact [list_property $run] NEEDS_REFRESH] < 0} {
        error "Vivado run $label does not expose NEEDS_REFRESH"
    }
    set_property NEEDS_REFRESH false $run
    if {[get_property NEEDS_REFRESH $run]} {
        error "Vivado did not mark $label up-to-date after checkpoint identity verification"
    }
    log_step "$label marked up-to-date after design/checkpoint hash match"
}


# Tighten implementation targets while retaining the unmodified signoff XDC.
proc configure_margin_hooks {run out_root policy} {
    global script_dir
    set hook_dir [file join $out_root implementation-hooks]
    file mkdir $hook_dir
    set baseline_xdc [file join $hook_dir original-timing.xdc]
    set setup_clocks [dict get $policy setup_margin_clocks]
    set hold_clocks [dict get $policy hold_margin_clocks]
    set setup [dict get $policy setup_wns_min_ns]
    set hold [dict get $policy hold_whs_min_ns]
    foreach {property filename commands} [list \
        STEPS.PLACE_DESIGN.TCL.PRE place_pre [list \
            [list source [file join $script_dir check_managed_audio.tcl]] \
            [list gba_managed_audio_place] \
            [list write_xdc -force -file $baseline_xdc] \
            [list gba_set_margin setup $setup $setup_clocks]] \
        STEPS.ROUTE_DESIGN.TCL.PRE route_pre [list \
            [list gba_set_margin hold $hold $hold_clocks]] \
        STEPS.POST_ROUTE_PHYS_OPT_DESIGN.TCL.POST postroute_post [list \
            [list reset_timing] \
            [list read_xdc -no_add $baseline_xdc] \
            [list puts "GBA original timing constraints restored for signoff"]]] {
        set hook [file join $hook_dir "$filename.tcl"]
        set stream [open $hook w]
        puts $stream {
proc gba_set_margin {kind margin patterns} {
    set clocks [get_clocks -quiet $patterns]
    if {[llength $clocks] == 0} {
        error "No clocks found for implementation $kind margin: $patterns"
    }
    puts "GBA implementation $kind uncertainty: $margin ns ($clocks)"
    set_clock_uncertainty -$kind $margin $clocks
}}
        foreach command $commands { puts $stream $command }
        close $stream
        set_property $property $hook $run
    }
}

proc verify_1080p60_mmcm_topology {} {
    set mmcm_cells [get_cells -quiet -hier -filter {REF_NAME == MMCME2_ADV && NAME =~ *serializer_mmcm}]
    if {[llength $mmcm_cells] != 1} {
        error "1080p60 experiment expected one serializer_mmcm MMCME2_ADV, found [llength $mmcm_cells]"
    }
    set mmcm_name [get_property NAME [lindex $mmcm_cells 0]]
    set bufio_cells [get_cells -quiet -hier -filter {REF_NAME == BUFIO && NAME =~ *video_output/clocks/u_tmds_bufio}]
    set bufr_cells [get_cells -quiet -hier -filter {REF_NAME == BUFR && NAME =~ *video_output/clocks/u_serdes_bufr}]
    if {[llength $bufio_cells] != 1 || [llength $bufr_cells] != 1} {
        error "1080p60 experiment expected one named BUFIO and BUFR clock path"
    }
    set bufio_name [get_property NAME [lindex $bufio_cells 0]]
    set bufr_name [get_property NAME [lindex $bufr_cells 0]]
    set bufio_sources [all_fanin -flat -startpoints_only -to [get_pins "$bufio_name/I"]]
    set bufr_sources [all_fanin -flat -startpoints_only -to [get_pins "$bufr_name/I"]]
    if {[lsearch -exact $bufio_sources "$mmcm_name/CLKOUT0"] < 0 ||
        [lsearch -exact $bufr_sources "$mmcm_name/CLKOUT1"] < 0} {
        error "1080p60 experiment expected serializer_mmcm CLKOUT0->BUFIO and CLKOUT1->BUFR"
    }
    set serdes_cells [get_cells -quiet -hier -filter {REF_NAME == OSERDESE2}]
    if {[llength $serdes_cells] != 8} {
        error "1080p60 experiment expected eight OSERDESE2 cells, found [llength $serdes_cells]"
    }
    foreach serdes $serdes_cells {
        set clk_fanin [all_fanin -flat -startpoints_only -to [get_pins "$serdes/CLK"]]
        set clkdiv_fanin [all_fanin -flat -startpoints_only -to [get_pins "$serdes/CLKDIV"]]
        if {[lsearch -exact $clk_fanin "$bufio_name/O"] < 0 ||
            [lsearch -exact $clkdiv_fanin "$bufr_name/O"] < 0} {
            error "OSERDESE2 $serdes is not driven through the verified BUFIO/BUFR outputs"
        }
    }
    foreach {source_pin buffer_pattern} {
        CLKOUT2 *video_output/clocks/logic_pixel_buffer
        CLKOUT3 *video_output/clocks/serial_monitor_buffer
    } {
        set buffer_cells [get_cells -quiet -hier -filter "NAME =~ $buffer_pattern"]
        if {[llength $buffer_cells] != 1} {
            error "Expected one output buffer for serializer_mmcm/$source_pin"
        }
        set buffer_cell [lindex $buffer_cells 0]
        set source_fanin [all_fanin -flat -startpoints_only -to [get_pins "$buffer_cell/I"]]
        if {[lsearch -exact $source_fanin "$mmcm_name/$source_pin"] < 0} {
            error "serializer_mmcm/$source_pin is not connected to $buffer_cell/I"
        }
    }
    # V2.1 constrains the shared SD reference even for a four-mode TX.
    set profile_clock_names {}
    foreach mode {480 sd 720 1080p30 1080p60} {
        set mode_clocks [get_clocks -quiet "evip_${mode}_*"]
        if {[llength $mode_clocks] != 4} {
            error "1080p60 experiment expected four constrained clocks for mode $mode, found [llength $mode_clocks]"
        }
        foreach clock $mode_clocks { lappend profile_clock_names [get_property NAME $clock] }
    }
    set allowed_auto_clocks {
        mmcm_feedback mmcm_feedback_1 raw_serial raw_serial_1 raw_pixel raw_pixel_1
        logic_pixel_raw logic_pixel_raw_1 monitor_raw monitor_raw_1
        serdes_pixel_clk serdes_pixel_clk_1
        mmcm_feedback_2 raw_serial_2 raw_pixel_2 logic_pixel_raw_2 monitor_raw_2 serdes_pixel_clk_2
    }
    foreach {pin_pattern suffix} {
        *video_output/clocks/u_tmds_bufio/O serial
        *video_output/clocks/u_serdes_bufr/O serdes
        *video_output/clocks/logic_pixel_buffer/O pixel
        *video_output/clocks/serial_monitor_buffer/O monitor
    } {
        set profile_pin [get_pins -quiet -hier -filter "NAME =~ $pin_pattern"]
        set profile_clocks [get_clocks -quiet -of_objects $profile_pin]
        if {[llength $profile_pin] != 1} {
            error "Expected one clock output pin for $pin_pattern"
        }
        foreach mode {480 sd 720 1080p30 1080p60} {
            set expected_clock "evip_${mode}_${suffix}"
            if {[lsearch -exact $profile_clocks $expected_clock] < 0} {
                error "Clock output $pin_pattern is missing $expected_clock"
            }
        }
        foreach clock $profile_clocks {
            if {[lsearch -exact $profile_clock_names $clock] < 0 &&
                [lsearch -exact $allowed_auto_clocks $clock] < 0} {
                error "Unexpected clock alias on $pin_pattern: $clock"
            }
        }
    }
    log_step "Verified MMCM->BUFIO/BUFR->8 OSERDESE2 topology and all runtime/auto clock aliases"
}

proc impl_gate {repo_root python_cmd cache_script {phase ""}} {
    global out_root project_dir project_name qor_policy_file
    set report_dir [file join $out_root reports]
    if {$phase ne ""} {
        set report_dir [file join $report_dir $phase]
    }
    file mkdir $report_dir
    set timing_report [file join $report_dir timing_summary.rpt]
    set drc_report [file join $report_dir drc.rpt]
    set bus_skew_report [file join $report_dir bus_skew.rpt]
    set exceptions_report [file join $report_dir exceptions.rpt]
    set methodology_report [file join $report_dir methodology.rpt]
    set cdc_report [file join $report_dir cdc.rpt]
    set clock_interaction_report [file join $report_dir clock_interaction.rpt]
    set experiment_1080p60 [expr {[info exists ::env(ZYNQ_GBA_EXPERIMENT_1080P60)] &&
                                  $::env(ZYNQ_GBA_EXPERIMENT_1080P60) eq "1"}]

    if {$phase eq "pre-route"} {
        set checkpoint [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper_physopt.dcp]
        if {![file isfile $checkpoint]} {
            error "post-physopt checkpoint is missing: $checkpoint"
        }
        open_checkpoint $checkpoint
    } elseif {$phase eq "post-route"} {
        set checkpoint [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper_postroute_physopt.dcp]
        if {![file isfile $checkpoint]} {
            set checkpoint [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper_routed.dcp]
        }
        if {![file isfile $checkpoint]} {
            error "post-route checkpoint is missing: $checkpoint"
        }
        open_checkpoint $checkpoint
    } else {
        open_run impl_1
    }
    if {$experiment_1080p60} {
        verify_1080p60_mmcm_topology
    }

    report_timing_summary -delay_type min_max -file $timing_report
    set pulse_report [file join $report_dir pulse_width.rpt]
    report_pulse_width -all_violators -limit 100000 -file $pulse_report
    report_bus_skew -warn_on_violation -file $bus_skew_report
    report_exceptions -file $exceptions_report
    report_methodology -file $methodology_report
    report_cdc -details -file $cdc_report
    report_clock_interaction -file $clock_interaction_report
    report_drc -file $drc_report
    set drc_error_violations [get_drc_violations -quiet -filter {SEVERITY == Error}]
    set drc_errors_actual [llength $drc_error_violations]
    set drc_errors_gate $drc_errors_actual
    set critical_warnings [llength [get_drc_violations -quiet -filter {SEVERITY == "Critical Warning"}]]
    close_design

    set gate_args [list \
        --policy $qor_policy_file \
        --timing-report $timing_report \
        --drc-report $drc_report \
        --methodology-report $methodology_report \
        --cdc-report $cdc_report \
        --pulse-report $pulse_report \
        --bus-skew-report $bus_skew_report \
        --drc-errors $drc_errors_gate \
        --critical-warnings $critical_warnings]
    if {$experiment_1080p60} {
        lappend gate_args --experiment-1080p60
    }
    if {$phase eq "pre-route"} {
        lappend gate_args --pre-route
    } else {
        set hold_dir [file join $out_root reports post-route]
        lappend gate_args \
            --hold-baseline-util [file join $hold_dir hold_util_before.rpt] \
            --hold-final-util [file join $hold_dir hold_util_after.rpt] \
            --hold-audit [file join $hold_dir hold_audit.tsv] \
            --valid-exceptions-report [file join $hold_dir valid_exceptions_after_cleanup.xdc] \
            --original-constraints-snapshot [file join $hold_dir original_timing_constraints.xdc] \
            --profile-scenarios-dir [file join $hold_dir profile-scenarios]
    }
    set result [run_cache_tool $python_cmd $cache_script gate {*}$gate_args]
    set fields [split $result "\t"]
    if {[llength $fields] != 7} {
        error "Build QoR gate returned malformed data: $result"
    }
    set gate_file [open [file join $report_dir qor_gate.tsv] w]
    puts $gate_file "passed=[lindex $fields 0]"
    puts $gate_file "wns_ns=[lindex $fields 1]"
    puts $gate_file "tns_ns=[lindex $fields 2]"
    puts $gate_file "whs_ns=[lindex $fields 3]"
    puts $gate_file "ths_ns=[lindex $fields 4]"
    puts $gate_file "drc_errors=[lindex $fields 5]"
    puts $gate_file "drc_errors_gate=[lindex $fields 5]"
    puts $gate_file "drc_errors_actual=$drc_errors_actual"
    puts $gate_file "critical_warnings=[lindex $fields 6]"
    close $gate_file
    return $fields
}

proc impl_postroute_physopt_succeeded {run} {
    set status [string tolower [get_property STATUS $run]]
    return [expr {[string match "*phys_opt_design (post-route) complete*" $status] ||
                  [string match "*post_route_phys_opt_design complete*" $status] ||
                  [string match "*post route phys opt design complete*" $status] ||
                  [string match "*not started write_bitstream*" $status]}]
}

proc run_impl_candidate {repo_root python_cmd cache_script experiment_1080p60 {resume_postroute 0}} {
    global out_root project_dir project_name qor_policy qor_policy_file script_dir build_script_file resume_manifest resume_state vivado_version
    set run [get_runs impl_1]

    if {$resume_postroute} {
        log_step "Resume hold-margin signoff from the matching routed checkpoint; skip synthesis, place, and route"
    } else {
        if {$experiment_1080p60} {
            configure_margin_hooks $run $out_root $qor_policy
        }
        log_step "Run placement, timing-driven route, and standard post-route physical optimization"
        launch_runs impl_1 -to_step {phys_opt_design (Post-Route)} -jobs 8
        wait_on_run impl_1
    }
    if {![impl_postroute_physopt_succeeded $run]} {
        error "Implementation did not complete route/post-route phys_opt_design: [get_property STATUS $run]"
    }
    set checkpoint [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper_postroute_physopt.dcp]
    if {![file isfile $checkpoint]} {
        error "Post-route checkpoint is missing for hold-margin optimization: $checkpoint"
    }

    resume_checkpoint_record $repo_root $python_cmd $cache_script \
        $resume_manifest $resume_state $vivado_version routed $checkpoint

    if {!$resume_postroute} {
        set fd [open "$checkpoint.audio" w]
        puts $fd [qor_file_sha256 [file join $script_dir check_managed_audio.tcl]]
        close $fd
    }
    log_step "Optimize routed hold paths against the project-local margin policy"
    qor_run_postroute_hold_fix $checkpoint [file join $out_root reports post-route] \
        $qor_policy $qor_policy_file [file join $script_dir hold_margin.tcl] $build_script_file
    resume_checkpoint_record $repo_root $python_cmd $cache_script \
        $resume_manifest $resume_state $vivado_version routed $checkpoint

    open_checkpoint $checkpoint
    gba_check_managed_audio [file join $out_root reports post-route managed-audio]
    close_design
    log_step "Evaluate four static clock-profile scenarios from the routed checkpoint"
    qor_report_static_profile_scenarios $checkpoint \
        [file join $out_root reports post-route profile-scenarios] \
        $qor_policy_file $python_cmd $cache_script

    set postroute_result [impl_gate $repo_root $python_cmd $cache_script post-route]
    if {[lindex $postroute_result 0] ne "1"} {
        error "Post-route original-constraint QoR gate failed; bitstream was skipped: $postroute_result"
    }
    log_step "Original-constraint post-route QoR gate passed"

    # The signoff reports and bitstream refer to the same physical design.
    set reports [file join $out_root reports]
    foreach report [glob -nocomplain -types f -directory [file join $reports post-route] *] {
        file copy -force $report $reports
    }
    return $checkpoint
}

proc launch_impl_and_gate {repo_root python_cmd cache_script use_incremental} {
    set run [get_runs impl_1]
    set experiment_1080p60 [expr {[info exists ::env(ZYNQ_GBA_EXPERIMENT_1080P60)] &&
                                  $::env(ZYNQ_GBA_EXPERIMENT_1080P60) eq "1"}]
    if {$use_incremental} {
        set_property AUTO_INCREMENTAL_CHECKPOINT 0 $run
        set_property INCREMENTAL_CHECKPOINT $::incremental_dcp $run
        log_step "Implementation uses requested DCP: $::incremental_dcp"
    } else {
        catch {reset_property INCREMENTAL_CHECKPOINT $run}
        catch {set_property AUTO_INCREMENTAL_CHECKPOINT 0 $run}
        log_step "Implementation uses clean placement and routing"
    }

    # A candidate includes hold repair, profile reports and the signoff gate.
    # A checker error must never start another placement or erase its DCP.
    set mode [expr {$use_incremental ? "incremental" : "clean"}]
    puts "FPGA_FLOW_IMPL_BEGIN mode=$mode"
    if {[catch {
        run_impl_candidate $repo_root $python_cmd $cache_script $experiment_1080p60
    } checkpoint options]} {
        puts stderr "FPGA_FLOW_IMPL_STOP mode=$mode retry=none"
        return -options $options $checkpoint
    }
    puts "FPGA_FLOW_IMPL_PASS mode=$mode"
    return $checkpoint
}

#-----------------------------------------------------------------------------
# Stage 1 — Open the version-controlled Vivado project
#-----------------------------------------------------------------------------
log_step "Stage 1: open tracked Vivado project"

if {![file isfile $canonical_project_file]} {
    error "Canonical Vivado project is missing: $canonical_project_file"
}
if {$project_copy_mode} {
    set output_root [file normalize $out_root]
    set project_dir [file normalize $project_dir]
    if {$project_dir eq $output_root || ![string match "${output_root}/*" $project_dir]} {
        error "Flow project workspace must be inside the build output directory: $project_dir"
    }
    if {[file exists $project_dir]} {
        file delete -force $project_dir
    }
    file mkdir [file dirname $project_dir]
    open_project -read_only $canonical_project_file
    save_project_as -exclude_run_results -force $project_name $project_dir
    close_project
}
if {![file isfile $project_file]} {
    error "Vivado working project is missing: $project_file"
}
set python_cmd [resolve_python]
set qor_policy_file [file join $repo_root scripts flow qor_policy.toml]
if {![file isfile $qor_policy_file]} {
    error "QoR margin policy is missing: $qor_policy_file"
}
set policy_output [run_cache_tool $python_cmd $cache_script policy-values --policy $qor_policy_file]
set qor_policy [dict create]
foreach line [split $policy_output "\n"] {
    if {$line eq ""} { continue }
    set fields [split $line "\t"]
    if {[llength $fields] != 2} {
        error "QoR policy loader returned malformed data: $line"
    }
    dict set qor_policy [lindex $fields 0] [lindex $fields 1]
}
foreach key {policy_version candidate_slack_limit_ns target_whs_ns target_guardband_ns collection_limit max_lut_delta max_bram_tile_delta directive} {
    if {![dict exists $qor_policy $key]} {
        error "QoR policy is missing hold optimization value $key"
    }
}
open_project $project_file
if {$project_copy_mode} {
    foreach run_name {synth_1 impl_1} {
        set run [get_runs $run_name]
        catch {reset_property INCREMENTAL_CHECKPOINT $run}
        catch {set_property AUTO_INCREMENTAL_CHECKPOINT 0 $run}
        reset_run $run_name
    }
}
set_param general.maxThreads 8
set bd [get_files -quiet [file join $project_dir gba-zynq7020.srcs sources_1 bd zynq_gba_system zynq_gba_system.bd]]
if {[llength $bd] != 1} {
    set bd [get_files -quiet *zynq_gba_system.bd]
}
if {[llength $bd] != 1} {
    error "Tracked project must contain exactly one zynq_gba_system.bd"
}
set resume_manifest [file join $repo_root config hardware_resume.json]
set resume_state [file join $repo_root build fpga-flow state hardware_design_resume.json]
set vivado_version [string trim [version -short]]
set synth_checkpoint [file join $project_dir "$project_name.runs" synth_1 zynq_gba_system_wrapper.dcp]
set routed_checkpoint [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper_postroute_physopt.dcp]
if {![file isfile $routed_checkpoint]} {
    set routed_checkpoint [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper_routed.dcp]
}
set synth_resume_ok [resume_checkpoint_matches \
    $repo_root $python_cmd $cache_script $resume_manifest $resume_state \
    $vivado_version synth $synth_checkpoint]
set routed_resume_ok [resume_checkpoint_matches \
    $repo_root $python_cmd $cache_script $resume_manifest $resume_state \
    $vivado_version routed $routed_checkpoint]
if {$project_copy_mode} {
    set synth_resume_ok 0
    set routed_resume_ok 0
}
if {$routed_resume_ok && !$synth_resume_ok} {
    set routed_resume_ok 0
}
# A timing-only integration change invalidates routing, not the matching netlist.
set bounds_file [file join $script_dir check_managed_audio.tcl]
set bounds_stamp "$routed_checkpoint.audio"
if {$routed_resume_ok} {
    set recipe ""
    if {[file isfile $bounds_stamp]} {
        set fd [open $bounds_stamp r]
        set recipe [string trim [read $fd]]
        close $fd
    }
    if {$recipe ne [qor_file_sha256 $bounds_file]} {
        log_step "EVIP managed timing bounds changed; reuse synthesis only"
        set routed_resume_ok 0
    }
}
if {$routed_only && !$routed_resume_ok} {
    error "GBA_ROUTED_ONLY_MISS: no matching routed checkpoint; synthesis and implementation are forbidden"
}
# The reference may live inside impl_1. Retain it before any run reset.
set incremental_dcp {}
if {!$routed_resume_ok && [info exists ::env(ZYNQ_GBA_INCREMENTAL_DCP)] &&
    $::env(ZYNQ_GBA_INCREMENTAL_DCP) ne {}} {
    set incremental_dcp [file normalize $::env(ZYNQ_GBA_INCREMENTAL_DCP)]
    if {![file isfile $incremental_dcp] || ![string equal -nocase [file extension $incremental_dcp] ".dcp"]} {
        error "GBA_INCREMENTAL_MISS: requested reference DCP is unavailable"
    }
    set incremental_cache_dir [file join $out_root flow incremental_dcp]
    file mkdir $incremental_cache_dir
    set retained_dcp [file join $incremental_cache_dir last_good_routed.dcp]
    if {$incremental_dcp ne [file normalize $retained_dcp]} {
        file copy -force $incremental_dcp $retained_dcp
    }
    set incremental_dcp [file normalize $retained_dcp]
    log_step "Retained requested incremental DCP: $incremental_dcp"
}
if {$synth_resume_ok} {
    log_step "Hardware source fingerprint and synthesis checkpoint match; skip Block Design regeneration"
    if {$routed_resume_ok} {
        log_step "Post-route checkpoint hash also matches; Vivado route can be reused"
    }
} else {
    log_step "Hardware source identity changed or no matching synthesis checkpoint; refresh the Block Design"
    set bd [get_files -quiet [file join $project_dir gba-zynq7020.srcs sources_1 bd zynq_gba_system zynq_gba_system.bd]]
    if {[llength $bd] != 1} {
        set bd [get_files -quiet *zynq_gba_system.bd]
    }
    if {[llength $bd] != 1} {
        error "Tracked project must contain exactly one zynq_gba_system.bd"
    }
    set audio_root [file join $repo_root ip-repo embedded-audio-ip]
    set_property ip_repo_paths [list $evip_ip_repo [file join $audio_root ip_repo] [file join $repo_root ip-repo led-controller ip_repo]] [current_project]
    if {![llength [get_files -quiet *ea_held_pcm.sv]]} {
        add_files -norecurse [file join $audio_root ip adapters ea_held_pcm.sv]
    }
    if {![llength [get_files -quiet *ea_cdc.xdc]]} {
        add_files -fileset constrs_1 -norecurse [file join $audio_root ip constraints ea_cdc.xdc]
    }
    update_ip_catalog
    open_bd_design $bd
    set gba_ref [get_ips -quiet zynq_gba_system_gba_pl_top_0_0]
    if {[llength $gba_ref] != 1} { error "GBA module reference was not found" }
    update_module_reference $gba_ref
    set embedded_video_ip_bd_cell [get_bd_cells -quiet hdmi_video_pipeline]
    if {[llength $embedded_video_ip_bd_cell] != 1} {
        error "Tracked Block Design must contain exactly one hdmi_video_pipeline IP cell"
    }
    log_step "Configure EmbeddedVideoIP 3.0 TX, EmbeddedAudioIP and LedController"
    evip_bd_configure_composite
    gba_bd_connect_audio
    gba_bd_connect_led
    # A frequency match alone does not prove synchronous operation.
    foreach {driver sinks} {
        ps_core/FCLK_CLK0 {hdmi_video_pipeline/hdmi_ref_clk}
        pcm_split/sample_ce {gba_pl_top_0/audio_sample_ce hdmi_video_pipeline/audio_ref_ce}
        ps_core/FCLK_CLK1 {pcm_split/clk gba_pl_top_0/clk_100 audio/aclk audio/audio_ref_clk hdmi_video_pipeline/audio_pcm_clk led_ctrl/s_axi_aclk hdmi_video_ctrl_ic/M02_ACLK hdmi_video_ctrl_ic/M03_ACLK}
        ps_core/FCLK_CLK2 {hdmi_video_pipeline/aclk}
        rst_100M/peripheral_aresetn {pcm_split/aresetn audio/aresetn led_ctrl/s_axi_aresetn hdmi_video_ctrl_ic/M02_ARESETN hdmi_video_ctrl_ic/M03_ARESETN}
        rst_video_150M/peripheral_aresetn {hdmi_video_pipeline/aresetn}
    } {
        set expected_net [get_bd_nets -of_objects [get_bd_pins $driver]]
        foreach sink $sinks {
            if {[llength $expected_net] != 1 || [get_bd_nets -of_objects [get_bd_pins $sink]] ne $expected_net} {
                error "Clock/reset domain mismatch: $driver -> $sink"
            }
        }
    }
    if {[llength [get_bd_pins -quiet gba_pl_top_0/audio_sample_ce]] != 1 ||
        [get_property CONFIG.BITS [get_bd_cells audio]] != 24} {
        error "GBA PCM bridge or audio profile is stale"
    }
    validate_bd_design
    set pipeline [get_bd_cells hdmi_video_pipeline]
    foreach {parameter expected} [list \
        DIRECTION 0 \
        SUPPORTED_VICS $evip_supported_vics \
        DVI_ONLY $evip_dvi_only \
        MANAGED_AUDIO 1 AUDIO_TAGGED 1 AUDIO_REALTIME 1 EXTERNAL_AUDIO_REF 1 \
        ENABLE_HDMI_AUDIO $evip_enable_hdmi_audio \
        AUDIO_SAMPLE_RATE_HZ $evip_audio_sample_rate_hz \
        AXI_ADDR_WIDTH $evip_axi_addr_width] {
        set actual [get_property CONFIG.$parameter $pipeline]
        if {$actual ne $expected} {
            error "EmbeddedVideoIP $parameter: expected $expected, got $actual"
        }
    }
    if {[llength [get_bd_cells -quiet hdmi_vpss]] != 0} {
        error "Legacy VPSS must be removed from the GBA video path."
    }
    if {[llength [get_bd_cells -quiet hdmi_axis_frame_pad]] != 0} {
        error "Legacy frame-pad must be removed from the GBA video path."
    }
    if {[llength [get_bd_cells -quiet hdmi_gba_nn_canvas]] != 1} {
        error "GBA integer scaler/full-canvas module is missing from the BD."
    }
    save_bd_design
    log_step "Applied current EmbeddedVideoIP consumer parameters to the Block Design"
    log_step "Refresh Block Design output products from current IP sources"
    generate_target all $bd
    make_wrapper -files $bd -top -import -force
    set_property top zynq_gba_system_wrapper [get_filesets sources_1]
    set bridge [file join $project_dir $project_name.gen sources_1 bd zynq_gba_system ip zynq_gba_system_gba_pl_top_0_0 synth zynq_gba_system_gba_pl_top_0_0.v]
    set bridge_fd [open $bridge r]
    set bridge_text [read $bridge_fd]
    close $bridge_fd
    if {[string first ".ac_mclk(" $bridge_text] >= 0 || [string first ".audio_sample_ce(" $bridge_text] < 0} {
        error "Out-of-date GBA module products"
    }
    export_ip_user_files -of_objects $bd -no_script -sync -force
    evip_bd_apply_z7_clock_constraints
    set hdmi_clk_legacy_xdc [get_files -quiet *zynq_gba_system_hdmi_clk_gen_0.xdc]
    if {[llength $hdmi_clk_legacy_xdc] > 0} {
        set_property used_in_synthesis false $hdmi_clk_legacy_xdc
        set_property used_in_implementation false $hdmi_clk_legacy_xdc
    }
    update_compile_order -fileset sources_1
    set routed_resume_ok 0
}
if {!$synth_resume_ok} {
    log_step "No matching synthesis checkpoint; reset synthesis and implementation"
    reset_run synth_1
    reset_run impl_1
} elseif {!$routed_resume_ok} {
    log_step "Synthesis checkpoint matches; reset implementation for the changed or unrecorded route result"
    reset_run impl_1
}

#-----------------------------------------------------------------------------
# Stage 2 — Synthesis (incremental when possible)
#-----------------------------------------------------------------------------
log_step "Stage 2: synthesis"

set_param general.maxThreads 8
set_property XPM_LIBRARIES {XPM_CDC XPM_MEMORY} [current_project]
# Replicate high-fanout reset/control drivers before timing-driven placement.
set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveFanoutOpt [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs impl_1]

# Force a Vivado run current only after design and checkpoint hashes match.
if {$synth_resume_ok} {
    resume_force_up_to_date [get_runs synth_1] "synth_1"
}
if {$routed_resume_ok} {
    resume_force_up_to_date [get_runs impl_1] "impl_1"
}

# Check if synthesis output is already valid
set synth_complete 0
set synth_run [get_runs -quiet synth_1]
if {[llength $synth_run] > 0} {
    set synth_status [get_property STATUS $synth_run]
    set synth_status_lower [string tolower $synth_status]
    if {[string match "*out-of-date*" $synth_status_lower] ||
        [string match "*needs reset*" $synth_status_lower]} {
        if {$synth_resume_ok} {
            error "Vivado still reports synth_1 out-of-date after verified NEEDS_REFRESH reset"
        }
        log_step "Synthesis design fingerprint changed; reset synthesis and implementation runs"
        reset_run synth_1
        reset_run impl_1
        set synth_run [get_runs synth_1]
        set synth_status [get_property STATUS $synth_run]
        set synth_status_lower [string tolower $synth_status]
    }
    if {[string match "*xst completed*" $synth_status_lower] ||
        [string match "*synthesis finished*" $synth_status_lower] ||
        [string match "*synth_design complete*" $synth_status_lower]} {
        log_step "Stage 2: synthesis already complete — skip"
        set synth_complete 1
    }
}

if {!$synth_complete} {
    if {$routed_only} {error "GBA_ROUTED_ONLY_MISS: synthesis is not complete"}
    if {[info exists ::env(ZYNQ_GBA_EXPERIMENT_1080P60)] &&
        $::env(ZYNQ_GBA_EXPERIMENT_1080P60) eq "1"} {
        set synth_run [get_runs synth_1]
        set_property AUTO_INCREMENTAL_CHECKPOINT 0 $synth_run
        catch {reset_property INCREMENTAL_CHECKPOINT $synth_run}
        if {[get_property AUTO_INCREMENTAL_CHECKPOINT $synth_run]} {
            error "Unable to disable incremental synthesis for the 1080p60 experiment"
        }
        if {!$synth_resume_ok} {
            reset_run synth_1
        }
        log_step "1080p60 experiment synthesis has no incremental checkpoint"
    }
    launch_runs synth_1 -jobs 8
    wait_on_run synth_1
    set synth_status [string tolower [get_property STATUS [get_runs synth_1]]]
    if {![string match "*synthesis finished*" $synth_status] &&
        ![string match "*synth_design complete*" $synth_status]} {
        error "Synthesis did not complete successfully: $synth_status"
    }
}
set synth_checkpoint [file join $project_dir "$project_name.runs" synth_1 zynq_gba_system_wrapper.dcp]
resume_checkpoint_record $repo_root $python_cmd $cache_script \
    $resume_manifest $resume_state $vivado_version synth $synth_checkpoint

# Check the linked netlist before placement. Use the same pointer endpoints
# and clock multiplicities as signoff, never a blanket CDC severity waiver.
if {!$routed_resume_ok} {
    set pre [file join $out_root reports pre-place]
    file mkdir $pre
    open_run synth_1
    report_clocks -file [file join $pre clocks.rpt]
    report_timing_summary -delay_type min_max -file [file join $pre timing.rpt]
    report_exceptions -ignored -file [file join $pre ignored.rpt]
    report_cdc -details -file [file join $pre cdc.rpt]
    if {[llength [get_ports -quiet {leds[*]}]] != 10} { error "Missing LED channels" }
    foreach group {480 sd 720 1080p30 1080p60} {
        if {[llength [get_clocks -quiet "evip_${group}_*"]] != 4} { error "Incomplete EVIP clocks for $group" }
    }
    puts [run_cache_tool $python_cmd -c {import sys,pathlib;sys.path.insert(0,sys.argv[1]);from incremental_build_cache import combined_cdc_gate;ok,details=combined_cdc_gate(pathlib.Path(sys.argv[2]));print(details);sys.exit(int(not ok))} [file dirname $cache_script] [file join $pre cdc.rpt]]
    set linked_synth [file join $pre linked_synth.dcp]
    write_checkpoint -force $linked_synth
    close_design
    log_step "Pre-placement CDC checks passed"
    qor_report_static_profile_scenarios $linked_synth [file join $pre profiles] \
        $qor_policy_file $python_cmd $cache_script 1
}

#-----------------------------------------------------------------------------
# Stage 3 — Implementation (incremental when possible)
#-----------------------------------------------------------------------------
log_step "Stage 3: implementation"

set experiment_1080p60 0
if {[info exists ::env(ZYNQ_GBA_EXPERIMENT_1080P60)] &&
    $::env(ZYNQ_GBA_EXPERIMENT_1080P60) eq "1"} {
    set experiment_1080p60 1
}
set resume_postroute 0
set impl_run [get_runs impl_1]
if {$routed_resume_ok} {
    log_step "Matching routed checkpoint found; resume hold/signoff without synthesis, place, or route"
    set resume_postroute 1
} else {
    set impl_status_lower [string tolower [get_property STATUS $impl_run]]
    if {[string match "*out-of-date*" $impl_status_lower] ||
        [string match "*needs reset*" $impl_status_lower]} {
        log_step "Implementation design fingerprint changed; reset implementation run"
        reset_run impl_1
    }
}
if {$resume_postroute} {
    set signed_off_dcp [run_impl_candidate \
        $repo_root $python_cmd $cache_script $experiment_1080p60 1]
} else {
    set signed_off_dcp [launch_impl_and_gate \
        $repo_root $python_cmd $cache_script [expr {$incremental_dcp ne ""}]]
}

# Stage 4 — Generate the bitstream directly from the signed-off DCP.
#-----------------------------------------------------------------------------
set bitstream_file [file join $project_dir "$project_name.runs" impl_1 zynq_gba_system_wrapper.bit]
log_step "Stage 4: write bitstream from the signed-off checkpoint and export XSA"
open_checkpoint $signed_off_dcp
write_bitstream -force $bitstream_file
close_design

# Export in the real project context to retain the Block Design handoff.
open_run impl_1
if {[file exists $xsa_file]} { file delete -force $xsa_file }
write_hw_platform -fixed -include_bit -force -file $xsa_file
log_step "done — $xsa_file"
set routed_dcp $signed_off_dcp
puts "GBA_BUILD_BITSTREAM=$bitstream_file"
puts "GBA_BUILD_XSA=$xsa_file"
puts "GBA_BUILD_ROUTED_DCP=$routed_dcp"
puts "GBA_BUILD_TIMING_REPORT=[file join $out_root reports timing_summary.rpt]"
puts "GBA_BUILD_DRC_REPORT=[file join $out_root reports drc.rpt]"
close_project
exit
