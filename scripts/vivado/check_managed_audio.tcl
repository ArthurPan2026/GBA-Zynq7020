# Run on the exact signed-off routed DCP. No physical changes or timing waivers.
# The EVIP 3.0 scoped XDC has two Tcl control structures that the project
# XDC reader skips. Reapply their bounds in Tcl and require coverage.
proc gba_managed_audio_bounds {} {
    set checks {}
    foreach bridge {command_sync status_sync} {
        set src [get_cells -hier -filter "NAME =~ *g_engine.$bridge/src_gain_hold_reg*"]
        set dst [get_cells -hier -filter "NAME =~ *g_engine.$bridge/gain_meta_reg*"]
        # Status has two fixed bits for this build.
        set min_bits [expr {$bridge eq "command_sync" ? 17 : 15}]
        if {[llength $src] != $min_bits || [llength $dst] != 17} {
            error "Incomplete $bridge crossing: $src -> $dst"
        }
        foreach cell $src {
            set d [string map {src_gain_hold_reg gain_meta_reg} $cell]
            lappend checks [get_pins "$d/D"]
        }
        set_max_delay -datapath_only 8.000 -from $src -to $dst
        set_bus_skew 5.500 -from $src -to $dst
    }
    set events [get_pins -hier -regexp {.*(measure/edge_sync|u_audio_packet_source/.*req_sync|engine/accept_sync)_reg\[0\]/D}]
    if {[llength $events]!=3} {error "Expected three event inputs: $events"}
    foreach pin $events {
        set launch [all_fanin -flat -startpoints_only -only_cells -to $pin]
        if {[llength $launch]!=1} {error "Unexpected event driver: $pin $launch"}
        set_max_delay -datapath_only 6.000 -from $launch -to $pin
    }
    return [list $events $checks]
}

proc gba_managed_audio_place {} {
    gba_managed_audio_bounds
    set reset_pin [get_pins -hier -filter {NAME =~ */igba_savestates/reset_reg/Q}]
    if {[llength $reset_pin]!=1} {error "Missing save-state reset driver"}
    set net [get_nets -of_objects $reset_pin]
    set_property FORCE_MAX_FANOUT 96 $net
    puts "GBA reset fanout optimization: $net"
}

proc gba_check_managed_audio {dir} {
    file mkdir $dir
    lassign [gba_managed_audio_bounds] events data
    set report [open [file join $dir checks.tsv] w]
    puts $report "endpoint\trequirement_ns\tslack_ns"
    set checks [concat $data $events]
    if {[llength $checks]<35} {error "Missing managed-audio D pins"}
    foreach pin $checks {
        set bound [expr {[lsearch -exact $events $pin]>=0 ? 6.0 : 8.0}]
        set path [get_timing_paths -setup -to $pin -max_paths 1 -no_report_unconstrained]
        if {[llength $path]!=1} {error "Unconstrained: $pin"}
        set req [get_property REQUIREMENT $path]
        set slack [get_property SLACK $path]
        puts $report "$pin\t$req\t$slack"
        if {abs($req-$bound)>0.001 || $slack<0} {error "Timing failed: $pin $req $slack"}
    }
    close $report
    set skew [report_bus_skew -return_string]
    set out [open [file join $dir bus_skew.rpt] w]
    puts $out $skew
    close $out
    if {[string first "VIOLATED" $skew]>=0} {error "Bus skew failed"}
    foreach name {command_sync status_sync} {
        if {[string first "$name/gain_meta_reg" $skew]<0} {error "Missing $name skew results"}
    }
    puts "GBA_MANAGED_AUDIO_PASS pins=[llength $checks]"
}

if {[info exists argc] && $argc==3 && [lindex $argv 0] eq "check_audio"} {
    open_checkpoint [lindex $argv 1]
    gba_check_managed_audio [lindex $argv 2]
    close_design
    exit
}
