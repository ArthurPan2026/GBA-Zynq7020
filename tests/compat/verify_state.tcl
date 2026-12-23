# XSDB, read only. Check a completed GSS2 snapshot in live DDR. Never print
# or persist its payload. Use "rom" only if no in-memory ROM edits apply.
proc crc_words {address words} {
    set crc 0
    while {$words > 0} {
        set count [expr {min($words, 8192)}]
        set data [mrd -force -bin -size w $address $count]
        if {[string length $data] != 4 * $count} {error "Short memory read"}
        set crc [zlib crc32 $data $crc]
        incr address [expr {4 * $count}]
        incr words -$count
    }
    return $crc
}

proc verify_state {slot expected bytes {check {}}} {
    if {$slot ni {0 1 2 3 checkpoint} ||
        ![regexp {^[0-9a-fA-F]{8}$} $expected] || ![string is integer -strict $bytes] ||
        $bytes <= 0 || $bytes > 0x2000000 || $check ni {{} rom}} {
        error "Usage: xsdb verify_state.tcl 0|1|2|3|checkpoint ROM_CRC32_HEX ROM_BYTES ?rom?"
    }
    # The persistent rewind checkpoint has its own mailbox, outside the user slots.
    if {$slot eq "checkpoint"} {set slot 7}
    scan $expected %x expected_crc
    lassign [mrd -force -value 0x40000200 4] magic abi caps build
    if {$magic != 0x5A474241 || $abi != 0x00030000 || $build != 0x55F4BAFC} {
        error "Snapshot ABI mismatch"
    }
    set base [expr {0x14000000 + $slot * 0x80000}]
    lassign [mrd -force -value $base 2] counter words
    if {$counter != 0 || $words != 0x18346} {error "Invalid slot header"}
    set end [expr {$base + $words * 4}]
    set footer [mrd -force -value $end 24]
    lassign $footer tag identity cart size
    set checksum [lindex $footer 23]
    if {$tag != 0x32535347 || $identity != $build || $cart != $expected_crc || $size != $bytes} {
        error "Snapshot identity mismatch"
    }
    set actual [crc_words $base [expr {$words + 23}]]
    if {$actual != $checksum || $footer ne [mrd -force -value $end 24]} {
        error "Snapshot changed during read or failed CRC"
    }
    puts [format "STATE_OK slot=%d bytes=%d crc32=%08X" $slot [expr {4*($words+24)}] $actual]
    if {$check eq "rom"} {
        if {$size % 4} {error "Expected a word-aligned image"}
        set live [crc_words 0x100C0000 [expr {$size / 4}]]
        if {$live != $expected_crc} {error [format "Live ROM CRC is %08X" $live]}
        puts [format "ROM_OK bytes=%d crc32=%08X" $size $live]
    }
}

# Ring entries have a length but no PS footer or stored digest. Read every
# payload twice in separate, idle sessions and compare the two reports.
proc ring_idle {} {
    lassign [mrd -force -value 0x40000200 4] magic abi caps build
    if {$magic != 0x5A474241 || $abi != 0x00030000 || $build != 0x55F4BAFC} {
        error "Snapshot ABI mismatch"
    }
    if {([lindex [mrd -force -value 0x400000C4 1] 0] & 0x21) ||
        ([lindex [mrd -force -value 0x400000F8 1] 0] & 4)} {
        error "Turn rewind off and wait for completion"
    }
    lassign [mrd -force -value 0x40000220 2] status faults
    if {($status & 0x18) || $faults} {error "Memory fault"}
}

proc inspect_ring {phase} {
    if {$phase ni {before after}} {error "Usage: xsdb verify_state.tcl ring before|after"}
    ring_idle
    for {set index 0} {$index < 64} {incr index} {
        set base [expr {0x15000000 + $index * 0x80000}]
        set address [expr {$base + 4}]
        set header [mrd -force -value $address 2]
        lassign $header words pc
        if {$phase eq "after" && ($words != 0x18346 || !$pc)} {
            error "Invalid entry at ring index $index"
        }
        # Never trust a possibly stale length to determine a read extent.
        set digest [crc_words [expr {$base + 8}] 99140]
        if {$header ne [mrd -force -value $address 2]} {error "Ring changed during read"}
        puts [format "RING index=%d words=%08X pc=%08X payload_crc32=%08X" $index $words $pc $digest]
    }
    ring_idle
    puts "RING_READ_OK phase=$phase entries=64 payload_words=99140"
}

connect
try {
    targets -set -filter {name =~ "APU"}
    if {[llength $argv] == 2 && [lindex $argv 0] eq "ring"} {
        inspect_ring [lindex $argv 1]
    } else {
        verify_state {*}$argv
    }
} finally {
    disconnect
}
