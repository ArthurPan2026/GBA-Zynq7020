from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import zipfile
from typing import Any, Mapping


def _read_json(path: Path) -> dict[str, Any] | None:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    return value if isinstance(value, dict) else None


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _component_identity(data: bytes) -> bytes:
    pattern = re.compile(
        rb"(<[A-Za-z_][\w.-]*:coreCreationDateTime\b[^>]*>).*?(</[A-Za-z_][\w.-]*:coreCreationDateTime\s*>)",
        re.DOTALL,
    )
    return pattern.sub(rb"\1__REPRODUCIBLE_CORE_TIME__\2", data, count=1)


def _same_package_metadata(old_bytes: bytes, new_bytes: bytes) -> bool:
    try:
        old, new = json.loads(old_bytes), json.loads(new_bytes)
        for key in ("schema_version", "canonical_source", "registered_canonical_sources", "toolchain", "tool"):
            if old.get(key) != new.get(key):
                return False
        old_files, new_files = old["package"]["files"], new["package"]["files"]
        return (set(old_files) == set(new_files)
                and {k:v for k,v in old_files.items() if k != "component.xml"}
                == {k:v for k,v in new_files.items() if k != "component.xml"})
    except (KeyError, TypeError, json.JSONDecodeError):
        return False


def _same_release_metadata(old_bytes: bytes, new_bytes: bytes) -> bool:
    try:
        old, new = json.loads(old_bytes), json.loads(new_bytes)
        for key in ("schema_version", "product", "version", "vlnv", "core_revision",
                    "vivado_version", "canonical_source_sha256"):
            if old.get(key) != new.get(key):
                return False
        # source_commit records package provenance. The canonical source tree SHA and
        # every packaged file hash below establish hardware identity independently.
        if not all(isinstance(item.get("source_commit"), str) and item["source_commit"].strip()
                   for item in (old, new)):
            return False
        old_files, new_files = old["package_files"], new["package_files"]
        if set(old_files) != set(new_files):
            return False
        stable = lambda files: {k:v for k,v in files.items()
                                if not k.endswith("/component.xml") and not k.endswith("/PACKAGE_METADATA.json")}
        return stable(old_files) == stable(new_files)
    except (KeyError, TypeError, json.JSONDecodeError):
        return False


def _workspace_import(root: Path, hardware_run_id: str):
    workspace_root = root / "build/fpga-flow/workspace"
    hardware_record = _read_json(root / "build/fpga-flow/runs" / hardware_run_id / "run.json")
    expected_metadata_hash = None
    if hardware_record:
        inputs = hardware_record.get("inputs", {})
        if isinstance(inputs, Mapping):
            expected_metadata_hash = inputs.get("ip-repo/embedded-video-ip/RELEASE-METADATA.json")
    direct_matches = []
    provenance_matches = []
    for path in workspace_root.rglob("run.json"):
        record = _read_json(path)
        if not record:
            continue
        nodes = record.get("nodes", {})
        if not isinstance(nodes, Mapping):
            continue
        import_node = nodes.get("import_canonical_release")
        if not isinstance(import_node, Mapping):
            continue
        archive_path = _release_archive(record, import_node)
        hardware_node = nodes.get("gba_hardware")
        if (isinstance(hardware_node, Mapping)
                and hardware_run_id in json.dumps(hardware_node, ensure_ascii=False)
                and archive_path is not None):
            direct_matches.append((path.parent.name, record, import_node))
            continue
        if expected_metadata_hash is None or archive_path is None:
            continue
        try:
            with zipfile.ZipFile(archive_path) as archive:
                metadata = archive.read("embedded-video-ip/RELEASE-METADATA.json")
        except (OSError, KeyError, zipfile.BadZipFile):
            continue
        if _sha256(metadata) == expected_metadata_hash:
            provenance_matches.append((path.parent.name, record, import_node))
    matches = direct_matches or provenance_matches
    return max(matches, key=lambda item: item[0]) if matches else None


