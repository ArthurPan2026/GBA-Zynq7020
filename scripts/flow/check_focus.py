"""Run a bounded consumer or firmware check without building a Vivado project."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
out = Path(os.environ.get("FPGA_FLOW_OUTPUT_DIR", root / "build/fpga-flow")) / "tests/focus"
out.mkdir(parents=True, exist_ok=True)
case = sys.argv[1]
log = out / (case + ".log")


def run(*args):
    result = subprocess.run(args, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    sys.stdout.buffer.write(result.stdout)
    result.check_returncode()
    return result.stdout


if case == "bios":
    src = root / "firmware/open-bios"
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        binary = Path(tmp) / "bios.bin"
        data = run(sys.executable, src / "build.py", "--check", "--binary", binary)
        for name in ("test_services.py", "test_reset.py"):
            data += run("uv", "run", "--offline", "--no-project", "--python", "/usr/bin/python3",
                        "--with", "unicorn==2.1.4", "python", "-E", src / name, binary)
elif case == "interfaces":
    data = run(sys.executable, "-m", "unittest", "discover", "-s", "tests/flow",
               "-p", "test_installed_interfaces.py")
    if b"Ran 0 tests" in data:
        raise RuntimeError("Missing interface checks")
elif case == "docs":
    data = run(sys.executable, "scripts/check_docs.py")
else:
    raise SystemExit("Unknown focus check")
log.write_bytes(data)
print("FOCUS_PASS", case)
