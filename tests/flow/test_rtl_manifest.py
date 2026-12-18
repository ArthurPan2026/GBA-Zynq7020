from __future__ import annotations

import importlib.util
from fnmatch import fnmatchcase
from pathlib import Path
import tomllib
import unittest

from scripts.flow.rtl_manifest import benches_for_suite, load_rtl_manifest, suite_names


ROOT = Path(__file__).resolve().parents[2]


class RTLManifestTests(unittest.TestCase):
    def test_manifest_has_unique_benches_and_all_sources(self) -> None:
        benches = load_rtl_manifest(ROOT)
        self.assertTrue(benches)
        names = {bench.name for bench in benches}
        self.assertEqual(len(names), len(benches))
        self.assertTrue({
            "tb_frame_capture_descriptor",
            "tb_gba_hdmi_pcm_profile_rates",
            "tb_gba_hdmi_video_timing_profiles",
            "tb_gba_top_full",
            "tb_zynq_gba_top_smoke",
        }.issubset(names))
        self.assertEqual(
            set(suite_names(ROOT)),
            {"smoke", "top-smoke", "audio-profile", "memory", "cpu", "system", "legacy-unit"},
        )
        self.assertEqual(
            {bench.name for bench in benches_for_suite("cpu", ROOT)},
            {
                "tb_cart_probe",
                "tb_state_commit",
                "tb_snapshot_pacing",
                "tb_gba_core_irq_bios_gpio",
                "tb_gba_core_thumb_dma_timer_sound",
                "tb_gba_core_save_gpu_golden",
            },
        )
        self.assertEqual(
            {bench.name for bench in benches_for_suite("top-smoke", ROOT)},
            {"tb_zynq_gba_top_smoke"},
        )
        self.assertTrue(
            {"tb_cpu_anwj_step", "tb_memorymux_anwj_fetch"}.issubset(
                {bench.name for bench in benches_for_suite("legacy-unit", ROOT)}
            )
        )
        self.assertEqual(
            {bench.name for bench in benches_for_suite("memory", ROOT)},
            {"tb_cache_dword_timing", "tb_comprehensive_ddr", "tb_sync_ram_dual_collision"},
        )
        self.assertEqual(
            {bench.name for bench in benches_for_suite("system", ROOT)},
            {"tb_gba_top_full"},
        )
        for bench in benches:
            self.assertTrue(all((ROOT / source).is_file() for source in bench.sources))
            self.assertTrue(bench.success_markers)
            if not bench.parallel:
                self.assertIn("vivado", bench.resources)

    def test_active_build_inputs_cover_cpu_benches_and_application_sources(self) -> None:
        project = tomllib.loads((ROOT / "fpga-project.toml").read_text(encoding="utf-8"))
        stages = project["workflow"]["stages"]
        for stage in ("rtl_cpu", "app", "host_regression"):
            self.assertEqual(stages[stage]["inputs"], project["adapters"][stage]["inputs"], stage)
        cpu = set(stages["rtl_cpu"]["inputs"])
        for bench in benches_for_suite("cpu", ROOT):
            for src in bench.sources:
                if src.startswith("tests/rtl/"):
                    self.assertIn(src, cpu)

        def included(stage: str, path: str) -> bool:
            return any(fnmatchcase(path, pattern) for pattern in stages[stage]["inputs"])

        root = ROOT / "src/ps/app/src"
        for source in root.rglob("*"):
            if not source.is_file() or source.suffix not in {".c", ".h", ".ld", ".cmake", ".def", ".S", ".inc"}:
                continue
            rel = source.relative_to(ROOT).as_posix()
            if any(part.startswith(".fpga-flow-import-") for part in source.parts):
                self.assertFalse(included("app", rel))
                continue
            self.assertTrue(included("app", rel), rel)
            self.assertTrue(included("host_regression", rel), rel)
        for rel in ("tests/host/ps/test_ddr_layout.py", "tests/host/test_input_handoff.py",
                    "scripts/flow/generate_hw_contract.py", "config/ps-pl-contract.json",
                    "src/generated/ps/ps_pl_contract_generated.h", "src/generated/rtl/ps_pl_contract_generated.vh",
                    "src/rtl/top/zynq_gba_top.v", "src/rtl/gba-core/rtl/gba_statemanager.vhd",
                    "src/rtl/gba-core/rtl/gba_savestates.vhd"):
            self.assertTrue(included("host_regression", rel), rel)

    def test_suite_selection_is_disjoint_and_declared(self) -> None:
        selected = [
            bench.name
            for suite in suite_names(ROOT)
            for bench in benches_for_suite(suite, ROOT)
        ]
        self.assertEqual(len(selected), len(set(selected)))
        self.assertEqual(set(selected), {bench.name for bench in load_rtl_manifest(ROOT)})

    def test_rtl_formal_jobs_and_stage_inputs_stay_in_sync(self) -> None:
        spec = importlib.util.spec_from_file_location(
            "run_rtl_formal", ROOT / "tests/formal/rtl/run_rtl_formal.py"
        )
        self.assertIsNotNone(spec)
        module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(module)

        with (ROOT / "fpga-project.toml").open("rb") as stream:
            project = tomllib.load(stream)
        formal_inputs = set(project["workflow"]["stages"]["rtl_formal"]["inputs"])

        job_names = [job["name"] for job in module.JOBS]
        self.assertEqual(len(job_names), len(set(job_names)))
        self.assertGreaterEqual(len(job_names), 33)
        for job in module.JOBS:
            for rel in list(job["sources"]) + list(job.get("binding_sources", [])):
                self.assertTrue((ROOT / rel).is_file(), f"missing formal source: {rel}")
                self.assertIn(rel, formal_inputs, f"untracked rtl_formal input: {rel}")

    def test_rtl_core_formal_jobs_and_stage_inputs_stay_in_sync(self) -> None:
        spec = importlib.util.spec_from_file_location(
            "run_gba_core_formal", ROOT / "tests/formal/gba_core/run_gba_core_formal.py"
        )
        self.assertIsNotNone(spec)
        module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(module)

        with (ROOT / "fpga-project.toml").open("rb") as stream:
            project = tomllib.load(stream)
        formal_inputs = set(project["workflow"]["stages"]["rtl_core_formal"]["inputs"])

        job_names = [job["name"] for job in module.JOBS]
        self.assertEqual(len(job_names), len(set(job_names)))
        self.assertGreaterEqual(len(job_names), 18)
        for job in module.JOBS:
            for rel in list(job["sources"]) + list(job.get("binding_sources", [])):
                self.assertTrue((ROOT / rel).is_file(), f"missing core formal source: {rel}")
                self.assertIn(rel, formal_inputs, f"untracked rtl_core_formal input: {rel}")
