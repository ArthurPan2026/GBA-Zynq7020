"""Exercise the production audio driver against local register and I2C stubs."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class CodecTest(unittest.TestCase):
    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux anonymous MMIO mapping")
    def test_control(self):
        root = Path(__file__).resolve().parents[2]
        app = root / "src/ps/app/src"
        tests = root / "tests/host/ps"
        with tempfile.TemporaryDirectory() as directory:
            exe = Path(directory) / "codec"
            subprocess.run(["cc", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                            "-I", tests / "stubs", "-I", tests / "handoff", "-I", app,
                            tests / "test_codec.c", app / "Audio/Src/ps_audio_codec.c",
                            app / "Audio/Lib/ssm2603.c", "-o", exe], check=True)
            subprocess.run([exe], cwd=directory, check=True, timeout=10)
