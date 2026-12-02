# Post-route hold-margin optimization and original-constraint restoration.

proc qor_file_sha256 {path} {
    if {![file isfile $path]} {
        error "QoR input is missing for fingerprinting: $path"
    }
    set output [exec sha256sum -- $path]
    return [lindex $output 0]
}

proc qor_launch_clock_pin {path} {
    set data_start_name [get_property STARTPOINT_PIN $path]
    set data_start [get_pins -quiet $data_start_name]
    if {[llength $data_start] != 1} {
        error "Hold path has no unique register data startpoint pin: $data_start_name"
    }
    set source_cell [get_cells -quiet -of_objects $data_start]
    if {[llength $source_cell] != 1} {
        error "Hold path startpoint is not driven by one sequential cell: $data_start_name"
    }
    set launch_clock [get_property STARTPOINT_CLOCK $path]
    if {$launch_clock eq {}} {
        error "Hold path has no launch clock: $data_start_name"
    }
    set matching_clock_pins {}
    foreach clock_pin [get_pins -quiet -of_objects $source_cell -filter {IS_CLOCK}] {
        set clocks [get_clocks -quiet -of_objects $clock_pin]
        foreach clock $clocks {
            if {[get_property NAME $clock] eq $launch_clock} {
                lappend matching_clock_pins $clock_pin
                break
            }
        }
    }
    if {[llength $matching_clock_pins] != 1} {
        error "Expected one valid launch clock pin for $data_start_name on $launch_clock; found [llength $matching_clock_pins]"
    }
    return [lindex $matching_clock_pins 0]
}

proc qor_validate_path_anchors {from_pin to_pin} {
    set from_objects [get_pins -quiet $from_pin]
    set to_objects [get_pins -quiet $to_pin]
    if {[llength $from_objects] != 1 ||
        [get_property DIRECTION $from_objects] ne "IN" ||
        [get_property IS_CLOCK $from_objects] ne "1"} {
        error "Temporary hold target startpoint is not a unique sequential clock pin: $from_pin"
    }
    if {[llength $to_objects] != 1 ||
        [get_property DIRECTION $to_objects] ne "IN" ||
        [get_property IS_CLOCK $to_objects] eq "1"} {
        error "Temporary hold target endpoint is not a non-clock data input pin: $to_pin"
    }
}

proc qor_min_delay_target {data_delay slack target_whs guardband} {
    foreach value [list $data_delay $slack $target_whs $guardband] {
        if {![string is double -strict $value]} {
            error "Hold min-delay calculation requires numeric inputs"
        }
    }
    set target [expr {
        double($data_delay) + double($target_whs) +
        double($guardband) - double($slack)
    }]
    if {$target <= 0.0} {
        error "Derived temporary min-delay target is not positive"
    }
    return [format %.6f $target]
}

proc qor_write_audit {path values} {
    set stream [open $path w]
    foreach key [lsort [dict keys $values]] {
        puts $stream "$key=[dict get $values $key]"
    }
    close $stream
}

proc qor_hold_audit_matches_current {audit_file checkpoint policy_file hook_file build_script_file policy} {
    foreach path [list $audit_file $checkpoint $policy_file $hook_file $build_script_file] {
        if {![file isfile $path]} {
            return 0
        }
    }
    set stream [open $audit_file r]
    set content [read $stream]
    close $stream
    set recorded [dict create]
    foreach line [split $content "\n"] {
        set separator [string first "=" $line]
        if {$separator <= 0} {
            continue
        }
        set key [string range $line 0 [expr {$separator - 1}]]
        set value [string range $line [expr {$separator + 1}] end]
        dict set recorded $key $value
    }
    set expected [dict create \
        policy_version [dict get $policy policy_version] \
        policy_sha256 [qor_file_sha256 $policy_file] \
        hold_hook_sha256 [qor_file_sha256 $hook_file] \
        build_script_sha256 [qor_file_sha256 $build_script_file] \
        checkpoint_sha256 [qor_file_sha256 $checkpoint] \
        original_constraint_snapshot_written 1 \
        original_constraint_snapshot_reloaded 1 \
        cleanup_complete 1 \
        path_segmentation_count 0 \
        temporary_constraints_remaining 0]
    dict for {key value} $expected {
        if {![dict exists $recorded $key] || [dict get $recorded $key] ne $value} {
            return 0
        }
    }
    set snapshot [file join [file dirname $audit_file] original_timing_constraints.xdc]
    if {![file isfile $snapshot] ||
        ![dict exists $recorded original_constraints_sha256] ||
        [qor_file_sha256 $snapshot] ne [dict get $recorded original_constraints_sha256]} {
        return 0
    }
    return 1
}

