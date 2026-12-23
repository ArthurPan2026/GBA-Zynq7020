#!/usr/bin/env python3
"""Run the PS host C regression without invoking the legacy flow orchestrator."""
from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
OUTPUT_DIR = Path(os.environ.get("FPGA_FLOW_OUTPUT_DIR", str(ROOT / "build/fpga-flow")))
HOST_CFLAGS = ("-std=c99", "-Wall", "-Wextra", "-Werror", "-pedantic")
LVGL_VENDOR_REL = Path("src/ps/app/src/third-party/lvgl")
HOST_TESTS = [
    ("play-control", "tests/host/ps/test_play_control.c", ()),
    ("ui-library", "tests/host/ps/test_ui_library.c", ()),
    ("rom-scan", "tests/host/ps/test_rom_scan.c", ()),
    ("cart-state", "tests/host/ps/test_cart_state.c", ()),
    ("led-policy", "tests/host/ps/test_led_policy.c", ("src/ps/app/src/Led/Src/ps_led_policy.c",)),
    ("console-line-utf8", "tests/host/ps/test_console_line_utf8.c", ("src/ps/app/src/App/Src/ps_app_console_line.c",)),
    ("runtime-command-logic", "tests/host/ps/test_runtime_command_logic.c", ("src/ps/app/src/App/Src/ps_app_runtime_command_logic.c",)),
    ("xinput-parser", "tests/host/ps/test_xinput_parser.c", ("src/ps/app/src/Input/Src/ps_xinput_xbox360.c", "src/ps/app/src/Input/Drivers/ps_app_input_profile.c")),
    ("gba-regs-mailbox-timeout", "tests/host/ps/test_gba_regs_mailbox_timeout.c", ("src/ps/app/src/Gba/Src/ps_gba_regs.c",)),
    ("time-storage-save", "tests/host/ps/test_time_and_storage_txn.c", ("src/ps/app/src/Common/Src/ps_app_time_math.c", "src/ps/app/src/Storage/Src/ps_fatfs_txn.c", "src/ps/app/src/Save/Src/ps_app_save_logic.c")),
    ("input-driver-registry", "tests/host/ps/test_input_driver_registry.c", ("src/ps/app/src/Input/Drivers/ps_app_input_driver.c", "src/ps/app/src/Input/Src/ps_xinput_xbox360.c", "src/ps/app/src/Input/Drivers/ps_app_input_profile.c")),
    ("rom-load-progress", "tests/host/ps/test_rom_load_progress.c", ("src/ps/app/src/Common/Src/ps_app_rom_load_progress.c", "src/ps/app/src/Common/Src/ps_app_ui_launch_logic.c")),
    ("audio-route-logic", "tests/host/ps/test_audio_route_logic.c", ("src/ps/app/src/Common/Src/ps_app_audio_route_logic.c",)),
    ("hdmi-hpd-logic", "tests/host/ps/test_hdmi_hpd_logic.c", ("src/ps/app/src/Hdmi/Src/ps_app_hdmi_hpd_logic.c", "src/ps/app/src/Video/Lib/Src/video_edid.c")),
    ("hdmi-ddc-adapter", "tests/host/ps/test_hdmi_ddc_adapter.c", ("src/ps/app/src/Hdmi/Src/ps_app_edid.c",)),
    ("video-mode-logic", "tests/host/ps/test_video_mode_logic.c", ("src/ps/app/src/Video/Src/ps_app_video_mode_logic.c", "src/ps/app/src/Video/Lib/Src/video_out.c", "src/ps/app/src/Video/Lib/Src/video_edid.c")),
]
LVGL_SOURCES = tuple(
    path.relative_to(ROOT).as_posix()
    for path in sorted((ROOT / LVGL_VENDOR_REL / "src").rglob("*.c"))
)
HOST_TESTS.append((
    "lvgl96-runtime",
    "tests/host/ps/test_lvgl96_runtime.c",
    (*LVGL_SOURCES, "src/ps/app/src/Ui/Src/ps_app_ui_theme.c",
     "src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_12.c",
     "src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_20.c",
     "src/ps/app/src/Ui/Assets/Fonts/ps_ui_font_fusion_24.c"),
))
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
OUT = OUTPUT_DIR / "tests/host"


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    include = [
        "-I", str(ROOT / "tests/host/ps/stubs"),
        "-I", str(ROOT / "src/ps/app/src"),
        "-I", str(ROOT / "src/generated/ps"),
        "-I", str(ROOT / "src/ps/app/src/Video/Lib/Inc"),
        "-I", str(ROOT / LVGL_VENDOR_REL),
        "-I", str(ROOT / LVGL_VENDOR_REL / "include"),
    ]
    for name, test_rel, sources in HOST_TESTS:
        binary = OUT / name
        compile_log = OUT / f"{name}.compile.log"
        run_log = OUT / f"{name}.test.log"
        flags = ("-std=gnu11", "-w") if name == "lvgl96-runtime" else HOST_CFLAGS
        command = [
            "gcc", *flags, *include, str(ROOT / test_rel),
            *(str(ROOT / source) for source in sources),
            *([] if name != "lvgl96-runtime" else ["-lm"]),
            "-o", str(binary),
        ]
        compile = subprocess.run(command, cwd=ROOT, text=True, capture_output=True, check=False)
        compile_log.write_text((compile.stdout or "") + (compile.stderr or ""), encoding="utf-8")
        if compile.returncode:
            print(f"FPGA_FLOW_HOST_FAILED: compile {name}", file=sys.stderr)
            return compile.returncode or 2
        run = subprocess.run([str(binary)], cwd=ROOT, text=True, capture_output=True, check=False)
        run_log.write_text((run.stdout or "") + (run.stderr or ""), encoding="utf-8")
        if run.returncode:
            print(f"FPGA_FLOW_HOST_FAILED: test {name}", file=sys.stderr)
            return run.returncode or 2
        print(f"[HOST-PASS] {name}")
    # Execute protocol replays and UI/USB integration alongside host C tests.
    for pattern in ("test_pad*.py", "test_input_handoff.py", "test_save*.py",
                    "ps/test_ddr_layout.py", "ps/test_state_commit.py", "ps/test_launch_policy.py"):
        suite = Path("tests/host") / pattern
        check = subprocess.run([sys.executable, "-B", "-m", "unittest", "discover",
                                "-s", str(suite.parent), "-p", suite.name, "-v"],
                               cwd=ROOT, capture_output=True, text=True)
        log = (check.stdout or "") + (check.stderr or "")
        (OUT / (suite.stem.rstrip("*") + ".log")).write_text(log, encoding="utf-8")
        print(log)
        if check.returncode or "Ran 0 tests" in log:
            return check.returncode or 2
    (OUT / "unittest.log").write_text(
        f"HOST_TESTS_PASS count={len(HOST_TESTS)} gamepad=pass\n",
        encoding="utf-8",
    )
    print(f"FPGA_FLOW_HOST_PASS count={len(HOST_TESTS)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
