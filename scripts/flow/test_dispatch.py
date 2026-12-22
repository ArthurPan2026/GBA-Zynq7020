"""Exercise manifest routing with Vivado execution replaced by a recorder."""
import contextlib
import io
import os
from pathlib import Path
import shlex
import sys
import tempfile
import tomllib
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from scripts.flow import run_rtl_manifest as runner


def check():
    manifest = tomllib.loads((ROOT / "fpga-project.toml").read_text())
    workflow = manifest["workflow"]
    ci = (ROOT / ".github/workflows/vivado-rtl.yml").read_text()
    commands = [shlex.split(line.strip()[5:]) for line in ci.splitlines()
                if line.strip().startswith("run: fpga-flow ")]
    if len(commands) != 1 or commands[0][:9] != [
            "fpga-flow", "--project", "fpga-project.toml", "validate", "--suite", "rtl",
            "--target", "zybo_z7_20", "--full-reason"] or not commands[0][9:]:
        raise ValueError("Scheduled regression must request the full RTL suite with a reason")
    cpu = runner.benches_for_suite("cpu", ROOT)
    if not cpu:
        raise ValueError("No CPU cases")
    output = Path(os.environ.get("FPGA_FLOW_OUTPUT_DIR", ROOT / "build/fpga-flow")) / "tests/focus"
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as tmp, patch.object(
            runner, "resolve_project", return_value=ROOT / "fpga-project.toml"), patch.object(
            runner, "OUTPUT_DIR", Path(tmp)), patch.object(runner, "_run_all") as recorder:
        for bench in (*cpu, None):
            name = "focus_" + bench.name.removeprefix("tb_") if bench else "rtl_cpu"
            stage = workflow["stages"][name]
            with patch.object(sys, "argv", stage["command"][1:]), contextlib.redirect_stdout(io.StringIO()):
                if runner.main() != 0:
                    raise ValueError(name)
            recorder.assert_called_once()
            actual, _, _, dest, seed, _ = recorder.call_args.args
            if tuple(actual) != ((bench,) if bench else cpu) or seed != 1:
                raise ValueError("Incorrect CPU selection: " + name)
            expected = "focus-" + bench.name if bench else "cpu"
            if dest != Path(tmp) / "tests/rtl" / expected / "seed-1/current":
                raise ValueError("Overlapping evidence: " + name)
            recorder.reset_mock()
        with patch.object(sys, "argv", ["runner", "--suite", "cpu", "--bench", "tb_unknown"]), \
                contextlib.redirect_stderr(io.StringIO()):
            try:
                runner.main()
            except SystemExit as exc:
                if exc.code != 2:
                    raise
            else:
                raise ValueError("Unknown bench accepted")
        recorder.assert_not_called()
    (output / "dispatch.log").write_text("\n".join(b.name for b in cpu) + "\n")
    print("DISPATCH_PASS", len(cpu))


if __name__ == "__main__":
    check()