proc qor_run_postroute_hold_fix {checkpoint report_dir policy policy_file hook_file build_script_file} {
    set before_util [file join $report_dir hold_util_before.rpt]
    set after_util [file join $report_dir hold_util_after.rpt]
    set temp_exceptions [file join $report_dir temporary_hold_exceptions.xdc]
    set valid_exceptions [file join $report_dir valid_exceptions_after_cleanup.xdc]
    set original_constraints_snapshot [file join $report_dir original_timing_constraints.xdc]
    set exceptions_report [file join $report_dir exceptions_after_cleanup.rpt]
    set audit_file [file join $report_dir hold_audit.tsv]
    set optimized_checkpoint "$checkpoint.holdopt.tmp.dcp"
    file mkdir $report_dir

    set opened 0
    set failure [catch {
        open_checkpoint $checkpoint
        set opened 1
        report_utilization -file $before_util
        write_xdc -force -file $original_constraints_snapshot
        if {![file isfile $original_constraints_snapshot] || [file size $original_constraints_snapshot] == 0} {
            error "The routed checkpoint did not export its original timing constraints"
        }
        set original_constraints_sha256 [qor_file_sha256 $original_constraints_snapshot]
        set snapshot_stream [open $original_constraints_snapshot r]
        set snapshot_text [read $snapshot_stream]
        close $snapshot_stream
        set original_min_delays [regexp -all -nocase {(^|\n)[ \t]*set_min_delay([ \t]|$)} $snapshot_text]
        if {$original_min_delays != 0} {
            error "The original routed timing snapshot already contains set_min_delay constraints"
        }

        set limit [dict get $policy collection_limit]
        set slack_limit [dict get $policy candidate_slack_limit_ns]
        set paths [get_timing_paths -quiet -hold -no_report_unconstrained \
            -slack_lesser_than $slack_limit -max_paths $limit -nworst $limit]
        set path_count [llength $paths]
        if {$path_count >= $limit} {
            error "Hold path collection reached the configured cap ($limit); refusing an incomplete optimization set"
        }

        set targets [dict create]
        set segmented 0
        foreach path $paths {
            set slack [get_property SLACK $path]
            set data_delay [get_property DATAPATH_DELAY $path]
            if {$slack eq {} || $data_delay eq {} || ![string is double -strict $slack] ||
                ![string is double -strict $data_delay]} {
                error "Hold path is missing numeric slack or datapath delay"
            }
            set data_start [get_property STARTPOINT_PIN $path]
            set end_pin [get_property ENDPOINT_PIN $path]
            set from_pin [qor_launch_clock_pin $path]
            set to_objects [get_pins -quiet $end_pin]
            if {[llength $to_objects] != 1} {
                error "Hold path has no unique data endpoint pin: $end_pin"
            }
            qor_validate_path_anchors $from_pin $to_objects
            set from_name [get_property NAME [get_pins -quiet $from_pin]]
            set to_name [get_property NAME $to_objects]
            set start_clock [get_property STARTPOINT_CLOCK $path]
            set end_clock [get_property ENDPOINT_CLOCK $path]
            if {$start_clock eq {} || $end_clock eq {}} {
                error "Hold path is missing a launch or capture clock: $data_start -> $end_pin"
            }

            set desired_delay [qor_min_delay_target $data_delay $slack \
                [dict get $policy target_whs_ns] [dict get $policy target_guardband_ns]]
            set key "$from_name|$to_name"
            set record [dict create from $from_name to $to_name \
                target_ns $desired_delay paths 1 startpoints [list $data_start] \
                launch_clocks [list $start_clock] capture_clocks [list $end_clock]]
            if {[dict exists $targets $key]} {
                set record [dict get $targets $key]
                if {$desired_delay > [dict get $record target_ns]} {
                    dict set record target_ns $desired_delay
                }
                dict incr record paths
                if {[lsearch -exact [dict get $record startpoints] $data_start] < 0} {
                    dict lappend record startpoints $data_start
                }
                if {[lsearch -exact [dict get $record launch_clocks] $start_clock] < 0} {
                    dict lappend record launch_clocks $start_clock
                }
                if {[lsearch -exact [dict get $record capture_clocks] $end_clock] < 0} {
                    dict lappend record capture_clocks $end_clock
                }
            }
            dict set targets $key $record
        }

        set applied 0
        dict for {key record} $targets {
            set from_pin [get_pins -quiet [dict get $record from]]
            set to_pin [get_pins -quiet [dict get $record to]]
            qor_validate_path_anchors $from_pin $to_pin
            set target [format %.6f [dict get $record target_ns]]
            set_min_delay $target -from $from_pin -to $to_pin
            incr applied
        }

        report_exceptions -write_valid_exceptions -file $temp_exceptions
        set temp_stream [open $temp_exceptions r]
        set temp_text [read $temp_stream]
        close $temp_stream
        set temp_count [regexp -all -nocase {(^|\n)[ \t]*set_min_delay([ \t]|$)} $temp_text]
        if {$temp_count != $applied} {
            error "Temporary minimum-delay exceptions were not all recognized: applied=$applied reported=$temp_count"
        }

        if {$applied > 0} {
            log_step "Applying aggressive routed hold optimization to $applied deduplicated path targets"
            phys_opt_design -directive [dict get $policy directive]
        } else {
            log_step "No routed min paths are below the hold optimization target"
        }
        report_utilization -file $after_util

        reset_timing
        read_xdc -no_add $original_constraints_snapshot
        set snapshot_reloaded 1
        update_timing
        report_exceptions -file $exceptions_report
        report_exceptions -write_valid_exceptions -file $valid_exceptions

        set valid_stream [open $valid_exceptions r]
        set valid_text [read $valid_stream]
        close $valid_stream
        set remaining [regexp -all -nocase {(^|\n)[ \t]*set_min_delay([ \t]|$)} $valid_text]
        if {$remaining != 0} {
            error "Temporary set_min_delay constraints remain after original timing constraints were reloaded"
        }

        set cleanup_timed 0
        dict for {key record} $targets {
            set from_pin [get_pins -quiet [dict get $record from]]
            set to_pin [get_pins -quiet [dict get $record to]]
            set restored_paths [get_timing_paths -quiet -hold -no_report_unconstrained \
                -from $from_pin -to $to_pin -max_paths 100 -nworst 100]
            if {[llength $restored_paths] == 0} {
                error "A targeted path is no longer timed after restoring project/IP constraints: $key"
            }
            foreach restored $restored_paths {
                if {[get_property STARTPOINT_CLOCK $restored] eq {} ||
                    [get_property ENDPOINT_CLOCK $restored] eq {} ||
                    [get_property STARTPOINT_PIN $restored] eq {} ||
                    [get_property ENDPOINT_PIN $restored] eq {}} {
                    incr segmented
                }
            }
            if {$segmented != 0} {
                error "Timing path segmentation was detected after constraint restoration"
            }
            incr cleanup_timed
        }

        write_checkpoint -force $optimized_checkpoint
        set audit [dict create \
            policy_version [dict get $policy policy_version] \
            policy_sha256 [qor_file_sha256 $policy_file] \
            hold_hook_sha256 [qor_file_sha256 $hook_file] \
            build_script_sha256 [qor_file_sha256 $build_script_file] \
            checkpoint_sha256 pending \
            original_constraints_sha256 $original_constraints_sha256 \
            original_constraint_snapshot_written 1 \
            original_constraint_snapshot_reloaded $snapshot_reloaded \
            cleanup_complete 1 \
            temporary_constraint_count [dict size $targets] \
            applied_constraint_count $applied \
            path_segmentation_count $segmented \
            temporary_constraints_remaining $remaining \
            cleanup_timed_path_count $cleanup_timed]
    } result options]
    if {$opened} {
        catch {close_design}
    }
    if {$failure} {
        catch {file delete -force $optimized_checkpoint}
        return -options $options $result
    }
    file rename -force $optimized_checkpoint $checkpoint
    dict set audit checkpoint_sha256 [qor_file_sha256 $checkpoint]
    qor_write_audit $audit_file $audit
    log_step "Restored the routed checkpoint constraint snapshot and saved the hold-optimized checkpoint"
    return [dict create baseline_util $before_util final_util $after_util audit $audit_file \
        exceptions $exceptions_report valid_exceptions $valid_exceptions \
        original_constraints $original_constraints_snapshot temporary_exceptions $temp_exceptions]
}