def _release_archive(workspace: Mapping[str, Any], import_node: Mapping[str, Any]) -> Path | None:
    release, archives = import_node.get("release"), import_node.get("archives")
    projects = workspace.get("fingerprints", {}).get("projects", {})
    canonical = projects.get("embedded_video_ip", {}) if isinstance(projects, Mapping) else {}
    canonical_root = canonical.get("root") if isinstance(canonical, Mapping) else None
    ip = archives.get("ip") if isinstance(archives, Mapping) else None
    stage_id = release.get("release_stage_run_id") if isinstance(release, Mapping) else None
    filename = ip.get("filename") if isinstance(ip, Mapping) else None
    digest = ip.get("sha256") if isinstance(ip, Mapping) else None
    if not all(isinstance(v, str) for v in (canonical_root, stage_id, filename, digest)):
        return None
    root = Path(canonical_root)
    path = root / "build/fpga-flow/runs" / stage_id / "work/artifacts/releases" / filename
    try:
        path.resolve(strict=True).relative_to(root.resolve(strict=True))
    except (OSError, ValueError):
        return None
    return path if path.is_file() and _sha256(path.read_bytes()) == digest else None


def _package_identity_matches(root: Path, run_id: str) -> bool:
    associated = _workspace_import(root, run_id)
    if associated is None:
        return False
    _, workspace, import_node = associated
    archive_path = _release_archive(workspace, import_node)
    lock = _read_json(root / "ip-repo/embedded-video-ip-DEPENDENCY-LOCK.json")
    recorded_lock = import_node.get("dependency_lock")
    if archive_path is None or lock is None or not isinstance(recorded_lock, Mapping):
        return False
    identity = ("dependency", "version", "vlnv", "core_revision", "canonical_source_sha256", "vivado_version")
    if any(lock.get(key) != recorded_lock.get(key) for key in identity):
        return False
    current_root = root / "ip-repo/embedded-video-ip"
    prefix = "embedded-video-ip/"
    try:
        with zipfile.ZipFile(archive_path) as archive:
            old_files = {name[len(prefix):]: archive.read(name)
                         for name in archive.namelist()
                         if name.startswith(prefix) and not name.endswith("/")}
        current_files = {p.relative_to(current_root).as_posix(): p.read_bytes()
                         for p in current_root.rglob("*") if p.is_file() and not p.is_symlink()}
        if set(old_files) != set(current_files):
            return False
        for relative, old in old_files.items():
            current = current_files[relative]
            if relative == "ip_repo/ArthurPanFPGA/embedded_video_ip/component.xml":
                if _component_identity(old) != _component_identity(current):
                    return False
            elif relative == "ip_repo/ArthurPanFPGA/embedded_video_ip/PACKAGE_METADATA.json":
                if not _same_package_metadata(old, current):
                    return False
            elif relative == "RELEASE-METADATA.json":
                if not _same_release_metadata(old, current):
                    return False
            elif old != current:
                return False
    except (OSError, ValueError, zipfile.BadZipFile):
        return False
    return True


def _generated_hook(path: str) -> bool:
    return (path.startswith("build/fpga-flow/runs/")
            and "/vivado/hardware/implementation-hooks/" in path and path.endswith(".tcl"))


def _input_changes_allowed(old: Mapping[str, str], current: Mapping[str, str],
                           mutable_inputs: tuple[str, ...], package_ok: bool) -> bool:
    infrastructure = {"scripts/flow/fpga_flow_artifacts.py", "scripts/flow/hardware_artifact_reuse.py"}
    for path in set(old) | set(current):
        if old.get(path) == current.get(path):
            continue
        if path in mutable_inputs or path in infrastructure or _generated_hook(path):
            continue
        if path == "ip-repo/embedded-video-ip-DEPENDENCY-LOCK.json" and package_ok:
            continue
        if path.startswith("ip-repo/embedded-video-ip/") and package_ok:
            if (path.endswith("/component.xml") or path.endswith("/PACKAGE_METADATA.json")
                    or path.endswith("/RELEASE-METADATA.json") or path.endswith("/VERSION")):
                continue
        return False
    return True


