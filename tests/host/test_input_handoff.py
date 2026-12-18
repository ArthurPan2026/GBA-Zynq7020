import subprocess
import tempfile
import unittest
from pathlib import Path


class InputHandoffTest(unittest.TestCase):
    def test_menu_to_game(self):
        root = Path(__file__).resolve().parents[2]
        src = root / "src/ps/app/src"
        test = root / "tests/host/ps/handoff"
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / "handoff"
            subprocess.run([
                "gcc", "-std=c11", "-O2", "-ffunction-sections", "-Wl,--gc-sections", "-DPAD_HOST_TEST",
                *sorted((src/"Gamepad").glob("*.c")),
                "-I", test, "-I", test.parent / "stubs", "-I", src, "-I", root / "src/generated/ps",
                test / "test.c", src / "Input/Drivers/ps_app_input_driver.c",
                src / "Input/Drivers/ps_app_input_profile.c",
                src / "Input/Src/ps_xinput_xbox360.c", "-o", binary
            ], check=True)
            subprocess.run([binary], check=True)
