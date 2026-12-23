from __future__ import annotations

from dataclasses import replace
from contextlib import redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import threading
import time
import tomllib
import unittest
from unittest.mock import patch

from scripts.flow import fpga_flow_artifacts as backend
from scripts.flow import run_rtl_manifest as rtl
from scripts.flow.rtl_manifest import RTLBench


ROOT = Path(__file__).resolve().parents[2]


class ProjectProfileTests(unittest.TestCase):
    def test_workspace_returns_to_menu_between_video_mode_suites(self) -> None:
        workspace = tomllib.loads((ROOT / "fpga-workspace.toml").read_text(encoding="utf-8"))
        nodes = {node["name"]: node for node in workspace["nodes"]}
        for mode, return_node in (
            ("video_mode_480p60", "gameplay_return_480p60"),
            ("video_mode_720p60", "gameplay_return_720p60"),
            ("video_mode_1080p30", "gameplay_return_1080p30"),
            ("video_mode_1080p60", "gameplay_return_1080p60"),
        ):
            self.assertEqual(nodes[return_node]["needs"], [mode])
        self.assertEqual(nodes["video_mode_720p60"]["needs"], ["gameplay_return_480p60"])
        self.assertEqual(nodes["video_mode_1080p30"]["needs"], ["gameplay_return_720p60"])
        self.assertEqual(nodes["video_mode_1080p60"]["needs"], ["gameplay_return_1080p30"])
        self.assertEqual(nodes["board_runtime"]["needs"], ["gameplay_return_1080p60"])

    def test_project_descriptor_pins_embedded_video_ip_package(self) -> None:
        with (ROOT / "fpga-project.toml").open("rb") as stream:
            project = tomllib.load(stream)
        consumer = (ROOT / "scripts/vivado/embedded_video_ip_consumer.tcl").read_text()
        self.assertIn("embedded-video-ip-DEPENDENCY-LOCK.json", consumer)
        self.assertNotIn('set evip_expected_version "0.3.0-', consumer)
        hardware = project["dependencies"]["embedded_video_ip_hardware"]
        ps_library = project["dependencies"]["embedded_video_ip_ps_zynq7000"]
        lock_file = hardware["provenance"]["lock_file"]
        lock = json.loads((ROOT / lock_file).read_text(encoding="utf-8"))
        self.assertEqual(hardware["version"], lock["version"])
        self.assertEqual(ps_library["version"], lock["version"])
        self.assertEqual(lock["vlnv"], "ArthurPanFPGA:video:embedded_video_ip:3.0")
        self.assertEqual(
            (ROOT / hardware["package_dir"] / "VERSION").read_text().strip(),
            hardware["version"],
        )
        self.assertEqual(
            project["intake"]["entrypoints"]["vivado_project"],
            "vivado/gba-zynq7020.xpr",
        )
        self.assertNotIn("manifest", project["tests"])

    def test_clock_constraints_match_canonical_single_vga_wizard_package(self) -> None:
        script = (ROOT / "scripts/vivado/embedded_video_ip_bd.tcl").read_text(encoding="utf-8")
        self.assertIn("foreach redundant_clock_xdc $clk_wiz_vga_xdc", script)
        self.assertIn("set legacy_hd_clock_xdc", script)
        self.assertIn("Stale HD Clock Wizard XDC remains after canonical package import", script)

    def test_composite_bd_cell_upgrades_before_parameter_updates(self) -> None:
        script = (ROOT / "scripts/vivado/embedded_video_ip_bd.tcl").read_text(encoding="utf-8")
        upgrade = script.index("upgrade_bd_cells $existing_pipeline")
        set_config = script.index("evip_bd_set_tx_config $existing_pipeline")
        self.assertLess(upgrade, set_config)
        self.assertIn("set evip_upgraded_cells [upgrade_bd_cells $existing_pipeline]", script)
        self.assertIn("VLNV changed during core upgrade", script)

    def test_platform_and_application_use_reported_artifact_hashes(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = root / "platform.xpfm"
            output.write_bytes(b"platform")
            result = {"artifacts": {"xpfm": {"path": str(output),
                "sha256": hashlib.sha256(b"platform").hexdigest()}}}
            with patch.object(backend, "ROOT", root):
                self.assertEqual(backend._artifact_from_result(result, "xpfm"), output.resolve())
                output.write_bytes(b"changed")
                with self.assertRaisesRegex(backend.BackendError, "hash changed"):
                    backend._artifact_from_result(result, "xpfm")

    @patch.object(backend, "find_reusable_hardware", new=lambda *args, **kwargs: None)
    def test_hardware_will_not_publish_without_current_success_markers(self) -> None:
        with patch.object(backend, "_check_hw_contract"), \
             patch.object(backend, "_run", return_value="Vivado finished") as run, \
             patch.object(backend, "_publish") as publish:
            with self.assertRaisesRegex(backend.BackendError, "refusing to publish"):
                backend._hardware(Path("/fake/vivado"), 2)
            env = run.call_args.kwargs["env"]
            self.assertNotIn("ZYNQ_GBA_PROJECT_DIR", env)
            self.assertEqual(env["ZYNQ_GBA_REPO_ROOT"], str(backend.ROOT))
            self.assertEqual(env["ZYNQ_GBA_OUT_DIR"], str(backend.OUTPUT_DIR / "vivado/hardware"))
            self.assertEqual(env["ZYNQ_GBA_INCREMENTAL_DCP"], "")
            publish.assert_not_called()

    def test_incremental_dcp_override_requires_project_local_checkpoint(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / "project"
            checkpoint = root / "build/fpga-flow/incremental/reference.dcp"
            checkpoint.parent.mkdir(parents=True)
            checkpoint.write_bytes(b"test checkpoint")
            self.assertEqual(
                backend._validated_incremental_dcp(root, str(checkpoint)),
                str(checkpoint.resolve()),
            )
            self.assertEqual(backend._validated_incremental_dcp(root, None), "")
            with self.assertRaisesRegex(backend.BackendError, "absolute path"):
                backend._validated_incremental_dcp(root, "relative/reference.dcp")
            outside = Path(temporary) / "outside.dcp"
            outside.write_bytes(b"outside checkpoint")
            with self.assertRaisesRegex(backend.BackendError, "inside the project root"):
                backend._validated_incremental_dcp(root, str(outside))
            invalid_suffix = root / "build/fpga-flow/incremental/reference.txt"
            invalid_suffix.write_text("not a DCP", encoding="utf-8")
            with self.assertRaisesRegex(backend.BackendError, "existing .dcp"):
                backend._validated_incremental_dcp(root, str(invalid_suffix))

    def test_release_source_commit_change_keeps_same_hardware_package_identity(self) -> None:
        from scripts.flow.hardware_artifact_reuse import _same_release_metadata

        old = {
            "schema_version": 1,
            "product": "EmbeddedVideoIP Vivado IP",
            "version": "0.3.0-dev.28",
            "vlnv": "ArthurPanFPGA:video:embedded_video_ip:1.0",
            "core_revision": 29,
            "vivado_version": "2025.2.1",
            "source_commit": "commit-before",
            "canonical_source_sha256": "a" * 64,
            "package_files": {
                "embedded-video-ip/ip_repo/ArthurPanFPGA/embedded_video_ip/component.xml": "component-hash",
                "embedded-video-ip/ip_repo/ArthurPanFPGA/embedded_video_ip/PACKAGE_METADATA.json": "metadata-hash",
                "embedded-video-ip/ip_repo/ArthurPanFPGA/embedded_video_ip/src/core.sv": "source-hash",
            },
        }
        new = {**old, "source_commit": "commit-after"}
        encode = lambda item: json.dumps(item).encode("utf-8")
        self.assertTrue(_same_release_metadata(encode(old), encode(new)))

        changed_source = {**new, "canonical_source_sha256": "b" * 64}
        self.assertFalse(_same_release_metadata(encode(old), encode(changed_source)))
        changed_files = {**new, "package_files": {**new["package_files"],
                         "embedded-video-ip/ip_repo/ArthurPanFPGA/embedded_video_ip/src/core.sv": "changed"}}
        self.assertFalse(_same_release_metadata(encode(old), encode(changed_files)))
        missing_commit = {key: value for key, value in new.items() if key != "source_commit"}
        self.assertFalse(_same_release_metadata(encode(old), encode(missing_commit)))

    def test_hardware_import_is_found_across_separate_workspace_runs(self) -> None:
        from scripts.flow.hardware_artifact_reuse import _workspace_import
        import zipfile

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            canonical = root / "EmbeddedVideoIP"
            stage = "release-stage-1"
            asset = "EmbeddedVideoIP-0.3.0-dev.28-vivado-2025.2.1.zip"
            archive_path = (canonical / "build/fpga-flow/runs" / stage /
                            "work/artifacts/releases" / asset)
            archive_path.parent.mkdir(parents=True)
            metadata = json.dumps({"version": "0.3.0-dev.28", "source_commit": "commit-before"}).encode()
            with zipfile.ZipFile(archive_path, "w") as archive:
                archive.writestr("embedded-video-ip/RELEASE-METADATA.json", metadata)
            archive_sha = hashlib.sha256(archive_path.read_bytes()).hexdigest()
            import_node = {
                "status": "succeeded",
                "release": {"release_stage_run_id": stage},
                "archives": {"ip": {"filename": asset, "sha256": archive_sha}},
            }
            workspace = {
                "status": "succeeded",
                "fingerprints": {"projects": {"embedded_video_ip": {"root": str(canonical)}}},
                "nodes": {"import_canonical_release": import_node},
            }
            workspace_run_id = "20261203T054812Z-import-run"
            workspace_file = (root / "build/fpga-flow/workspace/runs-dev28-release-import/runs" /
                              workspace_run_id / "run.json")
            workspace_file.parent.mkdir(parents=True)
            workspace_file.write_text(json.dumps(workspace), encoding="utf-8")
            hardware_run_id = "20261203T001936Z-hardware-run"
            # A separate hardware-signoff workspace may have a cached release
            # node whose run directory has no local ZIP. The exact release import
            # is still discoverable by the metadata hash in the hardware input lock.
            cached_import = {
                **import_node,
                "release": {"release_stage_run_id": "cache-hit-release-run"},
            }
            cached_workspace = {
                "status": "succeeded",
                "fingerprints": {"projects": {"embedded_video_ip": {"root": str(canonical)}}},
                "nodes": {
                    "gba_hardware": {"run_id": hardware_run_id},
                    "import_canonical_release": cached_import,
                },
            }
            cached_file = (root / "build/fpga-flow/workspace/runs-hardware-signoff/runs" /
                           "20261203T055000Z-signoff" / "run.json")
            cached_file.parent.mkdir(parents=True)
            cached_file.write_text(json.dumps(cached_workspace), encoding="utf-8")
            hardware_file = root / "build/fpga-flow/runs" / hardware_run_id / "run.json"
            hardware_file.parent.mkdir(parents=True)
            hardware_record = {"inputs": {
                "ip-repo/embedded-video-ip/RELEASE-METADATA.json": hashlib.sha256(metadata).hexdigest()
            }}
            hardware_file.write_text(json.dumps(hardware_record), encoding="utf-8")

            match = _workspace_import(root, hardware_run_id)
            self.assertIsNotNone(match)
            self.assertEqual(match[0], workspace_run_id)
            self.assertEqual(match[2], import_node)

            hardware_record["inputs"]["ip-repo/embedded-video-ip/RELEASE-METADATA.json"] = "0" * 64
            hardware_file.write_text(json.dumps(hardware_record), encoding="utf-8")
            self.assertIsNone(_workspace_import(root, hardware_run_id))

    def test_hardware_reuse_falls_back_when_fpga_flow_api_is_unavailable(self) -> None:
        from scripts.flow.hardware_artifact_reuse import find_reusable_hardware

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            project_file = root / "fpga-project.toml"
            project_file.write_text("[project]\\n", encoding="utf-8")
            real_import = __import__

            def import_without_fpga_flow(name, *args, **kwargs):
                if name == "fpga_flow" or name.startswith("fpga_flow."):
                    raise ModuleNotFoundError("No module named 'fpga_flow'", name="fpga_flow")
                return real_import(name, *args, **kwargs)

            with patch("builtins.__import__", side_effect=import_without_fpga_flow):
                self.assertIsNone(find_reusable_hardware(root, project_file))

    def test_backend_streams_and_records_tool_output(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = io.StringIO()
            with patch.object(backend, "BACKEND_DIR", root), redirect_stdout(output):
                text = backend._run([sys.executable, "-c", "print('GBA_BUILD_XSA=ready')"], "fake", cwd=root)
            self.assertIn("GBA_BUILD_XSA=ready", output.getvalue())
            self.assertIn("GBA_BUILD_XSA=ready", (root / "fake.log").read_text())
            self.assertIn("GBA_BUILD_XSA=ready", text)

    @patch.object(backend, "find_reusable_hardware", new=lambda *args, **kwargs: None)
    def test_hardware_rejects_negative_hold_even_if_pass_flag_is_set(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            gate = root / "build/fpga-flow/vivado/hardware/reports/qor_gate.tsv"
            gate.parent.mkdir(parents=True)
            gate.write_text("passed=1\nwns_ns=0.1\ntns_ns=0\nwhs_ns=-0.001\nths_ns=0\ndrc_errors=0\ncritical_warnings=0\n")
            markers = "GBA_BUILD_BITSTREAM=bit\nGBA_BUILD_XSA=xsa\nGBA_BUILD_ROUTED_DCP=dcp\n"
            with patch.object(backend, "ROOT", root), patch.object(backend, "OUTPUT_DIR", root / "build/fpga-flow"), patch.object(backend, "_check_hw_contract"), \
                 patch.object(backend, "_run", return_value=markers), patch.object(backend, "_publish") as publish:
                with self.assertRaisesRegex(backend.BackendError, "timing and DRC"):
                    backend._hardware(Path("/fake/vivado"), 2)
                publish.assert_not_called()

    @patch.object(backend, "find_reusable_hardware", new=lambda *args, **kwargs: None)
    def test_hardware_rejects_actual_drc_errors_even_if_pre_route_allowlist_passed(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            gate = root / "build/fpga-flow/vivado/hardware/reports/qor_gate.tsv"
            gate.parent.mkdir(parents=True)
            gate.write_text(
                "passed=1\nwns_ns=0.1\ntns_ns=0\nwhs_ns=0.1\nths_ns=0\n"
                "drc_errors=0\ndrc_errors_gate=0\ndrc_errors_actual=8\ncritical_warnings=0\n"
            )
            markers = "GBA_BUILD_BITSTREAM=bit\nGBA_BUILD_XSA=xsa\nGBA_BUILD_ROUTED_DCP=dcp\n"
            with patch.object(backend, "ROOT", root), \
                 patch.object(backend, "OUTPUT_DIR", root / "build/fpga-flow"), \
                 patch.object(backend, "_check_hw_contract"), \
                 patch.object(backend, "_run", return_value=markers), \
                 patch.object(backend, "_publish") as publish:
                with self.assertRaisesRegex(backend.BackendError, "timing and DRC"):
                    backend._hardware(Path("/fake/vivado"), 2)
                publish.assert_not_called()


class RTLRunnerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "scripts/flow").mkdir(parents=True)
        (self.root / "scripts/flow/rtl_manifest.py").write_text("loader")
        (self.root / "bench.sv").write_text("module bench; endmodule\n")
        self.project = self.root / "project.xpr"
        self.project.write_text("project")
        self.bench = RTLBench(name="bench", suite="smoke", top="bench", sources=("bench.sv",),
                              iverilog_sources=(), iverilog=False, defines=(),
                              success_markers=("TEST_PASS",), timeout_seconds=20,
                              parallel=True, resources=())
        self.root_patch = patch.object(rtl, "ROOT", self.root)
        self.root_patch.start()
        self.addCleanup(self.root_patch.stop)
        self.env = patch.dict(os.environ, {"FPGA_FLOW_DEPENDENCIES_JSON": json.dumps({
            "rtl_project": {"fingerprint": "project-v1", "outputs": {"project.xpr": "abc"}}}),
            "FPGA_FLOW_TOOL_VERSIONS_JSON": json.dumps({"vivado": "version 1"})})
        self.env.start()
        self.addCleanup(self.env.stop)

    def test_resume_binds_project_tool_and_log_hashes(self) -> None:
        output = self.root / "result"
        output.mkdir()
        log = output / "xsim.log"
        log.write_text("TEST_PASS: bench\n")
        fingerprint = rtl._fingerprint(self.bench, self.project, 1, Path("/fake/vivado"))
        rtl._write_state(output, self.bench, fingerprint, "passed", log_sha256=rtl._hash_file(log))
        self.assertTrue(rtl._resume_hit(self.bench, output, fingerprint))
        with patch.dict(os.environ, {"FPGA_FLOW_TOOL_VERSIONS_JSON": '{"vivado":"version 2"}'}):
            self.assertNotEqual(fingerprint, rtl._fingerprint(self.bench, self.project, 1, Path("/fake/vivado")))
        log.write_text("TEST_PASS: bench\nTEST_FAIL: later failure\n")
        self.assertFalse(rtl._resume_hit(self.bench, output, fingerprint))

    def test_nonparallel_bench_waits_for_running_benches(self) -> None:
        benches = [replace(self.bench, name="first"), replace(self.bench, name="second"),
                   replace(self.bench, name="exclusive", parallel=False)]
        lock = threading.Lock()
        active = 0
        maximum = 0
        overlap = False
        def fake_run(bench, *args):
            nonlocal active, maximum, overlap
            with lock:
                active += 1
                maximum = max(maximum, active)
                overlap |= bench.name == "exclusive" and active != 1
            time.sleep(0.04)
            with lock:
                active -= 1
        with patch.object(rtl, "_run_one", side_effect=fake_run):
            rtl._run_all(benches, Path("/fake/vivado"), self.project, self.root, 1, 2)
        self.assertEqual(maximum, 2)
        self.assertFalse(overlap)


if __name__ == "__main__":
    unittest.main()