def _check_current_qor(root: Path, reports: Path):
    if str(root) not in sys.path:
        sys.path.insert(0, str(root))
    from scripts.flow.incremental_build_cache import _drc_instances, _gate_details, load_policy
    drc = reports / "drc.rpt"
    rows = _drc_instances(drc)
    args = argparse.Namespace(
        timing_report=reports/"timing_summary.rpt", drc_report=drc,
        methodology_report=reports/"methodology.rpt", cdc_report=reports/"cdc.rpt",
        drc_errors=sum(row["severity"]=="Error" for row in rows),
        critical_warnings=sum(row["severity"]=="Critical Warning" for row in rows),
        pulse_report=reports/"pulse_width.rpt", bus_skew_report=reports/"bus_skew.rpt",
        hold_baseline_util=reports/"post-route/hold_util_before.rpt",
        hold_final_util=reports/"post-route/hold_util_after.rpt",
        hold_audit=reports/"post-route/hold_audit.tsv",
        valid_exceptions_report=reports/"post-route/valid_exceptions_after_cleanup.xdc",
        original_constraints_snapshot=reports/"post-route/original_timing_constraints.xdc",
        profile_scenarios_dir=reports/"post-route/profile-scenarios",
        experiment_1080p60=True, pre_route=False,
    )
    return _gate_details(args, load_policy(root/"scripts/flow/qor_policy.toml"))


def signoff_hashes(root: Path, work: Path, stage) -> dict[str, str]:
    """Use the same run-local outputs as FPGAFlow, including all four profiles."""
    hashes = {}
    for pattern in stage.outputs:
        relative = Path(pattern).relative_to("build/fpga-flow")
        files = list(work.glob(relative.as_posix()))
        if not files:
            raise ValueError(f"Missing hardware output: {relative}")
        for path in files:
            if path.is_symlink() or path.resolve(strict=True) != path or not path.is_file():
                raise ValueError(f"Unsafe hardware output: {path}")
            hashes[path.relative_to(root).as_posix()] = _sha256(path.read_bytes())
    return hashes


def signoff_digest(hashes: Mapping[str, str]) -> str:
    return _sha256(json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode())


def _verified_outputs(root, work, stage, record, stdout):
    hashes = signoff_hashes(root, work, stage)
    if record.get("status") == "succeeded":
        return hashes == record.get("outputs")
    # An inventory error happens *after* the backend succeeds. No published
    # output hashes exist for that case. Require our own pre-publication
    # digest in the log whose SHA-256 was recorded by the engine.
    if record.get("error_code") != "FLOW-PROJECT-INVENTORY":
        return False
    log = stdout.read_bytes()
    key = stdout.relative_to(root).as_posix()
    marker = f"GBA_SIGNOFF_SHA256={signoff_digest(hashes)}".encode()
    return (_sha256(log) == record.get("evidence", {}).get(key)
            and log.splitlines().count(marker) == 1)


def _same_recipe(record, stage):
    versions = json.loads(os.environ.get("FPGA_FLOW_TOOL_VERSIONS_JSON", "{}"))
    command = record.get("command", [])
    return (bool(versions.get("vivado")) and record.get("tool_versions") == versions
            and record.get("target") == os.environ.get("FPGA_FLOW_TARGET")
            and len(command) == len(stage.command)
            and [Path(item).name for item in command] == [Path(item).name for item in stage.command]
            and not os.environ.get("ZYNQ_GBA_INCREMENTAL_DCP"))


