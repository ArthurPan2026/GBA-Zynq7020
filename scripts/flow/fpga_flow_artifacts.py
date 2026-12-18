#!/usr/bin/env python3
"""Project-owned stage backends invoked by the generic FPGAFlow engine.

This module performs one concrete build stage and publishes its artifacts under
build/fpga-flow. Scheduling, caching, project inputs and run records stay in FPGAFlow.
"""
from __future__ import annotations

import argparse
from collections import deque
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile
from typing import Any, Mapping


ROOT = Path(__file__).resolve().parents[2]
OUTPUT_DIR = Path(os.environ.get("FPGA_FLOW_OUTPUT_DIR", str(ROOT / "build/fpga-flow")))
ARTIFACT_DIR = OUTPUT_DIR / "artifacts"
BACKEND_DIR = OUTPUT_DIR / "backend"
VIVADO_PROJECT_DIR = ROOT / "vivado"
VIVADO_BITSTREAM = VIVADO_PROJECT_DIR / "gba-zynq7020.runs/impl_1/zynq_gba_system_wrapper.bit"
VIVADO_XSA = OUTPUT_DIR / "vivado/hardware/zynq_gba_system_wrapper.xsa"
STAGE_ARTIFACTS = {
    "hardware": {"bitstream": "bitstream.bit", "xsa": "hardware.xsa"},
    "platform": {"xpfm": "platform.xpfm", "fsbl_elf": "fsbl.elf", "ps7_init_tcl": "ps7_init.tcl"},
    "app": {"app_elf": "app.elf"},
    "boot": {"boot_bin": "BOOT.BIN"},
}

if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
from scripts.flow.hardware_artifact_reuse import (
    find_reusable_hardware, materialize_reusable_hardware, signoff_digest, signoff_hashes,
)


class BackendError(RuntimeError):
    pass


def _dependency_file(stage: str, suffix: str) -> Path:
    raw = os.environ.get("FPGA_FLOW_DEPENDENCIES_JSON")
    if raw is None:
        return OUTPUT_DIR / suffix
    dependencies = json.loads(raw)
    outputs = dependencies.get(stage, {}).get("outputs", {})
    matches = [(path, digest) for path, digest in outputs.items()
               if path.endswith("/" + suffix)]
    if len(matches) != 1:
        raise BackendError(f"dependency {stage} must provide exactly one {suffix}")
    relative, digest = matches[0]
    path = (ROOT / relative).resolve(strict=True)
    path.relative_to(ROOT.resolve())
    if not path.is_file() or sha256_file(path) != digest:
        raise BackendError(f"dependency artifact changed: {relative}")
    return path


def _check_hw_contract() -> None:
    command = [sys.executable, str(ROOT / "scripts/flow/generate_hw_contract.py"), "--check"]
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True, check=False)
    if result.returncode:
        raise BackendError(f"PS/PL contract validation failed: {result.stdout}{result.stderr}")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _require_file(path: Path, label: str) -> Path:
    path = path.expanduser()
    if path.is_symlink():
        raise BackendError(f"{label} is a symlink: {path}")
    path = path.resolve()
    if not path.is_file() or path.stat().st_size == 0:
        raise BackendError(f"{label} is missing or empty: {path}")
    return path


