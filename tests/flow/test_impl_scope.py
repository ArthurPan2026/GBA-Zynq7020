"""Run the production Tcl decision points in tclsh with no Vivado or board."""
from pathlib import Path
import shutil
import subprocess
import unittest
import tempfile


SCRIPT = (Path(__file__).resolve().parents[2] / "scripts/vivado/build_bitstream.tcl").read_text()
PROC = SCRIPT[SCRIPT.index("proc launch_impl_and_gate "):SCRIPT.index("# Stage 1 — Open")]
OPTIONS = SCRIPT[SCRIPT.index("set routed_only 0"):SCRIPT.index("file mkdir $out_root")]
GUARD = SCRIPT[SCRIPT.index("if {$routed_only && !$routed_resume_ok}"):SCRIPT.index("set incremental_dcp {}")]
RETAIN = SCRIPT[SCRIPT.index("set incremental_dcp {}"):SCRIPT.index("if {$synth_resume_ok} {", SCRIPT.index("set incremental_dcp {}"))]


@unittest.skipUnless(shutil.which("tclsh"), "requires tclsh")
class ScopeTests(unittest.TestCase):
    def tcl(self, body):
        code = """
proc get_runs args {return impl_1}
proc log_step args {}
proc set_property args {}
proc reset_property args {}
proc reset_run args {incr ::resets}
proc run_impl_candidate args {
    incr ::attempts
    if {$::fault ne ""} {error $::fault}
    return routed.dcp
}
unset -nocomplain ::env(ZYNQ_GBA_INCREMENTAL_DCP)
set ::resets 0
set ::attempts 0
set ::incremental_dcp reference.dcp
""" + PROC + "\n" + body
        result = subprocess.run(["tclsh"], input=code, capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip().splitlines()[-1]

    def test_one_candidate_only(self):
        for mode in [0, 1]:
            for fault in ["", "QoR failure", "bad Tcl", "missing report"]:
                with self.subTest(mode=mode, fault=fault):
                    outcome = self.tcl("set fault {" + fault + "}\n" +
                        "set rc [catch {launch_impl_and_gate . python cache " + str(mode) +
                        '} message]\nputs "$rc $attempts $resets $message"')
                    self.assertEqual(outcome, f"{int(bool(fault))} 1 0 {fault or 'routed.dcp'}")

    def test_reference_is_retained_before_reset_or_stops(self):
        self.assertLess(SCRIPT.index(RETAIN), SCRIPT.index("reset_run impl_1"))
        with tempfile.TemporaryDirectory() as directory:
            reference = Path(directory) / "impl_1" / "ref.dcp"
            reference.parent.mkdir()
            setup = (f"set out_root {{{Path(directory).as_posix()}}}\n"
                     f"set ::env(ZYNQ_GBA_INCREMENTAL_DCP) {{{reference.as_posix()}}}\n"
                     "set routed_resume_ok 0\n")
            self.assertEqual(self.tcl(setup + "puts [catch {\n" + RETAIN + "\n}]"), "1")
            reference.write_bytes(b"reference")
            retained = Path(self.tcl(setup + RETAIN + "\nputs $incremental_dcp"))
            self.assertNotEqual(retained, reference)
            self.assertEqual(retained.read_bytes(), reference.read_bytes())

    def test_routed_only_guard(self):
        for flag, match, expected in [("1", 0, 1), ("1", 1, 0), ("0", 0, 0), ("bad", 1, 1)]:
            self.assertEqual(self.tcl(f"set ::env(ZYNQ_GBA_ROUTED_ONLY) {flag}\n"
                                      f"set routed_resume_ok {match}\n"
                                      "set project_copy_mode 0\nputs [catch {\n" + OPTIONS + GUARD + "\n}]"), str(expected))
        self.assertEqual(self.tcl("set ::env(ZYNQ_GBA_ROUTED_ONLY) 1\nset project_copy_mode 1\n"
                                  "puts [catch {\n" + OPTIONS + "\n}]"), "1")
        self.assertIn('if {$routed_only} {error "GBA_ROUTED_ONLY_MISS: synthesis', SCRIPT)
