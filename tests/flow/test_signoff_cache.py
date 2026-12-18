"""Fast regressions for the hardware preflight and the run-local signoff cache."""
import hashlib
import json
import os
from pathlib import Path
from types import SimpleNamespace
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from scripts.flow import fpga_flow_artifacts as backend
from scripts.flow import hardware_artifact_reuse as cache


class SignoffTests(unittest.TestCase):
    def test_policy_and_design_changes_are_not_cache_hits(self):
        original = {"scripts/flow/qor_policy.toml": "a", "core.v": "a", "clock.xdc": "a",
                    "design.bd": "a", "project.xpr": "a", "ip/component.xml": "a"}
        for key in original:
            with self.subTest(key=key):
                self.assertFalse(cache._input_changes_allowed(original, {**original, key: "b"}, (), False))
        self.assertTrue(cache._input_changes_allowed(original, original, (), False))

    def test_recipe(self):
        stage = SimpleNamespace(command=("python", "hardware", "--experiment-1080p60"))
        record = dict(command=list(stage.command), target="zybo", tool_versions={"vivado": "build 1"})
        with patch.dict(os.environ, FPGA_FLOW_TARGET="zybo", ZYNQ_GBA_INCREMENTAL_DCP="",
                        FPGA_FLOW_TOOL_VERSIONS_JSON=json.dumps(record["tool_versions"])):
            self.assertTrue(cache._same_recipe(record, stage))
            for key, value in [("command", ["python", "hardware"]), ("target", "other"),
                               ("tool_versions", {"vivado": "build 2"})]:
                self.assertFalse(cache._same_recipe({**record, key: value}, stage))

    def test_signoff_before_inventory_failure(self):
        with TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            work = root / "work"
            work.mkdir()
            stage = SimpleNamespace(outputs=("build/fpga-flow/*.rpt", "build/fpga-flow/design.bit"))
            files = [work / name for name in ("timing.rpt", "drc.rpt", "design.bit")]
            for file in files:
                file.write_bytes(b"original")
            hashes = cache.signoff_hashes(root, work, stage)
            log = root / "stdout.log"
            log.write_text("GBA_SIGNOFF_SHA256=" + cache.signoff_digest(hashes) + "\n")
            ok = dict(status="succeeded", outputs=hashes)
            late = dict(status="failed", error_code="FLOW-PROJECT-INVENTORY",
                        evidence={"stdout.log": hashlib.sha256(log.read_bytes()).hexdigest()})

            def hit(record):
                return cache._verified_outputs(root, work, stage, record, log)

            self.assertTrue(hit(ok))
            self.assertTrue(hit(late))
            self.assertFalse(hit({**late, "error_code": "FLOW-INPUT-CHANGED"}))
            self.assertFalse(hit({**late, "evidence": {}}))
            for file in files:
                file.write_bytes(b"changed")
                self.assertFalse(hit(ok))
                self.assertFalse(hit(late))
                file.write_bytes(b"original")
            log.write_text("GBA_SIGNOFF_SHA256=invalid\n")
            self.assertFalse(hit(late))

    def test_preflight_failure_does_not_launch_vivado(self):
        with patch.object(backend, "hardware_preflight", side_effect=ValueError("invalid XPR")), \
             patch.object(backend, "_hardware") as build, \
             patch("sys.argv", ["backend", "--stage", "hardware"]), \
             patch("sys.stderr"):
            self.assertEqual(backend.main(), 2)
            build.assert_not_called()
