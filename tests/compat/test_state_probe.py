"""Exercise the XSDB read-only state verifier against synthetic, mutable DDR."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest
import zlib


PROBE = Path(__file__).resolve().with_name("verify_state.tcl")
# Read exactly like the APU, including unsigned words and partial final chunks.
MOCK = r"""
set fp [open state.bin rb]
set bytes [read $fp]
close $fp
proc connect {} {}
proc targets args {}
proc disconnect {} {}
proc mrd {args} {
    set a [lindex $args end-1]
    set n [lindex $args end]
    if {$a == 0x40000200 && $n == 4} {
        return [list 0x5A474241 0x30000 127 0x55F4BAFC]
    }
    if {$a == 0x400000C4} {return [expr {$::slot_address eq "active"}]}
    if {$a == 0x400000F8} {return 0}
    if {$a == 0x40000220} {return [list 0 [expr {$::slot_address eq "fault"}]]}
    if {$a >= 0x15000000 && $a < 0x17000000} {
        set index [expr {($a-0x15000000)/0x80000}]
        set offset [expr {($a-0x15000000)%0x80000}]
        if {$offset == 4 && $n == 2} {
            return [list [expr {$::slot_address eq "short" && $index == 63 ? 0 : 99142}] 0x80000C0]
        }
        if {$offset < 8 || $offset + 4*$n > 99142*4} {error "Ring read exceeds payload"}
        return [string repeat [binary format c $index] [expr {4*$n}]]
    }
    set base [expr {$a - $::slot_address}]
    if {$base < 0 || $base + 4*$n > [string length $::bytes]} {error "Out of bounds"}
    set chunk [string range $::bytes $base [expr {$base+4*$n-1}]]
    if {"-bin" in $args} {return $chunk}
    binary scan $chunk iu* values
    return $values
}
set script [lindex $argv 0]
set slot_address [lindex $argv 1]
if {[lindex $argv 2] eq "ring"} {
    set argv [lrange $argv 2 end]
} else {
    set argv [list [lindex $argv 2] FFFFFFFE 8192]
}
source $script
"""


@unittest.skipUnless(shutil.which("tclsh"), "requires tclsh")
class StateProbe(unittest.TestCase):
    def test_ring_bounds_and_idle_read(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            script = root / "mock.tcl"
            script.write_text(MOCK, encoding="utf-8")
            (root / "state.bin").write_bytes(b"")
            for mode, phase, expect in (("ok", "after", "RING_READ_OK"),
                                        ("short", "before", "RING_READ_OK"),
                                        ("short", "after", "Invalid entry at ring index 63"),
                                        ("active", "before", "Turn rewind off"),
                                        ("fault", "before", "Memory fault"),
                                        ("ok", "bad", "Usage:")):
                run = subprocess.run(["tclsh", str(script), str(PROBE), mode, "ring", phase],
                                     cwd=root, text=True, capture_output=True, timeout=15)
                self.assertEqual(run.returncode == 0, expect == "RING_READ_OK", run.stderr)
                self.assertIn(expect, run.stdout + run.stderr)
                if not run.returncode:
                    rows = run.stdout.splitlines()
                    self.assertEqual(len(rows), 65)
                    for i in range(64):
                        crc = zlib.crc32(bytes([i]) * (99140 * 4))
                        self.assertTrue(rows[i].startswith(f"RING index={i} "))
                        self.assertTrue(rows[i].endswith(f"payload_crc32={crc:08X}"))

    def test_live_crc_including_footer_and_last_chunk(self):
        data = bytearray(0x18346 * 4)
        struct.pack_into("<II", data, 0, 0, 0x18346)
        data.extend(struct.pack("<4I", 0x32535347, 0x55F4BAFC, 0xFFFFFFFE, 8192))
        data.extend(b"1"*64 + b"-00002000-P1")
        digest = zlib.crc32(data)
        data.extend(struct.pack("<I", digest))
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            script = root / "mock.tcl"
            script.write_text(MOCK, encoding="utf-8")
            for offset, expected in ((None, f"STATE_OK slot=3 bytes={len(data)} crc32={digest:08X}"),
                                     (4, "Invalid slot header"), (32768, "failed CRC"),
                                     (len(data)-21, "failed CRC"), (len(data)-88, "identity mismatch"),
                                     (len(data)-1, "failed CRC")):
                image = data.copy()
                if offset is not None:
                    image[offset] ^= 1
                (root / "state.bin").write_bytes(image)
                run = subprocess.run(["tclsh", str(script), str(PROBE), "0x14180000", "3"], cwd=root,
                                     text=True, capture_output=True, timeout=10)
                self.assertEqual(run.returncode == 0, offset is None, run.stderr)
                self.assertIn(expected, run.stdout + run.stderr)

            (root / "state.bin").write_bytes(data)
            for slot in ("checkpoint", "4", "7", "-1", "0x3", ""):
                run = subprocess.run(["tclsh", str(script), str(PROBE), "0x14380000", slot],
                                     cwd=root, text=True, capture_output=True, timeout=10)
                self.assertEqual(run.returncode == 0, slot == "checkpoint", run.stderr)
                self.assertIn("STATE_OK slot=7" if slot == "checkpoint" else "Usage:",
                              run.stdout + run.stderr)
