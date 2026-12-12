import unittest
import tomllib
from pathlib import Path
from scripts.board.validation import validate_fps, BoardValidationError

class PerformanceGateTests(unittest.TestCase):
    def test_consistent(self):
        data = tomllib.loads((Path(__file__).resolve().parents[2] / "fpga-project.toml").read_text())
        for name, stage in data["validation"]["stages"].items():
            if stage.get("runner") != "amd.uart.commands":
                continue
            self.assertEqual(stage["options"], data["workflow"]["stages"][name]["options"], name)
            for step in stage["options"]["steps"]:
                if step["send"].startswith("fps "):
                    self.assertIn("metrics", step)
                    self.assertIn("result_regex", step)

    def test_bad_windows(self):
        sample = ("[FPS_RESULT] valid=1 game=1 elapsed_ms=10000 capture_seq_fps=59.24 "
                  "ps_frame_submit_fps=58.00 evip_input_sof_fps=60.04 cycles_missing_delta=599 "
                  "target_cycles_delta=1000000 cycles_missing_ppm=599 budget_ok=1 "
                  "cap_gap_ms=20 submit_gap_ms=30 faults=0\n")
        validate_fps(sample)
        validate_fps(sample.replace("60.04", "30.00"), hz=30)
        for bad in (sample*2, sample.replace("valid=1", "valid=0"), sample.replace("599", "600"),
                    sample.replace("58.00", "57.99"), sample.replace("=20 ", "=100 "),
                    sample.replace("59.24", "26254653.74"), sample.replace("60.04", "30.00")):
            with self.assertRaises(BoardValidationError):
                validate_fps(bad)
