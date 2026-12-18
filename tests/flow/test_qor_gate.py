from __future__ import annotations

import sys
import hashlib
import shutil
import subprocess
import tempfile
import tomllib
import math
import unittest
from pathlib import Path

HELPER_DIR = Path(__file__).resolve().parents[2] / "scripts" / "flow"
sys.path.insert(0, str(HELPER_DIR))
import incremental_build_cache as gate_helper


class QorGateTests(unittest.TestCase):
    def setUp(self) -> None:
        self.policy = gate_helper.load_policy()

    def write_timing(
        self,
        path: Path,
        wns: float = 0.6,
        tns: float = 0.0,
        whs: float = 0.3,
        ths: float = 0.0,
    ) -> None:
        path.write_text(
            """| Design Timing Summary
 WNS(ns) TNS(ns) TNSFail TNSTotal WHS(ns) THS(ns) THSFail THSTotal WPWS(ns) TPWS(ns) PFail PTotal
  %(wns).3f %(tns).3f 0 10 %(whs).3f %(ths).3f 0 10 0.500 0.000 0 10
""" % {"wns": wns, "tns": tns, "whs": whs, "ths": ths},
            encoding="utf-8",
        )

    def write_pulse(self, path: Path, experiment: bool = False, extra_rows: list[str] | None = None) -> None:
        rows = ["Pulse Width Report"]
        if experiment:
            rows.append("Clock Name: evip_1080p60_serial")
            for suffix in self.policy["pulse_width"]["exception"]["expected_endpoint_suffixes"]:
                pin = "zynq_gba_system_i/hdmi_video_pipeline/inst/" + suffix
                rows.append(
                    f"Min Period n/a OSERDESE2/CLK n/a 1.667 1.347 -0.320 OLOGIC_X1Y1 {pin}"
                )
        rows.extend(extra_rows or [])
        path.write_text("\n".join(rows) + "\n", encoding="utf-8")

    def write_bus_skew(self, path: Path, endpoints: tuple[int, int, int] = (5, 5, 17), requirement: float = 5.5) -> None:
        specs = [
            ("u_audio_fifo/rd_gray_reg[0]", "u_audio_fifo/rd_gray_wsync1_reg[0]"),
            ("u_audio_fifo/wr_gray_reg[0]", "u_audio_fifo/wr_gray_rsync1_reg[0]"),
            ("u_audio_gain_cdc/src_gain_hold_reg[0]", "u_audio_gain_cdc/gain_meta_reg[0]"),
        ]
        rows = ["Bus Skew Report Summary", "2. Bus Skew Report Per Constraint"]
        for index, ((source, destination), endpoint_count) in enumerate(zip(specs, endpoints), start=1):
            rows.extend([
                f"Id: {index}",
                f"set_bus_skew -from [get_cells {source}] -to [get_cells {destination}] {requirement:.3f}",
                f"Requirement: {requirement:.3f}ns",
                f"Endpoints: {endpoint_count}",
            ])
            if endpoint_count:
                rows.append("Slack (MET) : 1.250ns (requirement - actual skew)")
            rows.append("")
        path.write_text("\n".join(rows) + "\n", encoding="utf-8")

    def write_utilization(self, path: Path, luts: int, bram: int) -> None:
        path.write_text(
            f"| Slice LUTs                 | {luts:,} | 0 | 0 | 53200 | 66.28 |\n"
            f"| Block RAM Tile              | {bram} | 0 | 0 | 140 | 93.57 |\n",
            encoding="utf-8",
        )

    def write_hold_audit(
        self,
        path: Path,
        *,
        cleanup_complete: int = 1,
        temporary: int = 12,
        applied: int = 12,
        snapshot_written: int = 1,
        snapshot_reloaded: int = 1,
        segmented: int = 0,
        remaining: int = 0,
        timed: int = 12,
        snapshot_sha256: str = "",
    ) -> None:
        path.write_text(
            "\n".join([
                "policy_version=2",
                f"cleanup_complete={cleanup_complete}",
                f"original_constraint_snapshot_written={snapshot_written}",
                f"original_constraint_snapshot_reloaded={snapshot_reloaded}",
                f"original_constraints_sha256={snapshot_sha256}",
                f"temporary_constraint_count={temporary}",
                f"applied_constraint_count={applied}",
                f"path_segmentation_count={segmented}",
                f"temporary_constraints_remaining={remaining}",
                f"cleanup_timed_path_count={timed}",
            ]) + "\n",
            encoding="utf-8",
        )

    def test_timing_gate_enforces_requested_margins_and_zero_tns_ths(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "timing.rpt"
            self.write_timing(report)
            self.assertTrue(gate_helper.gate(report, 0, 0, policy=self.policy)[0])
            for values in (
                {"wns": 0.499},
                {"whs": 0.199},
                {"tns": 0.001},
                {"ths": -0.001},
            ):
                self.write_timing(report, **values)
                self.assertFalse(gate_helper.gate(report, 0, 0, policy=self.policy)[0])
            self.write_timing(report)
            self.assertFalse(gate_helper.gate(report, 1, 0, policy=self.policy)[0])

    def test_pre_route_allows_timing_to_improve_later_but_still_checks_drc(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "timing.rpt"
            self.write_timing(report, wns=-5.6, whs=-0.1)
            self.assertTrue(gate_helper.gate(report, 0, 0, pre_route=True, policy=self.policy)[0])
            self.assertFalse(gate_helper.gate(report, 1, 0, pre_route=True, policy=self.policy)[0])

    def test_pulse_gate_requires_exact_eight_expected_endpoints_and_slack(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "pulse_width.rpt"
            self.write_pulse(report, experiment=True)
            self.assertTrue(gate_helper.pulse_gate(report, True, self.policy)[0])
            content = report.read_text()
            report.write_text(content + content.splitlines()[-1] + "\n")
            self.assertFalse(gate_helper.pulse_gate(report, True, self.policy)[0])
            self.write_pulse(
                report,
                experiment=True,
                extra_rows=["Min Period n/a OSERDESE2/CLK n/a 1.667 1.347 -0.319 OLOGIC_X1Y1 zynq_gba_system_i/hdmi_video_pipeline/inst/hdmi_tx/u_data3_serdes/serializer_master/CLK"],
            )
            self.assertFalse(gate_helper.pulse_gate(report, True, self.policy)[0])
            self.write_pulse(report, experiment=False, extra_rows=[
                "Min Period n/a OSERDESE2/CLK n/a 1.667 1.347 -0.320 OLOGIC_X1Y1 top/hdmi_tx/u_clock_serdes/serializer_master/CLK"
            ])
            self.assertFalse(gate_helper.pulse_gate(report, False, self.policy)[0])

    def test_bus_skew_gate_requires_expected_endpoint_coverage(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "bus_skew.rpt"
            self.write_bus_skew(report)
            passed, details = gate_helper.bus_skew_gate(report, self.policy)
            self.assertTrue(passed)
            self.assertEqual([check["endpoints"] for check in details["constraints"]], [5, 5, 17])
            self.assertEqual([check["requirement_ns"] for check in details["constraints"]], [5.5, 5.5, 5.5])
            self.write_bus_skew(report, endpoints=(0, 5, 17))
            self.assertFalse(gate_helper.bus_skew_gate(report, self.policy)[0])
            self.write_bus_skew(report, endpoints=(5, 5, 0))
            self.assertFalse(gate_helper.bus_skew_gate(report, self.policy)[0])
            self.write_bus_skew(report, requirement=3.5)
            self.assertFalse(gate_helper.bus_skew_gate(report, self.policy)[0])

    def test_unrelated_met_bus_skew_line_cannot_satisfy_audio_constraints(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "bus_skew.rpt"
            report.write_text(
                "Bus Skew Report Summary\n"
                "2. Bus Skew Report Per Constraint\n"
                "Id: 1\nset_bus_skew -from unrelated_a -to unrelated_b\n"
                "Requirement: 3.500ns\nEndpoints: 10\nSlack (MET) : 8.000ns\n",
                encoding="utf-8",
            )
            self.assertFalse(gate_helper.bus_skew_gate(report, self.policy)[0])

    def test_hold_resource_gate_limits_lut_delta_and_forbids_bram_growth(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            before = Path(directory) / "before.rpt"
            after = Path(directory) / "after.rpt"
            self.write_utilization(before, 35_000, 131)
            self.write_utilization(after, 38_500, 131)
            passed, metrics = gate_helper.hold_resource_gate(before, after, self.policy)
            self.assertTrue(passed)
            self.assertEqual(metrics["slice_lut_delta"], 3_500)
            self.write_utilization(after, 38_501, 131)
            self.assertFalse(gate_helper.hold_resource_gate(before, after, self.policy)[0])
            self.write_utilization(after, 35_100, 132)
            self.assertFalse(gate_helper.hold_resource_gate(before, after, self.policy)[0])

    def test_hold_cleanup_gate_requires_original_xdc_reload_and_no_temp_exception(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            audit = Path(directory) / "hold_audit.tsv"
            exceptions = Path(directory) / "valid_exceptions.xdc"
            snapshot = Path(directory) / "original_timing_constraints.xdc"
            snapshot_text = "# original constraints\ncreate_clock -period 10 [get_ports clk]\n"
            snapshot.write_text(snapshot_text, encoding="utf-8")
            snapshot_sha256 = hashlib.sha256(snapshot.read_bytes()).hexdigest()
            def write_audit(**kwargs) -> None:
                self.write_hold_audit(audit, snapshot_sha256=snapshot_sha256, **kwargs)

            write_audit()
            exceptions.write_text("set_false_path -from [get_clocks a] -to [get_clocks b]\n")
            self.assertTrue(gate_helper.hold_cleanup_gate(audit, exceptions, snapshot)[0])
            exceptions.write_text("set_min_delay 0.55 -from [get_pins reg/C] -to [get_pins dst/D]\n")
            self.assertFalse(gate_helper.hold_cleanup_gate(audit, exceptions, snapshot)[0])
            exceptions.write_text("# clean\n")
            write_audit(segmented=1)
            self.assertFalse(gate_helper.hold_cleanup_gate(audit, exceptions, snapshot)[0])
            write_audit(snapshot_reloaded=0)
            self.assertFalse(gate_helper.hold_cleanup_gate(audit, exceptions, snapshot)[0])
            write_audit(timed=11)
            self.assertFalse(gate_helper.hold_cleanup_gate(audit, exceptions, snapshot)[0])

    def test_design_resume_fingerprint_tracks_only_declared_netlist_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "src").mkdir()
            (root / "config").mkdir()
            (root / "src/video.sv").write_text("module video; endmodule\n", encoding="utf-8")
            (root / "config/gate-only.toml").write_text("wns=0.5\n", encoding="utf-8")
            manifest = root / "config/hardware_resume.json"
            manifest.write_text(
                '{"schema_version":1,"recipe_revision":1,"part":"xc7z020clg400-1",'
                '"board_part":"digilentinc.com:zybo-z7-20:part0:1.2","top":"video_top",'
                '"files":[],"source_roots":["src"]}\n',
                encoding="utf-8",
            )
            first, count = gate_helper.hardware_design_fingerprint(root, manifest, "2025.2.1")
            self.assertEqual(count, 1)
            (root / "config/gate-only.toml").write_text("wns=0.7\n", encoding="utf-8")
            same_design, _ = gate_helper.hardware_design_fingerprint(root, manifest, "2025.2.1")
            self.assertEqual(first, same_design)
            (root / "src/video.sv").write_text("module video; wire changed; endmodule\n", encoding="utf-8")
            changed_design, _ = gate_helper.hardware_design_fingerprint(root, manifest, "2025.2.1")
            self.assertNotEqual(first, changed_design)

    def test_resume_marker_requires_matching_design_and_checkpoint(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "rtl").mkdir()
            (root / "cfg").mkdir()
            (root / "rtl/design.sv").write_text("module design; endmodule\n", encoding="utf-8")
            gate_file = root / "cfg/gate-only.toml"
            gate_file.write_text("wns=0.5\n", encoding="utf-8")
            manifest = root / "cfg/resume.json"
            manifest.write_text(
                '{"schema_version":1,"recipe_revision":1,"part":"xc7z020clg400-1",'
                '"board_part":"board","top":"top","files":[],"source_roots":["rtl"]}\n',
                encoding="utf-8",
            )
            checkpoint = root / "build/design.dcp"
            checkpoint.parent.mkdir()
            checkpoint.write_bytes(b"valid checkpoint")
            state = root / "build/resume.json"
            gate_helper.record_hardware_resume_state(
                root, manifest, state, "2025.2.1", "synth", checkpoint
            )
            self.assertTrue(gate_helper.hardware_resume_matches(
                root, manifest, state, "2025.2.1", "synth", checkpoint
            )[0])
            gate_file.write_text("wns=0.7\n", encoding="utf-8")
            self.assertTrue(gate_helper.hardware_resume_matches(
                root, manifest, state, "2025.2.1", "synth", checkpoint
            )[0])
            checkpoint.write_bytes(b"changed checkpoint")
            self.assertFalse(gate_helper.hardware_resume_matches(
                root, manifest, state, "2025.2.1", "synth", checkpoint
            )[0])
            checkpoint.write_bytes(b"valid checkpoint")
            (root / "rtl/design.sv").write_text("module design; wire changed; endmodule\n", encoding="utf-8")
            self.assertFalse(gate_helper.hardware_resume_matches(
                root, manifest, state, "2025.2.1", "synth", checkpoint
            )[0])

    def test_hardware_stage_tracks_qor_policy_hook_and_reports(self) -> None:
        root = Path(__file__).resolve().parents[2]
        with (root / "fpga-project.toml").open("rb") as stream:
            project = tomllib.load(stream)
        adapter = project["adapters"]["hardware"]
        self.assertIn("scripts/flow/qor_policy.toml", adapter["inputs"])
        self.assertIn("scripts/vivado/hold_margin.tcl", adapter["inputs"])
        self.assertIn("scripts/vivado/profile_timing_scenarios.tcl", adapter["inputs"])
        self.assertIn("build/fpga-flow/vivado/hardware/reports/post-route/hold_audit.tsv", adapter["outputs"])
        self.assertIn("build/fpga-flow/vivado/hardware/reports/qor_gate_details.json", adapter["outputs"])
        self.assertTrue(any("profile-scenarios" in output for output in adapter["outputs"]))

    def test_gate_only_failure_resumes_from_postroute_checkpoint(self) -> None:
        root = Path(__file__).resolve().parents[2]
        build_tcl = (root / "scripts/vivado/build_bitstream.tcl").read_text(encoding="utf-8")
        self.assertNotIn("reset_target all $bd", build_tcl)
        self.assertIn("generate_target all $bd", build_tcl)
        self.assertIn("qor_policy_file script_dir build_script_file", build_tcl)
        self.assertIn("Matching routed checkpoint found; resume hold/signoff without synthesis, place, or route", build_tcl)
        self.assertIn("Resume hold-margin signoff from the matching routed checkpoint; skip synthesis, place, and route", build_tcl)
        self.assertIn("run_impl_candidate", build_tcl)
        self.assertIn("set resume_postroute 1", build_tcl)
        self.assertIn("set_property NEEDS_REFRESH false $run", build_tcl)
        self.assertIn("set experiment_1080p60 0", build_tcl)
        self.assertIn("design-resume-check", build_tcl)
        self.assertIn("design-resume-record", build_tcl)
        self.assertIn("resume_checkpoint_matches", build_tcl)
        self.assertIn("No matching synthesis checkpoint; reset synthesis and implementation", build_tcl)
        self.assertIn("Synthesis checkpoint matches; reset implementation for the changed or unrecorded route result", build_tcl)
        self.assertLess(build_tcl.index("set synth_resume_ok [resume_checkpoint_matches"), build_tcl.index("update_ip_catalog"))
        self.assertIn("build/fpga-flow/state/hardware_design_resume.json", (root / "fpga-project.toml").read_text(encoding="utf-8"))

    def test_timing_restore_avoids_reapplying_routed_physical_properties(self) -> None:
        for name in ("hold_margin.tcl", "profile_timing_scenarios.tcl"):
            script = (HELPER_DIR.parent / "vivado" / name).read_text(encoding="utf-8")
            self.assertIn("write_xdc -force -type timing -file $original", script)
            self.assertIn("reset_timing", script)
            self.assertIn("read_xdc -no_add", script)
        hook = (HELPER_DIR.parent / "vivado" / "hold_margin.tcl").read_text(encoding="utf-8")
        self.assertLess(hook.index("final_route_status.rpt"), hook.index("write_checkpoint -force"))

    @unittest.skipUnless(shutil.which("tclsh"), "tclsh is unavailable")
    def test_lut6_refinement_is_bounded_and_rolls_back_unsafe_routes(self) -> None:
        hook = HELPER_DIR.parent / "vivado" / "hold_margin.tcl"
        tcl = r"""
source [lindex $argv 0]
proc log_step {msg} {}
proc get_timing_paths {args} {return [lrepeat $::endpoints endpoint]}
proc qor_global_slack {type} {
    if {$type eq "-setup"} {return [expr {$::changed ? $::after : $::before}]}
    return [expr {$::changed ? $::hold : 0.206}]
}
proc qor_route_lut6_inputs {paths} {
    set ::changed 1
    if {$::fault eq "error"} {error "route failure"}
    return 3
}
proc close_design {} {incr ::rollback}
proc open_checkpoint {checkpoint} {set ::changed 0}
proc report_route_status {opt path} {
    set f [open $path w]
    puts $f "# of routable nets..... :  69 :"
    puts $f "# of fully routed nets. :  [expr {$::fault eq {partial} ? 68 : 69}] :"
    puts $f "# of nets with routing errors. :  [expr {$::fault eq {bad}}] :"
    close $f
}
foreach {before endpoints after hold fault} {
    0.500 0 0.550 0.206 ok
    0.488 9 0.550 0.206 ok
    0.488 4 0.502 0.206 ok
    0.488 4 0.499 0.206 ok
    0.488 4 0.510 0.199 ok
    0.488 4 0.510 0.206 partial
    0.488 4 0.510 0.206 bad
    0.488 4 0.510 0.206 error
} {
    set changed 0
    set rollback 0
    set audit [qor_refine_setup initial.dcp . {setup_wns_min_ns 0.500 hold_whs_min_ns 0.200}]
    puts [list $changed $rollback [dict get $audit setup_lut6_count]]
}
"""
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / "check.tcl"
            script.write_text(tcl, encoding="utf-8")
            result = subprocess.run(["tclsh", str(script), str(hook)], cwd=directory,
                                    text=True, capture_output=True, check=True)
        self.assertEqual(result.stdout.splitlines(), ["0 0 0", "0 0 0", "1 0 3"] + ["0 1 0"] * 5)

    @unittest.skipUnless(shutil.which("tclsh"), "tclsh is unavailable")
    def test_hold_audit_reuse_requires_matching_checkpoint_and_inputs(self) -> None:
        hook = Path(__file__).resolve().parents[2] / "scripts" / "vivado" / "hold_margin.tcl"
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            audit = root / "hold_audit.tsv"
            checkpoint = root / "design.dcp"
            policy = root / "qor_policy.toml"
            build_script = root / "build.tcl"
            snapshot = root / "original_timing_constraints.xdc"
            checkpoint.write_bytes(b"checkpoint")
            policy.write_text("policy=1\\n", encoding="utf-8")
            build_script.write_text("build=1\\n", encoding="utf-8")
            snapshot.write_text("create_clock -period 10 [get_ports clk]\\n", encoding="utf-8")
            tcl = f'''
source {{{hook}}}
set policy [dict create policy_version 2]
set values [dict create \\
    policy_version 2 \\
    policy_sha256 [qor_file_sha256 {{{policy}}}] \\
    hold_hook_sha256 [qor_file_sha256 {{{hook}}}] \\
    build_script_sha256 [qor_file_sha256 {{{build_script}}}] \\
    checkpoint_sha256 [qor_file_sha256 {{{checkpoint}}}] \\
    original_constraints_sha256 [qor_file_sha256 {{{snapshot}}}] \\
    original_constraint_snapshot_written 1 \\
    original_constraint_snapshot_reloaded 1 \\
    cleanup_complete 1 \\
    path_segmentation_count 0 \\
    temporary_constraints_remaining 0]
qor_write_audit {{{audit}}} $values
puts [qor_hold_audit_matches_current {{{audit}}} {{{checkpoint}}} {{{policy}}} {{{hook}}} {{{build_script}}} $policy]
'''
            result = subprocess.run(
                ["tclsh"],
                input=tcl,
                text=True,
                capture_output=True,
                check=True,
            )
            self.assertEqual(result.stdout.strip(), "1")
            build_script.write_text("build=2\\n", encoding="utf-8")
            check_tcl = f'''
source {{{hook}}}
set policy [dict create policy_version 2]
puts [qor_hold_audit_matches_current {{{audit}}} {{{checkpoint}}} {{{policy}}} {{{hook}}} {{{build_script}}} $policy]
'''
            result = subprocess.run(
                ["tclsh"],
                input=check_tcl,
                text=True,
                capture_output=True,
                check=True,
            )
            self.assertEqual(result.stdout.splitlines()[-1], "0")

    @unittest.skipUnless(shutil.which("tclsh"), "tclsh is unavailable")
    def test_tcl_hold_target_is_derived_from_measured_path(self) -> None:
        hook = Path(__file__).resolve().parents[2] / "scripts" / "vivado" / "hold_margin.tcl"
        hook_text = hook.read_text(encoding="utf-8")
        self.assertIn("get_property IS_CLOCK $from_objects", hook_text)
        self.assertIn("get_property IS_CLOCK $to_objects", hook_text)
        self.assertIn("get_pins -quiet $from_pin", hook_text)
        self.assertNotIn("get_property IS_CLOCK [lindex $from_pin 0]", hook_text)
        self.assertNotIn("get_property IS_CLOCK [lindex $from_pin 0]", hook_text)
        tcl = (
            f'source {{{hook}}}\n'
            "puts [qor_min_delay_target 0.366 0.008 0.200 0.025]\n"
            "puts [qor_min_delay_target 0.366 0.150 0.200 0.025]\n"
        )
        result = subprocess.run(
            [shutil.which("tclsh")],
            input=tcl,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertEqual(result.stdout.splitlines(), ["0.583000", "0.441000"])

    def write_drc(self, path: Path, timing1: list[str] | None = None, reqp: list[str] | None = None,
                  extra_critical: str | None = None) -> None:
        rows = ["DRC Report", "Summary"]
        for index, clock in enumerate(timing1 or [], 1):
            rows.extend([
                f"TIMING-1#{index} Critical Warning",
                f"Invalid clock waveform for clock {clock} specified at a BUFR output.",
                "Related violations: <none>",
                "",
            ])
        if extra_critical:
            rows.extend(["TIMING-2#1 Critical Warning", extra_critical, "Related violations: <none>", ""])
        outputs = reqp if reqp is not None else self.policy["drc"]["expected_reqp_1577_outputs"]
        for index, output in enumerate(outputs, 1):
            rows.extend([
                f"REQP-1577#{index} Warning",
                f"Clock output buffering. The signal raw on the zynq_gba_system_i/hdmi_video_pipeline/inst/video_output/clocks/{output} pin of zynq_gba_system_i/hdmi_video_pipeline/inst/video_output/clocks/serializer_mmcm does not drive the same kind of BUFFER load.",
                "Related violations: <none>",
                "",
            ])
        path.write_text("\n".join(rows), encoding="utf-8")

    def write_methodology(
        self,
        path: Path,
        nonzero: dict[str, int] | None = None,
        timing1_clocks: list[str] | None = None,
    ) -> None:
        values = dict(nonzero or {})
        timing1_clocks = timing1_clocks or []
        if timing1_clocks:
            values["TIMING-1"] = len(timing1_clocks)
        rules = set(self.policy["methodology"]["combined_zero_warning_rules"])
        rules.update(self.policy["methodology"]["profile_zero_warning_rules"])
        rules.update(self.policy["methodology"]["combined_expected_warning_counts"])
        rules.update(self.policy["methodology"]["profile_expected_warning_counts"])
        rules.update(values)
        rows = ["Methodology Report", "Rule  Severity  Description  Checks"]
        for rule in sorted(rules):
            severity = "Critical Warning" if rule == "TIMING-1" else "Warning"
            rows.append(f"| {rule} | {severity} | timing rule | {values.get(rule, 0)} |")
        for index, clock in enumerate(timing1_clocks, 1):
            rows.extend([
                f"TIMING-1#{index} Critical Warning",
                f"Invalid clock waveform for clock {clock} specified at a BUFR output.",
                "Related violations: <none>",
                "",
            ])
        path.write_text("\n".join(rows) + "\n", encoding="utf-8")

    def write_cdc(self, path: Path, cdc6: int = 10, cdc10: int = 0, cdc12: int = 0,
                  pixel: str = "") -> None:
        rows = [
            "CDC Report",
            f"CDC-6   Warning  {cdc6}  Multi-bit synchronized with ASYNC_REG property",
            f"CDC-10  Critical  {cdc10}  Combinational logic detected before a synchronizer",
            f"CDC-12  Critical  {cdc12}  Multi-clock fan-in to synchronizer",
            "CDC-3   Info       4  1-bit synchronized with ASYNC_REG property",
        ]
        for index in range(cdc6 // 2):
            source = pixel or "evip_" + ("480", "sd", "720", "1080p30", "1080p60")[index] + "_pixel"
            rows.extend([f"Source Clock: {source}", "Destination Clock: clk_fpga_1"])
            rows.append(
                f"  {index + 1} CDC-6 Warning Multi-bit synchronized with ASYNC_REG property 2 "
                "Max Delay Datapath Only top/u_audio_fifo/rd_gray_reg[4:0]/C "
                "top/u_audio_fifo/rd_gray_wsync1_reg[4:0]/D"
            )
            rows.extend(["Source Clock: clk_fpga_1", f"Destination Clock: {source}"])
            rows.append(
                f"  {index + 1} CDC-6 Warning Multi-bit synchronized with ASYNC_REG property 2 "
                "Max Delay Datapath Only top/u_audio_fifo/wr_gray_reg[4:0]/C "
                "top/u_audio_fifo/wr_gray_rsync1_reg[4:0]/D"
            )
        path.write_text("\n".join(rows) + "\n", encoding="utf-8")

    def write_profile_scenarios(self, directory: Path) -> None:
        for profile in self.policy["profiles"]:
            mode = directory / profile["name"]
            mode.mkdir(parents=True)
            timing = mode / "timing_summary.rpt"
            self.write_timing(timing)
            config_values = {
                "profile_id": profile["id"],
                "profile_name": profile["name"],
                "clock_prefix": profile["clock_prefix"],
                "ref_pin": profile["ref_pin"],
                "ref_clock": profile["ref_clock"],
                "ref_period_ns": profile["ref_period_ns"],
                "case_value": profile["case_value"],
                "clkout0_divide_f": profile["clkout0_divide_f"],
                "clkout1_divide": profile["clkout1_divide"],
                "clkout2_divide": profile["clkout2_divide"],
                "clkout3_divide": profile["clkout3_divide"],
            }
            (mode / "profile_config.tsv").write_text(
                "\n".join(f"{key}={value}" for key, value in config_values.items()) + "\n",
                encoding="utf-8",
            )
            period = float(profile["ref_period_ns"])
            clock_dividers = {
                "serial": float(profile["clkout0_divide_f"]),
                "serdes": float(profile["clkout1_divide"]),
                "pixel": float(profile["clkout2_divide"]),
                "monitor": float(profile["clkout3_divide"]),
            }
            clock_names = {suffix: f"auto_{profile['id']}_{suffix}" for suffix in clock_dividers}
            (mode / "profile_clock_map.tsv").write_text(
                "\n".join(
                    [f"{suffix}_clock_name={clock_names[suffix]}" for suffix in clock_dividers]
                    + [f"{suffix}_period_ns={period * divider / 54:.6f}" for suffix, divider in clock_dividers.items()]
                ) + "\n",
                encoding="utf-8",
            )
            (mode / "profile_timing_metrics.tsv").write_text(
                "setup_wns_ns=0.600\nsetup_tns_ns=0.000\nsetup_fail_count=0\n"
                "hold_whs_ns=0.300\nhold_ths_ns=0.000\nhold_fail_count=0\n"
                "setup_path_count=10\nhold_path_count=10\n"
                "serializer_data_setup_wns_ns=0.600\nserializer_data_hold_whs_ns=0.300\n"
                "serializer_data_setup_path_count=30\nserializer_data_hold_path_count=30\n"
                "serializer_data_ignored_setup_count=0\nserializer_data_ignored_hold_count=0\n"
                "gain_bundle_path_count=17\ngain_bundle_wns_ns=2.000\n"
                "gain_bundle_requirement_ns=12.000\ngain_bundle_ignored_count=0\n",
                encoding="utf-8",
            )
            data_endpoints = [
                f"top/hdmi_tx/u_data{lane}_serdes/serializer_master/D{bit}"
                for lane in range(3)
                for bit in range(1, 9)
            ]
            data_endpoints.extend(
                f"top/hdmi_tx/u_data{lane}_serdes/serializer_slave/D{bit}"
                for lane in range(3)
                for bit in (3, 4)
            )
            path_rows = ["kind\tendpoint\tslack_ns"]
            path_rows.extend(f"setup\t{endpoint}\t0.600" for endpoint in data_endpoints)
            path_rows.extend(f"hold\t{endpoint}\t0.300" for endpoint in data_endpoints)
            (mode / "serializer_data_paths.tsv").write_text("\n".join(path_rows) + "\n", encoding="utf-8")
            self.write_drc(mode / "drc.rpt", timing1=[])
            self.write_methodology(
                mode / "methodology.rpt",
                dict(self.policy["methodology"]["profile_expected_warning_counts"]),
            )
            self.write_cdc(mode / "cdc.rpt", cdc6=2, pixel=clock_names["pixel"])
            self.write_bus_skew(mode / "bus_skew.rpt")
            (mode / "clocks.rpt").write_text(
                "\n".join(
                    f"{clock_names[suffix]} {period * divider / 54:.3f} {{0.000 1.000}} P,G,A {{source}}"
                    for suffix, divider in clock_dividers.items()
                ) + "\n", encoding="utf-8",
            )
            (mode / "clock_interaction.rpt").write_text(
                f"Clock Interaction\n{clock_names['pixel']} {clock_names['serdes']} "
                "rise - rise  1.23  0.00  0  38  6.73  Clean  Timed\n",
                encoding="utf-8",
            )

    def test_drc_gate_checks_only_drc_and_reqp_warnings(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "drc.rpt"
            self.write_drc(report)
            passed, details = gate_helper.drc_report_gate(report, 0, 0, self.policy)
            self.assertTrue(passed)
            self.assertEqual(details["timing1_clocks"], [])
            self.assertEqual(
                set(details["reqp_1577_outputs"]),
                set(self.policy["drc"]["expected_reqp_1577_outputs"]),
            )
            self.write_drc(report, timing1=["evip_480_serdes"])
            self.assertFalse(gate_helper.drc_report_gate(report, 0, 1, self.policy)[0])
            self.write_drc(report, extra_critical="Unexpected critical warning")
            self.assertFalse(gate_helper.drc_report_gate(report, 0, 1, self.policy)[0])
            self.write_drc(report, reqp=["serializer_mmcm/CLKOUT2"])
            self.assertFalse(gate_helper.drc_report_gate(report, 0, 0, self.policy)[0])

    def test_methodology_and_cdc_gates_check_rule_instances(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            methodology = Path(directory) / "methodology.rpt"
            cdc = Path(directory) / "cdc.rpt"
            timing1_clocks = list(self.policy["methodology"]["expected_dynamic_timing1_clocks"])
            expected_counts = dict(self.policy["methodology"]["combined_expected_warning_counts"])
            self.write_methodology(
                methodology, {**expected_counts, "TIMING-1": len(timing1_clocks)}, timing1_clocks
            )
            self.assertTrue(gate_helper.methodology_gate(
                methodology,
                self.policy["methodology"]["combined_zero_warning_rules"],
                expected_counts,
                timing1_clocks,
            )[0])
            self.write_methodology(
                methodology,
                {**expected_counts, "TIMING-1": len(timing1_clocks), "TIMING-28": 1},
                timing1_clocks,
            )
            self.assertFalse(gate_helper.methodology_gate(
                methodology,
                self.policy["methodology"]["combined_zero_warning_rules"],
                expected_counts,
                timing1_clocks,
            )[0])
            self.write_methodology(
                methodology,
                {**expected_counts, "TIMING-9": 2, "TIMING-1": len(timing1_clocks)},
                timing1_clocks,
            )
            self.assertFalse(gate_helper.methodology_gate(
                methodology,
                self.policy["methodology"]["combined_zero_warning_rules"],
                expected_counts,
                timing1_clocks,
            )[0])
            self.write_methodology(
                methodology, {**expected_counts, "TIMING-1": 3}, timing1_clocks[:-1]
            )
            self.assertFalse(gate_helper.methodology_gate(
                methodology,
                self.policy["methodology"]["combined_zero_warning_rules"],
                expected_counts,
                timing1_clocks,
            )[0])
            self.write_cdc(cdc)
            self.assertTrue(gate_helper.combined_cdc_gate(cdc, self.policy)[0])
            cdc.write_text(cdc.read_text().replace("evip_sd_pixel", "evip_480_pixel"))
            self.assertFalse(gate_helper.combined_cdc_gate(cdc, self.policy)[0])
            self.write_cdc(cdc)
            original = cdc.read_text()
            for bad in (original + "CDC-4 Critical 1 Multi-bit unknown CDC circuitry\n",
                        original.replace("property 2 ", "property 1 ", 1),
                        original.replace("Max Delay Datapath Only", "False Path", 1)):
                cdc.write_text(bad)
                self.assertFalse(gate_helper.combined_cdc_gate(cdc, self.policy)[0])
            self.write_cdc(cdc, cdc6=6, cdc10=0, cdc12=0)
            self.assertFalse(gate_helper.combined_cdc_gate(cdc, self.policy)[0])
            self.write_cdc(cdc, cdc10=1)
            self.assertFalse(gate_helper.combined_cdc_gate(cdc, self.policy)[0])

    def test_static_profile_reports_are_all_required_and_independently_gated(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            reports = Path(directory) / "profile-scenarios"
            reports.mkdir()
            self.write_profile_scenarios(reports)
            self.assertTrue(gate_helper._profile_scenarios_gate(reports, self.policy)[0])
            (reports / "1080p60" / "cdc.rpt").write_text(
                "CDC Report\n"
                "CDC-4  Critical 2 Multi-bit unknown CDC circuitry\n"
                "CDC-10  Critical 0 none\nCDC-12  Critical 1 fan-in\n"
                "1 CDC-4 Critical Multi-bit unknown CDC circuitry 0 Max Delay Datapath Only "
                "top/u_audio_fifo/rd_gray_reg[4:0]/C top/u_audio_fifo/rd_gray_wsync1_reg[4:0]/D\n"
                "1 CDC-4 Critical Multi-bit unknown CDC circuitry 0 Max Delay Datapath Only "
                "top/u_audio_fifo/wr_gray_reg[4:0]/C top/u_audio_fifo/wr_gray_rsync1_reg[4:0]/D\n"
            )
            self.assertFalse(gate_helper._profile_scenarios_gate(reports, self.policy)[0])

    def test_partial_false_path_requires_complete_serializer_data_coverage(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            reports = Path(directory)
            self.write_profile_scenarios(reports)
            interaction = reports / "1080p60" / "clock_interaction.rpt"
            original = interaction.read_text(encoding="utf-8")
            self.assertIn("Clean  Timed", original)
            interaction.write_text(original.replace("Clean  Timed", "Clean  Partial False Path"), encoding="utf-8")
            self.assertTrue(gate_helper._profile_scenarios_gate(reports, self.policy)[0])

        with tempfile.TemporaryDirectory() as directory:
            reports = Path(directory)
            self.write_profile_scenarios(reports)
            paths = reports / "1080p60" / "serializer_data_paths.tsv"
            rows = paths.read_text(encoding="utf-8").splitlines()
            del rows[next(index for index, row in enumerate(rows) if row.startswith("setup\t"))]
            paths.write_text("\n".join(rows) + "\n", encoding="utf-8")
            self.assertFalse(gate_helper._profile_scenarios_gate(reports, self.policy)[0])

        with tempfile.TemporaryDirectory() as directory:
            reports = Path(directory)
            self.write_profile_scenarios(reports)
            metrics = reports / "1080p60" / "profile_timing_metrics.tsv"
            text = metrics.read_text(encoding="utf-8")
            metrics.write_text(
                text.replace(
                    "serializer_data_ignored_setup_count=0",
                    "serializer_data_ignored_setup_count=1",
                ),
                encoding="utf-8",
            )
            self.assertFalse(gate_helper._profile_scenarios_gate(reports, self.policy)[0])

        with tempfile.TemporaryDirectory() as directory:
            reports = Path(directory)
            self.write_profile_scenarios(reports)
            metrics = reports / "1080p60" / "profile_timing_metrics.tsv"
            text = metrics.read_text(encoding="utf-8")
            metrics.write_text(
                text.replace("gain_bundle_path_count=17", "gain_bundle_path_count=16"),
                encoding="utf-8",
            )
            self.assertFalse(gate_helper._profile_scenarios_gate(reports, self.policy)[0])

    def test_profile_manifest_matches_the_vendored_drp_table_and_xdc(self) -> None:
        root = Path(__file__).resolve().parents[2]
        package = root / "ip-repo/embedded-video-ip/ip_repo/ArthurPanFPGA/embedded_video_ip/src"
        rtl = package / "hdmi_clock_profile_mux.sv"
        xdc = root / "ip-repo/embedded-video-ip/ip_repo/ArthurPanFPGA/embedded_video_ip/src/embedded_video_ip_clocks.xdc"
        self.assertTrue(rtl.is_file())
        self.assertTrue(xdc.is_file())
        rtl_text = " ".join(rtl.read_text(encoding="utf-8").split())
        xdc_text = xdc.read_text(encoding="utf-8")
        expected_dividers = {
            0: [8, 40, 40, 5],
            1: [2, 10, 10, 5],
            2: [2, 10, 10, 5],
            3: [1, 5, 5, 5],
        }
        for profile in self.policy["profiles"]:
            self.assertEqual(
                [int(profile["clkout0_divide_f"]), profile["clkout1_divide"],
                 profile["clkout2_divide"], profile["clkout3_divide"]],
                expected_dividers[int(profile["id"])],
            )
            prefix = profile["clock_prefix"]
            actual_dividers = {
                "serial": int(profile["clkout0_divide_f"]),
                "serdes": profile["clkout1_divide"],
                "pixel": profile["clkout2_divide"],
                "monitor": profile["clkout3_divide"],
            }
            pll_divide = 59 if profile["id"] == 0 else 80
            self.assertAlmostEqual(profile["ref_period_ns"], 20 * pll_divide / 22)
            default_dividers = {"serial": 8, "serdes": 40, "pixel": 40, "monitor": 5}
            for suffix, divider in actual_dividers.items():
                numerator = default_dividers[suffix]
                divisor = math.gcd(numerator, int(divider))
                multiply_by = numerator // divisor
                divide_by = int(divider) // divisor
                self.assertRegex(
                    xdc_text,
                    rf"create_generated_clock -name {prefix}_{suffix} .*?-multiply_by {multiply_by} -divide_by {divide_by} ",
                )
        self.assertIn(".CLKFBOUT_MULT_F(54.0)", rtl_text)
        self.assertIn(".CLKOUT0_DIVIDE(80), .CLKOUT1_DIVIDE(59), .CLKOUT2_DIVIDE(55)", rtl_text)
        self.assertIn("(output_id == 2'd0) ? 8 : (output_id == 2'd3) ? 5 : 40", rtl_text)
        self.assertIn("(output_id == 2'd0) ? 2 : (output_id == 2'd3) ? 5 : 10", rtl_text)
        self.assertIn("(output_id == 2'd0) ? 1 : 5", rtl_text)


if __name__ == "__main__":
    unittest.main()