def find_reusable_hardware(root: Path, project_file: Path) -> dict[str, Any] | None:
    root = root.resolve(strict=True)
    if str(root) not in sys.path:
        sys.path.insert(0, str(root))
    api_path = os.environ.get("FPGA_FLOW_PYTHONPATH")
    if api_path:
        api_root = Path(api_path).resolve()
        if (api_root / "fpga_flow/__init__.py").is_file() and str(api_root) not in sys.path:
            sys.path.insert(0, str(api_root))
    try:
        from fpga_flow.config import load_profile
        from fpga_flow.engine import _stage_input_hashes
    except ModuleNotFoundError as exc:
        if exc.name == "fpga_flow" or (exc.name or "").startswith("fpga_flow."):
            return None
        raise

    profile = load_profile(project_file)
    stage = profile.stages["hardware"]
    current_inputs = _stage_input_hashes(profile, stage)
    for run_file in sorted((root/"build/fpga-flow/runs").glob("*/run.json"),
                           key=lambda path: path.parent.name, reverse=True):
        record = _read_json(run_file)
        if not record or record.get("stage") != "hardware":
            continue
        if record.get("status") not in {"succeeded", "failed"}:
            continue
        if record.get("status") == "failed" and record.get("error_code") != "FLOW-PROJECT-INVENTORY":
            continue
        if not _same_recipe(record, stage):
            continue
        run_id = str(record.get("run_id", ""))
        output_rel = record.get("output_root")
        if (not isinstance(output_rel, str) or run_id != run_file.parent.name
                or root/output_rel != run_file.parent/"work"):
            continue
        output_root = (root/output_rel).resolve(strict=False)
        try:
            output_root.relative_to(root)
        except ValueError:
            continue
        execution = _read_json(run_file.parent/"execution.json")
        stdout = run_file.parent/"stdout.log"
        if (not execution or execution.get("succeeded") is not True or not stdout.is_file()
                or "FPGA_FLOW_ARTIFACT stage=hardware" not in stdout.read_text(errors="replace")):
            continue
        backend = _read_json(output_root/"backend/hardware.json")
        if not backend or backend.get("result", {}).get("build_status") != "SUCCESS":
            continue
        reports = output_root/"vivado/hardware/reports"
        resume = output_root/"state/hardware_design_resume.json"
        bit = output_root/"artifacts/bitstream.bit"
        xsa = output_root/"artifacts/hardware.xsa"
        if not all(path.is_file() and not path.is_symlink() for path in (reports/"qor_gate.tsv", resume, bit, xsa)):
            continue
        # A standalone checkout has no workspace import. Require exact inputs
        # including BD, XCI, XPR, policy and constraints. Only the Python
        # publication/cache adapters can change without a new implementation.
        old = record.get("inputs", {})
        if not _input_changes_allowed(old, current_inputs, (), False):
            if (record["status"] != "succeeded" or not _package_identity_matches(root, run_id)
                    or not _input_changes_allowed(old, current_inputs, (), True)):
                continue
        try:
            if not _verified_outputs(root, output_root, stage, record, stdout):
                continue
            passed, details = _check_current_qor(root, reports)
        except (OSError, ValueError, KeyError):
            continue
        if not passed or not details.get("accepted"):
            continue
        try:
            with zipfile.ZipFile(xsa) as archive:
                bits = [name for name in archive.namelist() if name.lower().endswith(".bit")]
                if len(bits) != 1 or archive.read(bits[0]) != bit.read_bytes():
                    continue
        except (OSError, zipfile.BadZipFile):
            continue
        return {"run_id": run_id, "reports": reports, "resume_state": resume,
                "bitstream": bit, "xsa": xsa, "qor_details": details}
    return None


def materialize_reusable_hardware(reuse: Mapping[str, Any], output_dir: Path) -> None:
    reports = Path(reuse["reports"])
    destination = output_dir/"vivado/hardware/reports"
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(reports, destination, dirs_exist_ok=True)
    details = dict(reuse["qor_details"])
    encoded = json.dumps(details, ensure_ascii=False, sort_keys=True, indent=2)+"\n"
    gate_lines = (
        f"passed={int(bool(details.get('accepted')))}",
        f"wns_ns={details['timing']['wns_ns']}",
        f"tns_ns={details['timing']['tns_ns']}",
        f"whs_ns={details['timing']['whs_ns']}",
        f"ths_ns={details['timing']['ths_ns']}",
        f"drc_errors={len(details['drc']['drc_error_instances'])}",
        f"drc_errors_gate={len(details['drc']['drc_error_instances'])}",
        f"drc_errors_actual={len(details['drc']['drc_error_instances'])}",
        f"critical_warnings={len(details['drc']['critical_warning_instances'])}",
        f"policy_version={details['policy_version']}",
        "",
    )
    for folder in (destination, destination/"post-route"):
        (folder/"qor_gate_details.json").write_text(encoded, encoding="utf-8")
        (folder/"experiment_1080p60.json").write_text(encoded, encoding="utf-8")
        (folder/"qor_gate.tsv").write_text("\n".join(gate_lines), encoding="utf-8")
    for key, name in (("bitstream", "bitstream.bit"), ("xsa", "hardware.xsa")):
        source = Path(reuse[key])
        target = output_dir/"artifacts"/name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
    state_target = output_dir/"state/hardware_design_resume.json"
    state_target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(reuse["resume_state"], state_target)