def _copy_atomic(source: Path, destination: Path) -> None:
    source = _require_file(source, "source artifact")
    root = ROOT.resolve(strict=True)
    try:
        source.relative_to(root)
        destination.resolve(strict=False).relative_to(root)
    except ValueError as exc:
        raise BackendError(f"artifact path escapes project root: {source} -> {destination}") from exc
    if destination.is_symlink():
        raise BackendError(f"refusing symlink destination: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_name(f".{destination.name}.tmp")
    shutil.copyfile(source, temporary)
    os.replace(temporary, destination)


def _write_backend_state(stage: str, result: Mapping[str, Any], published: Mapping[str, str]) -> None:
    BACKEND_DIR.mkdir(parents=True, exist_ok=True)
    payload = {
        "schema_version": 1,
        "stage": stage,
        "result": result,
        "published": dict(published),
    }
    (BACKEND_DIR / f"{stage}.json").write_text(
        json.dumps(payload, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
        encoding="utf-8",
    )


def _run(command: list[str], stage: str, *, cwd: Path = ROOT, env: Mapping[str, str] | None = None) -> str:
    BACKEND_DIR.mkdir(parents=True, exist_ok=True)
    # FPGAFlow owns the process group and stage timeout. Stream Vivado output
    # so its run log and watch command remain useful while the tool is active.
    tail: deque[str] = deque(maxlen=200)
    markers: list[str] = []
    with (BACKEND_DIR / f"{stage}.log").open("w", encoding="utf-8") as log:
        proc = subprocess.Popen(command, cwd=cwd, env=dict(env) if env is not None else None,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, encoding="utf-8", errors="replace", bufsize=1)
        assert proc.stdout is not None
        for line in proc.stdout:
            log.write(line)
            log.flush()
            sys.stdout.write(line)
            sys.stdout.flush()
            tail.append(line)
            if line.startswith(("GBA_BUILD_BITSTREAM=", "GBA_BUILD_XSA=", "GBA_BUILD_ROUTED_DCP=")):
                markers.append(line)
        proc.stdout.close()
        returncode = proc.wait()
    output = "".join(markers + list(tail))
    if returncode:
        raise BackendError(
            f"{stage} command failed with exit code {returncode}: "
            + " ".join(command)
        )
    return output


def _publish(stage: str, sources: Mapping[str, Path]) -> dict[str, str]:
    published: dict[str, str] = {}
    for key, public_name in STAGE_ARTIFACTS[stage].items():
        source = _require_file(sources[key], f"{stage} {key}")
        destination = ARTIFACT_DIR / public_name
        _copy_atomic(source, destination)
        published[key] = destination.relative_to(ROOT).as_posix()
    return published


def _validated_incremental_dcp(root: Path, value: str | None) -> str:
    if value is None or not value.strip():
        return ""
    candidate = Path(value).expanduser()
    if not candidate.is_absolute():
        raise BackendError("ZYNQ_GBA_INCREMENTAL_DCP must be an absolute path")
    try:
        resolved = candidate.resolve(strict=True)
        resolved.relative_to(root.resolve(strict=True))
    except (OSError, RuntimeError, ValueError) as exc:
        raise BackendError("ZYNQ_GBA_INCREMENTAL_DCP must resolve to a file inside the project root") from exc
    if not resolved.is_file() or resolved.suffix.lower() != ".dcp":
        raise BackendError("ZYNQ_GBA_INCREMENTAL_DCP must name an existing .dcp file")
    return str(resolved)


def hardware_preflight():
    """Fail before Vivado on the same inventory the engine serializes after a run."""
    api = os.environ.get("FPGA_FLOW_PYTHONPATH")
    if api and api not in sys.path:
        sys.path.insert(0, api)
    from fpga_flow.config import load_profile
    from fpga_flow.project import inventory_data, inventory_toml
    profile = load_profile(Path(os.environ.get("FPGA_FLOW_PROJECT_FILE", ROOT / "fpga-project.toml")))
    data = inventory_data(profile.project_descriptor)
    inventory_toml(data)
    _check_hw_contract()
    subprocess.run([sys.executable, "-m", "unittest", "tests.flow.test_installed_interfaces",
                    "tests.host.test_codec"], cwd=ROOT, check=True)
    print(f"GBA_PREFLIGHT_PASS sources={len(data['sources'])} tests={len(data['tests'])}", flush=True)
    return profile.stages["hardware"]


def _hardware(vivado: Path, jobs: int, experiment_1080p60: bool = False) -> dict[str, Any]:
    project_file = Path(os.environ.get("FPGA_FLOW_PROJECT_FILE", str(ROOT / "fpga-project.toml")))
    reusable = find_reusable_hardware(ROOT, project_file)
    if reusable is not None:
        materialize_reusable_hardware(reusable, OUTPUT_DIR)
        published = _publish("hardware", {
            "bitstream": ARTIFACT_DIR / "bitstream.bit",
            "xsa": ARTIFACT_DIR / "hardware.xsa",
        })
        return {
            "build_status": "SUCCESS",
            "artifact_reused_from_run_id": reusable["run_id"],
            "artifact_reuse_reason": "hardware identity and output hashes matched, cached reports passed QoR",
            "experiment": reusable["qor_details"],
            "source_artifacts": {
                "bitstream": Path(reusable["bitstream"]).relative_to(ROOT).as_posix(),
                "xsa": Path(reusable["xsa"]).relative_to(ROOT).as_posix(),
            },
            "published": published,
        }
    incremental_dcp = _validated_incremental_dcp(
        ROOT, os.environ.get("ZYNQ_GBA_INCREMENTAL_DCP")
    )
    env = os.environ.copy()
    env.pop("ZYNQ_GBA_PROJECT_DIR", None)
    env.update({
        "ZYNQ_GBA_REPO_ROOT": str(ROOT),
        "ZYNQ_GBA_OUT_DIR": str(OUTPUT_DIR / "vivado/hardware"),
        "ZYNQ_GBA_PYTHON": sys.executable,
        "ZYNQ_GBA_INCREMENTAL_DCP": incremental_dcp,
        "ZYNQ_GBA_JOBS": str(max(1, min(8, jobs))),
    })
    env["ZYNQ_GBA_EXPERIMENT_1080P60"] = "1" if experiment_1080p60 else "0"
    output = _run(
        [str(vivado), "-mode", "batch", "-source", str(ROOT / "scripts/vivado/build_bitstream.tcl")],
        "hardware",
        cwd=BACKEND_DIR, env=env,
    )
    for marker in ("GBA_BUILD_BITSTREAM=", "GBA_BUILD_XSA=", "GBA_BUILD_ROUTED_DCP="):
        if marker not in output:
            raise BackendError(f"Vivado did not report {marker}; refusing to publish existing artifacts")
    gate = OUTPUT_DIR / "vivado/hardware/reports/qor_gate.tsv"
    values = dict(line.strip().split("=", 1) for line in gate.read_text(encoding="utf-8").splitlines() if "=" in line)
    try:
        actual_drc_errors = int(values.get("drc_errors_actual", values.get("drc_errors", "-1")))
        gate_ok = (values.get("passed") == "1" and float(values["wns_ns"]) > 0
                   and float(values["whs_ns"]) > 0 and float(values["tns_ns"]) == 0
                   and float(values["ths_ns"]) == 0 and actual_drc_errors == 0
                   and int(values["critical_warnings"]) == 0)
    except (KeyError, ValueError) as exc:
        raise BackendError(f"invalid implementation QoR report: {gate}") from exc
    if not gate_ok:
        raise BackendError(f"implementation did not pass timing and DRC gates: {gate}")
    experiment = json.loads((gate.parent / "experiment_1080p60.json").read_text())
    if not experiment.get("accepted"):
        raise BackendError("pulse-width gate failed")
    with zipfile.ZipFile(VIVADO_XSA) as archive:
        bitstreams = [name for name in archive.namelist() if name.lower().endswith(".bit")]
        if len(bitstreams) != 1 or archive.read(bitstreams[0]) != VIVADO_BITSTREAM.read_bytes():
            raise BackendError("XSA must contain the exact signed-off bitstream")
    # FPGAFlow publishes stage outputs from a run-local directory.
    resume_state = Path("state/hardware_design_resume.json")
    persistent_state = ROOT / "build/fpga-flow" / resume_state
    run_state = OUTPUT_DIR / resume_state
    if persistent_state.resolve() != run_state.resolve():
        _copy_atomic(persistent_state, run_state)
    published = _publish("hardware", {"bitstream": VIVADO_BITSTREAM, "xsa": VIVADO_XSA})
    return {
        "build_status": "SUCCESS",
        "experiment": experiment,
        "command_output_summary": output[-4000:],
        "source_artifacts": {
            "bitstream": VIVADO_BITSTREAM.relative_to(ROOT).as_posix(),
            "xsa": VIVADO_XSA.relative_to(ROOT).as_posix(),
        },
    } | {"published": published}


def _vitis_module():
    if str(ROOT) not in sys.path:
        sys.path.insert(0, str(ROOT))
    from scripts.vitis import vitis_stages
    return vitis_stages


def _read_backend_state(stage: str) -> dict[str, Any]:
    path = _dependency_file(stage, f"backend/{stage}.json")
    if not path.is_file():
        raise BackendError(f"backend state for {stage} is missing: {path}")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise BackendError(f"backend state for {stage} is invalid: {path}") from exc
    if not isinstance(payload, dict) or not isinstance(payload.get("result"), dict):
        raise BackendError(f"backend state for {stage} has invalid structure")
    return payload


def _artifact_from_state(state: Mapping[str, Any], key: str) -> Path:
    result = state.get("result")
    artifacts = result.get("artifacts") if isinstance(result, Mapping) else None
    item = artifacts.get(key) if isinstance(artifacts, Mapping) else None
    path = item.get("path") if isinstance(item, Mapping) else None
    if not isinstance(path, str):
        raise BackendError(f"backend state does not contain artifact {key!r}")
    return _require_file(Path(path), f"backend artifact {key}")


def _parse_app_yaml() -> tuple[str, str]:
    path = ROOT / "src/ps/app/src/app.yaml"
    values: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and ":" in line:
            key, value = line.split(":", 1)
            values[key.strip()] = value.strip().strip("\"'")
    domain_path = values.get("domain_path", "").replace("\\", "/")
    domain = Path(domain_path).name
    if not domain.startswith("freertos_") or not values.get("template"):
        raise BackendError(f"invalid app.yaml: {path}")
    return values["template"], domain


def _platform(vitis: Path, jobs: int) -> dict[str, Any]:
    xsa = _require_file(
        _dependency_file("hardware", "artifacts/hardware.xsa"), "published hardware XSA"
    )
    stages = _vitis_module()
    vitis_version = os.environ.get("FPGA_FLOW_VITIS_VERSION")
    if not vitis_version:
        raise BackendError("FPGA_FLOW_VITIS_VERSION is required for platform reuse")
    project_output = Path(os.environ.get("FPGA_FLOW_PROJECT_OUTPUT_DIR", str(ROOT / "build/fpga-flow")))
    identity = {"xsa": sha256_file(xsa), "vitis_version": vitis_version,
        "vitis": str(vitis.expanduser().resolve()),
        "fatfs": sha256_file(ROOT / "scripts/vitis/fatfs/configure_utf8_lfn.py"),
        "heap": stages.FREERTOS_TOTAL_HEAP_SIZE}
    cache_key = hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()[:24]
    workspace = project_output / "cache/vitis-platform" / cache_key
    os.environ["VITIS_BUILD_JOBS"] = str(max(1, min(8, jobs)))
    try:
        result = stages.run_platform_stage(
            vitis,
            workspace,
            xsa,
            sha256_file(xsa)[:16],
            vitis_version=vitis_version,
        )
    finally:
        os.environ.pop("VITIS_BUILD_JOBS", None)
    if not isinstance(result, dict) or result.get("build_status") != "SUCCESS":
        raise BackendError("Vitis platform stage did not report SUCCESS")
    snapshots = OUTPUT_DIR / "vitis-result"
    snapshots.mkdir(parents=True, exist_ok=True)
    for key in ("fatfs_xilffs_log", "vitis_log"):
        if key in result["artifacts"]:
            source = _artifact_from_result(result, key)
            destination = snapshots / source.name
            _copy_atomic(source, destination)
            result["artifacts"][key] = {"path": str(destination.resolve()), "sha256": sha256_file(destination)}
    result["incremental_workspace"] = str(workspace)
    sources = {key: _artifact_from_result(result, key) for key in ("xpfm", "fsbl_elf", "ps7_init_tcl")}
    published = _publish("platform", sources)
    return {"build_status": "SUCCESS", "result": result, "published": published}


def _artifact_from_result(result: Mapping[str, Any], key: str) -> Path:
    artifacts = result.get("artifacts")
    item = artifacts.get(key) if isinstance(artifacts, Mapping) else None
    path = item.get("path") if isinstance(item, Mapping) else None
    expected = item.get("sha256") if isinstance(item, Mapping) else None
    if not isinstance(path, str) or not isinstance(expected, str):
        raise BackendError(f"stage result does not contain artifact {key!r}")
    source = _require_file(Path(path), f"stage result artifact {key}")
    try:
        source.relative_to(ROOT.resolve())
    except ValueError as exc:
        raise BackendError(f"stage result artifact escapes project root: {source}") from exc
    if sha256_file(source) != expected:
        raise BackendError(f"stage result artifact hash changed: {key}")
    return source


def _require_published_match(source: Path, filename: str) -> None:
    owner = "app" if filename == "app.elf" else "platform"
    published = _require_file(_dependency_file(owner, f"artifacts/{filename}"), f"published {filename}")
    if sha256_file(source) != sha256_file(published):
        raise BackendError(f"backend artifact does not match published {filename}")


def _app(vitis: Path, jobs: int) -> dict[str, Any]:
    _check_hw_contract()
    platform = _read_backend_state("platform")
    xpfm = _artifact_from_result(platform["result"], "xpfm")
    _require_published_match(xpfm, "platform.xpfm")
    template, domain = _parse_app_yaml()
    stages = _vitis_module()
    # Ninja embeds absolute paths. Keep one persistent workspace for this
    # platform/toolchain, then snapshot outputs into each immutable Flow run.
    project_output = Path(os.environ.get("FPGA_FLOW_PROJECT_OUTPUT_DIR", str(ROOT / "build/fpga-flow")))
    cache_identity = {"platform": sha256_file(xpfm),
        "vitis": str(vitis.expanduser().resolve()), "domain": domain,
        "template": template}
    cache_key = hashlib.sha256(json.dumps(cache_identity, sort_keys=True).encode()).hexdigest()[:24]
    cache_workspace = project_output / "cache/vitis-app" / cache_key
    os.environ["VITIS_BUILD_JOBS"] = str(max(1, min(8, jobs)))
    try:
        result = stages.run_app_stage(
            vitis,
            cache_workspace,
            xpfm,
            ROOT / "src/ps/app/src",
            template,
            domain,
            sha256_file(xpfm)[:16],
        )
    finally:
        os.environ.pop("VITIS_BUILD_JOBS", None)
    if not isinstance(result, dict) or result.get("build_status") != "SUCCESS":
        raise BackendError("Vitis application stage did not report SUCCESS")
    snapshots = OUTPUT_DIR / "vitis-result"
    snapshots.mkdir(parents=True, exist_ok=True)
    for key, item in result["artifacts"].items():
        source = _artifact_from_result(result, key)
        destination = snapshots / source.name
        _copy_atomic(source, destination)
        item["path"] = str(destination.resolve())
        item["sha256"] = sha256_file(destination)
    result["incremental_workspace"] = str(cache_workspace)
    published = _publish("app", {"app_elf": _artifact_from_result(result, "app_elf")})
    return {"build_status": "SUCCESS", "result": result, "published": published}


def _boot(vitis: Path, jobs: int) -> dict[str, Any]:
    del jobs
    platform = _read_backend_state("platform")
    app = _read_backend_state("app")
    fsbl = _artifact_from_result(platform["result"], "fsbl_elf")
    bitstream = _require_file(_dependency_file("hardware", "artifacts/bitstream.bit"), "published bitstream")
    app_elf = _artifact_from_result(app["result"], "app_elf")
    _require_published_match(fsbl, "fsbl.elf")
    _require_published_match(app_elf, "app.elf")
    stages = _vitis_module()
    bootgen = vitis.parent / "bootgen"
    result = stages.run_boot_stage(
        bootgen,
        OUTPUT_DIR / "vitis" / f"boot-{sha256_file(app_elf)[:16]}",
        fsbl,
        bitstream,
        app_elf,
        sha256_file(app_elf)[:16],
    )
    if not isinstance(result, dict) or result.get("build_status") != "SUCCESS":
        raise BackendError("Bootgen stage did not report SUCCESS")
    published = _publish("boot", {"boot_bin": _artifact_from_result(result, "boot_bin")})
    return {"build_status": "SUCCESS", "result": result, "published": published}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", choices=tuple(STAGE_ARTIFACTS), required=True)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--vivado", type=Path, default=Path(
        os.environ.get("VIVADO_BIN", "/tools/AMDDesignTools/2025.2.1/Vivado/bin/vivado")
    ))
    parser.add_argument("--vitis", type=Path, default=Path(
        os.environ.get("VITIS_BIN", "/tools/AMDDesignTools/2025.2.1/Vitis/bin/vitis")
    ))
    parser.add_argument("--experiment-1080p60", action="store_true")
    args = parser.parse_args()
    if not 1 <= args.jobs <= 8:
        parser.error("--jobs must be between 1 and 8")
    try:
        if args.stage == "hardware":
            stage = hardware_preflight()
            result = _hardware(args.vivado, args.jobs, args.experiment_1080p60)
        elif args.stage == "platform":
            result = _platform(args.vitis, args.jobs)
        elif args.stage == "app":
            result = _app(args.vitis, args.jobs)
        else:
            result = _boot(args.vitis, args.jobs)
        _write_backend_state(args.stage, result.get("result", result), result.get("published", {}))
        if args.stage == "hardware":
            print("GBA_SIGNOFF_SHA256=" + signoff_digest(signoff_hashes(ROOT, OUTPUT_DIR, stage)), flush=True)
        print(f"FPGA_FLOW_ARTIFACT stage={args.stage} " + json.dumps(result.get("published", {}), sort_keys=True))
        return 0
    except Exception as exc:
        print(f"FPGA_FLOW_STAGE_FAILED: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
