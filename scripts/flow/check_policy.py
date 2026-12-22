"""Check project-side routing metadata and local models without running EDA tools."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys
import tomllib
import unittest

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root))
from fpga_flow.decision import capabilities
from fpga_flow.sim_contract import load
from jsonschema import Draft202012Validator
import fpga_flow


def check(condition, detail):
    if not condition:
        raise ValueError(detail)


def main():
    cfg = tomllib.loads((root / "fpga-project.toml").read_text())
    caps = capabilities(root)
    for name, cap in caps.items():
        check(name in cfg["workflow"]["stages"], name)
        for path, digest in cap["scripts"].items():
            check(hashlib.sha256((root / path).read_bytes()).hexdigest() == digest, path)
    schema = Path(fpga_flow.__file__).parent / "schema"
    for file in ("candidates", "simulation"):
        obj = json.loads((root / (file + ".json")).read_text())
        Draft202012Validator(json.loads((schema / (file + "-v1.schema.json")).read_text())).validate(obj)
        if file == "simulation":
            for name in obj["suites"]:
                load(root, name)
        else:
            for path, digest in obj["inputs"].items():
                check(hashlib.sha256((root / path).read_bytes()).hexdigest() == digest, path)
    timing = json.loads((root / "timing-scenes.json").read_text())
    check(timing["version"] == 1 and timing["project"] == cfg["project"]["id"]
          and timing["stage"] == "hardware", "Timing scope")
    for key in ("policy", "scenario_script"):
        check((root / timing[key]).is_file(), key)
    check(shutil.which("tclsh"), "Missing tclsh")
    tests = unittest.defaultTestLoader.loadTestsFromNames([
        "tests.flow.test_impl_scope", "tests.flow.test_obj_settings_window",
        "tests.flow.test_fpga_flow_integration.ProjectProfileTests.test_workspace_returns_to_menu_between_video_mode_suites"])
    result = unittest.TextTestRunner().run(tests)
    check(result.wasSuccessful() and not result.skipped and result.testsRun > 2, "Local model coverage")
    out = Path(os.environ.get("FPGA_FLOW_OUTPUT_DIR", root / "build/fpga-flow")) / "tests/focus"
    out.mkdir(parents=True, exist_ok=True)
    (out / "policy.log").write_text(f"Reviewed {len(caps)} capabilities, {result.testsRun} checks\n")
    print("POLICY_PASS")


if __name__ == "__main__":
    main()
