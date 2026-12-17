#!/usr/bin/env python3
"""Parse Vivado reports and enforce the GBA QoR margin policy."""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import sys
import tomllib
from pathlib import Path
from typing import Any


DEFAULT_POLICY = Path(__file__).with_name("qor_policy.toml")
SERIALIZER_MULTIPLIER = 54.0  # V2.1 holds M constant throughout DRP updates.
NUMBER = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)"


def load_policy(path: Path = DEFAULT_POLICY) -> dict[str, Any]:
    with path.open("rb") as stream:
        policy = tomllib.load(stream)
    required = ("timing", "drc", "hold_fix", "bus_skew", "pulse_width",
                "profiles", "methodology", "cdc", "bundled_gain")
    missing = [section for section in required if section not in policy]
    if missing:
        raise ValueError(f"QoR policy is missing sections: {', '.join(missing)}")
    for key in ("setup_wns_min_ns", "hold_whs_min_ns", "tns_abs_max_ns", "ths_abs_max_ns"):
        if key not in policy["timing"]:
            raise ValueError(f"QoR policy is missing timing.{key}")
    profiles = policy["profiles"]
    if len(profiles) != 4 or [int(item["id"]) for item in profiles] != [0, 1, 2, 3]:
        raise ValueError("QoR policy must define profile ids 0, 1, 2, and 3 in order")
    for profile in profiles:
        for key in ("name", "clock_prefix", "ref_pin", "ref_clock", "case_value",
                    "clkout0_divide_f", "clkout1_divide", "clkout2_divide",
                    "clkout3_divide", "pixel_clock_hz", "ref_period_ns", "h_total", "h_active",
                    "h_sync_start", "v_total", "v_active", "v_sync_start"):
            if key not in profile:
                raise ValueError(f"QoR profile {profile.get('id')} is missing {key}")
    if not policy["bus_skew"].get("required_constraints"):
        raise ValueError("QoR policy must name expected bus-skew constraints")
    if int(policy["bundled_gain"].get("expected_paths", 0)) != 17 or float(policy["bundled_gain"].get("max_delay_ns", 0.0)) <= 0:
        raise ValueError("QoR policy must define the 17-bit bundled gain path budget")
    return policy


def timing_metrics(report_path: Path) -> dict[str, float]:
    text = report_path.read_text(encoding="utf-8", errors="replace")
    start = text.find("Design Timing Summary")
    if start < 0:
        raise ValueError("missing Design Timing Summary")
    row_pattern = re.compile(
        rf"(?m)^\s*({NUMBER})\s+({NUMBER})\s+\d+\s+\d+\s+"
        rf"({NUMBER})\s+({NUMBER})\s+\d+\s+\d+\s+"
        rf"({NUMBER})\s+({NUMBER})\s+\d+\s+\d+\s*$"
    )
    match = row_pattern.search(text[start:])
    if match is None:
        raise ValueError("missing min_max WNS/TNS/WHS/THS summary row")
    wns, tns, whs, ths = (float(value) for value in match.groups()[:4])
    return {"wns_ns": wns, "tns_ns": tns, "whs_ns": whs, "ths_ns": ths}


def gate(
    report_path: Path,
    drc_errors: int,
    critical_warnings: int,
    pre_route: bool = False,
    policy: dict[str, Any] | None = None,
) -> tuple[bool, dict[str, float]]:
    del critical_warnings  # Exact critical-warning instances are checked from report_drc.
    policy = policy or load_policy()
    timing = timing_metrics(report_path)
    thresholds = policy["timing"]
    setup_pass = pre_route or (
        timing["wns_ns"] >= float(thresholds["setup_wns_min_ns"])
        and abs(timing["tns_ns"]) <= float(thresholds["tns_abs_max_ns"])
    )
    hold_pass = pre_route or (
        timing["whs_ns"] >= float(thresholds["hold_whs_min_ns"])
        and abs(timing["ths_ns"]) <= float(thresholds["ths_abs_max_ns"])
    )
    passed = setup_pass and hold_pass and drc_errors <= int(policy["drc"]["errors_max"])
    return passed, timing


def _pulse_rows(content: str) -> list[dict[str, Any]]:
    row_pattern = re.compile(
        rf"^\s*(Min Period|Max Period|Low Pulse Width|High Pulse Width|Max Skew)"
        rf"\s+\S+\s+(\S+)\s+\S+\s+({NUMBER})\s+({NUMBER})\s+({NUMBER})"
        rf"\s+\S+\s+(\S+)\s*$"
    )
    rows: list[dict[str, Any]] = []
    clock = ""
    check_prefix = ("Min Period", "Max Period", "Low Pulse Width", "High Pulse Width", "Max Skew")
    for line in content.splitlines():
        if line.strip().startswith("Clock Name:"):
            clock = line.split(":", 1)[1].strip()
            continue
        match = row_pattern.match(line)
        if match is None:
            if line.lstrip().startswith(check_prefix):
                raise ValueError(f"malformed pulse-width report row: {line.strip()}")
            continue
        rows.append({
            "clock": clock,
            "check_type": match.group(1),
            "lib_pin": match.group(2),
            "required_ns": float(match.group(3)),
            "actual_ns": float(match.group(4)),
            "slack_ns": float(match.group(5)),
            "endpoint": match.group(6),
        })
    return rows


def pulse_gate(
    path: Path,
    experiment: bool,
    policy: dict[str, Any] | None = None,
) -> tuple[bool, list[str]]:
    policy = policy or load_policy()
    content = path.read_text(encoding="utf-8", errors="replace")
    if "Pulse Width" not in content and "pulse width" not in content:
        raise ValueError("missing pulse width report header")
    exception = policy["pulse_width"]["exception"]
    expected_suffixes = set(exception["expected_endpoint_suffixes"])
    tolerance = float(exception["slack_tolerance_ns"])
    expected_slack = float(exception["slack_ns"])
    expected_clock = str(exception["clock"])
    expected_check = str(exception["check_type"])
    expected_pin = str(exception["lib_pin"])

    negative_rows = [row for row in _pulse_rows(content) if row["slack_ns"] < 0.0]
    violations = [
        f"{row['clock']} {row['check_type']} {row['lib_pin']} "
        f"{row['slack_ns']:.3f}ns {row['endpoint']}"
        for row in negative_rows
    ]
    if not experiment:
        return not negative_rows, violations

    matched_suffixes: list[str] = []
    all_expected = True
    for row in negative_rows:
        suffix = next((item for item in expected_suffixes if row["endpoint"].endswith(item)), None)
        if (
            row["clock"] != expected_clock
            or row["check_type"] != expected_check
            or row["lib_pin"] != expected_pin
            or suffix is None
            or abs(row["slack_ns"] - expected_slack) > tolerance
        ):
            all_expected = False
        else:
            matched_suffixes.append(suffix)
    exact_set = len(negative_rows) == len(expected_suffixes) and set(matched_suffixes) == expected_suffixes
    unique = len(matched_suffixes) == len(set(matched_suffixes))
    return all_expected and exact_set and unique, violations


def _bus_skew_constraint_sections(content: str) -> list[dict[str, Any]]:
    marker = "2. Bus Skew Report Per Constraint"
    if marker not in content:
        raise ValueError("missing Bus Skew Report Per Constraint")
    detail = content.split(marker, 1)[1]
    matches = list(re.finditer(r"(?m)^Id:\s*(\d+)\s*$", detail))
    sections: list[dict[str, Any]] = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(detail)
        section = detail[match.end():end]
        endpoints_match = re.search(r"(?m)^Endpoints:\s*(\d+)\s*$", section)
        if endpoints_match is None:
            raise ValueError(f"bus-skew constraint {match.group(1)} has no endpoint count")
        requirement_match = re.search(rf"(?m)^Requirement:\s*({NUMBER})ns\s*$", section)
        if requirement_match is None:
            raise ValueError(f"bus-skew constraint {match.group(1)} has no requirement value")
        met = [float(value) for value in re.findall(rf"Slack \(MET\)\s*:\s*({NUMBER})ns", section)]
        violated = [float(value) for value in re.findall(rf"Slack \(VIOLATED\)\s*:\s*({NUMBER})ns", section)]
        sections.append({
            "id": int(match.group(1)),
            "text": section,
            "endpoints": int(endpoints_match.group(1)),
            "requirement_ns": float(requirement_match.group(1)),
            "met_slacks_ns": met,
            "violated_slacks_ns": violated,
        })
    if not sections:
        raise ValueError("bus-skew report contains no per-constraint records")
    return sections


def bus_skew_gate(
    path: Path,
    policy: dict[str, Any] | None = None,
) -> tuple[bool, dict[str, Any]]:
    policy = policy or load_policy()
    content = path.read_text(encoding="utf-8", errors="replace")
    if "Bus Skew Report Summary" not in content:
        raise ValueError("missing bus skew report summary")
    sections = _bus_skew_constraint_sections(content)
    checks: list[dict[str, Any]] = []
    passed = not any(section["violated_slacks_ns"] for section in sections)
    for expected in policy["bus_skew"]["required_constraints"]:
        from_pattern = re.compile(str(expected["from_regex"]))
        to_pattern = re.compile(str(expected["to_regex"]))
        matching = [
            section for section in sections
            if from_pattern.search(section["text"]) and to_pattern.search(section["text"])
        ]
        if len(matching) != 1:
            checks.append({
                "name": expected["name"],
                "matched_constraints": len(matching),
                "passed": False,
                "reason": "expected exactly one matching constraint",
            })
            passed = False
            continue
        section = matching[0]
        min_endpoints = int(expected["min_endpoints"])
        min_met_paths = int(expected["min_met_paths"])
        min_slack = float(expected.get("min_met_slack_ns", 0.0))
        expected_requirement = float(policy["bus_skew"]["required_skew_ns"])
        requirement_ok = abs(section["requirement_ns"] - expected_requirement) <= 0.001
        check_passed = (
            requirement_ok
            and section["endpoints"] >= min_endpoints
            and len(section["met_slacks_ns"]) >= min_met_paths
            and all(value >= min_slack for value in section["met_slacks_ns"])
            and not section["violated_slacks_ns"]
        )
        checks.append({
            "name": expected["name"],
            "constraint_id": section["id"],
            "endpoints": section["endpoints"],
            "requirement_ns": section["requirement_ns"],
            "met_paths": len(section["met_slacks_ns"]),
            "met_slacks_ns": section["met_slacks_ns"],
            "violated_slacks_ns": section["violated_slacks_ns"],
            "passed": check_passed,
        })
        passed = passed and check_passed
    details = {
        "constraints": checks,
        "all_report_met_slacks_ns": [
            value for section in sections for value in section["met_slacks_ns"]
        ],
        "violated_slacks_ns": [
            value for section in sections for value in section["violated_slacks_ns"]
        ],
    }
    return passed, details


def utilization_metrics(path: Path) -> dict[str, int]:
    content = path.read_text(encoding="utf-8", errors="replace")
    lut_matches = re.findall(r"(?mi)^\|\s*Slice LUTs\s*\|\s*([\d,]+)", content)
    bram_matches = re.findall(r"(?mi)^\|\s*Block RAM Tile\s*\|\s*([\d,]+)", content)
    if not lut_matches:
        raise ValueError(f"missing Slice LUTs resource row in {path}")
    if not bram_matches:
        raise ValueError(f"missing Block RAM Tile resource row in {path}")
    return {
        "slice_luts": int(lut_matches[0].replace(",", "")),
        "block_ram_tiles": int(bram_matches[0].replace(",", "")),
    }


def hold_resource_gate(
    before_path: Path,
    after_path: Path,
    policy: dict[str, Any] | None = None,
) -> tuple[bool, dict[str, int]]:
    policy = policy or load_policy()
    before = utilization_metrics(before_path)
    after = utilization_metrics(after_path)
    lut_delta = after["slice_luts"] - before["slice_luts"]
    bram_delta = after["block_ram_tiles"] - before["block_ram_tiles"]
    limits = policy["hold_fix"]
    passed = (
        lut_delta <= int(limits["max_lut_delta"])
        and bram_delta <= int(limits["max_bram_tile_delta"])
    )
    return passed, {
        "baseline_slice_luts": before["slice_luts"],
        "final_slice_luts": after["slice_luts"],
        "slice_lut_delta": lut_delta,
        "baseline_block_ram_tiles": before["block_ram_tiles"],
        "final_block_ram_tiles": after["block_ram_tiles"],
        "block_ram_tile_delta": bram_delta,
    }


def _read_key_values(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.strip() or "=" not in line:
            continue
        key, value = line.split("=", 1)
        result[key.strip()] = value.strip()
    return result


def hold_cleanup_gate(
    audit_path: Path,
    valid_exceptions_path: Path,
    original_constraints_snapshot: Path,
    policy: dict[str, Any] | None = None,
) -> tuple[bool, dict[str, Any]]:
    policy = policy or load_policy()
    audit = _read_key_values(audit_path)
    required = (
        "policy_version",
        "cleanup_complete",
        "original_constraint_snapshot_written",
        "original_constraint_snapshot_reloaded",
        "temporary_constraint_count",
        "applied_constraint_count",
        "path_segmentation_count",
        "temporary_constraints_remaining",
        "cleanup_timed_path_count",
    )
    missing = [key for key in required if key not in audit]
    if missing:
        raise ValueError(f"hold cleanup audit is missing: {', '.join(missing)}")
    values = {key: int(audit[key]) for key in required}
    snapshot_text = original_constraints_snapshot.read_text(
        encoding="utf-8", errors="replace"
    )
    snapshot_sha256 = hashlib.sha256(original_constraints_snapshot.read_bytes()).hexdigest()
    recorded_sha256 = audit.get("original_constraints_sha256", "")
    exception_text = valid_exceptions_path.read_text(encoding="utf-8", errors="replace")
    has_min_delay = re.search(r"(?im)^\s*set_min_delay\b", exception_text) is not None
    snapshot_has_min_delay = re.search(r"(?im)^\s*set_min_delay\b", snapshot_text) is not None
    passed = (
        values["policy_version"] == int(policy["policy"]["version"])
        and values["cleanup_complete"] == 1
        and values["original_constraint_snapshot_written"] == 1
        and values["original_constraint_snapshot_reloaded"] == 1
        and len(snapshot_text.strip()) > 0
        and recorded_sha256 == snapshot_sha256
        and not snapshot_has_min_delay
        and values["temporary_constraint_count"] == values["applied_constraint_count"]
        and values["path_segmentation_count"] == 0
        and values["temporary_constraints_remaining"] == 0
        and values["cleanup_timed_path_count"] == values["temporary_constraint_count"]
        and not has_min_delay
    )
    values["valid_exceptions_contains_min_delay"] = int(has_min_delay)
    values["original_snapshot_contains_min_delay"] = int(snapshot_has_min_delay)
    values["original_snapshot_sha256_matches_audit"] = int(recorded_sha256 == snapshot_sha256)
    return passed, values


def _drc_instances(path: Path) -> list[dict[str, Any]]:
    content = path.read_text(encoding="utf-8", errors="replace")
    headers = list(re.finditer(
        r"(?m)^([A-Z][A-Z0-9-]*)#([0-9]+)\s+(Critical Warning|Warning|Error)\s*$",
        content,
    ))
    if not headers:
        raise ValueError("DRC report contains no detailed rule instances")
    rows: list[dict[str, Any]] = []
    for index, match in enumerate(headers):
        end = headers[index + 1].start() if index + 1 < len(headers) else len(content)
        rows.append({
            "check": match.group(1),
            "instance": int(match.group(2)),
            "severity": match.group(3),
            "text": content[match.end():end],
        })
    return rows


def drc_report_gate(
    path: Path,
    drc_errors: int,
    critical_warnings: int,
    policy: dict[str, Any] | None = None,
    expected_timing1: list[str] | None = None,
) -> tuple[bool, dict[str, Any]]:
    policy = policy or load_policy()
    rows = _drc_instances(path)
    errors = [row for row in rows if row["severity"] == "Error"]
    critical = [row for row in rows if row["severity"] == "Critical Warning"]
    if len(errors) != drc_errors or len(critical) != critical_warnings:
        raise ValueError(
            "DRC report detail count does not match Vivado counts: "
            f"errors={len(errors)}/{drc_errors}, critical={len(critical)}/{critical_warnings}"
        )

    expected_timing1_set = set([] if expected_timing1 is None else expected_timing1)
    timing1_names: list[str] = []
    unexpected_critical: list[str] = []
    for row in critical:
        if row["check"] != "TIMING-1":
            unexpected_critical.append(f"{row['check']}#{row['instance']}")
            continue
        match = re.search(r"Invalid clock waveform for clock ([A-Za-z0-9_]+)", row["text"])
        if match is None:
            raise ValueError(f"TIMING-1 instance {row['instance']} has no clock name")
        timing1_names.append(match.group(1))

    exact_timing1 = (
        len(timing1_names) == len(expected_timing1_set)
        and set(timing1_names) == expected_timing1_set
        and len(timing1_names) == len(set(timing1_names))
    )
    reqp_rows = [
        row for row in rows
        if row["check"] == "REQP-1577" and row["severity"] == "Warning"
    ]
    reqp_outputs: list[str] = []
    for row in reqp_rows:
        match = re.search(r"(serializer_mmcm/CLKOUT[0-6])\s+pin", row["text"])
        if match is None:
            raise ValueError(f"REQP-1577 instance {row['instance']} has no serializer output pin")
        reqp_outputs.append(match.group(1))
    expected_reqp = set(policy["drc"]["expected_reqp_1577_outputs"])
    exact_reqp = (
        len(reqp_outputs) == len(expected_reqp)
        and set(reqp_outputs) == expected_reqp
        and len(reqp_outputs) == len(set(reqp_outputs))
    )
    passed = (
        len(errors) <= int(policy["drc"]["errors_max"])
        and not unexpected_critical
        and exact_timing1
        and exact_reqp
    )
    return passed, {
        "drc_error_instances": [f"{row['check']}#{row['instance']}" for row in errors],
        "critical_warning_instances": [f"{row['check']}#{row['instance']}" for row in critical],
        "timing1_clocks": timing1_names,
        "expected_timing1_clocks": sorted(expected_timing1_set),
        "unexpected_critical_warnings": unexpected_critical,
        "reqp_1577_outputs": reqp_outputs,
        "expected_reqp_1577_outputs": sorted(expected_reqp),
        "passed": passed,
    }


def methodology_rule_counts(path: Path) -> dict[str, int]:
    content = path.read_text(encoding="utf-8", errors="replace")
    counts: dict[str, int] = {}
    pattern = re.compile(
        r"(?m)^\|\s*([A-Z][A-Z0-9-]*)\s*\|\s*"
        r"(?:Critical Warning|Warning|Error|Info)\s*\|.*\|\s*([0-9]+)\s*\|$"
    )
    for match in pattern.finditer(content):
        counts[match.group(1)] = int(match.group(2))
    if not counts:
        raise ValueError("methodology report contains no rule summary table")
    return counts


def methodology_timing1_clock_names(path: Path) -> list[str]:
    content = path.read_text(encoding="utf-8", errors="replace")
    return re.findall(
        r"(?m)^Invalid clock waveform for clock ([A-Za-z0-9_]+)\b",
        content,
    )


def methodology_gate(
    path: Path,
    rule_ids: list[str],
    expected_counts: dict[str, int] | None = None,
    expected_timing1_clocks: list[str] | None = None,
) -> tuple[bool, dict[str, Any]]:
    counts = methodology_rule_counts(path)
    details: dict[str, Any] = {rule_id: counts.get(rule_id, 0) for rule_id in rule_ids}
    expected = {str(rule): int(value) for rule, value in (expected_counts or {}).items()}
    details.update({rule: counts.get(rule, 0) for rule in expected})
    zero_ok = all(details[rule_id] == 0 for rule_id in rule_ids)
    expected_ok = all(details[rule] == value for rule, value in expected.items())
    timing1_ok = True
    if expected_timing1_clocks is not None:
        timing1_names = methodology_timing1_clock_names(path)
        expected_names = set(expected_timing1_clocks)
        details["TIMING-1 clocks"] = timing1_names
        details["TIMING-1 expected clocks"] = sorted(expected_names)
        timing1_ok = (
            counts.get("TIMING-1", 0) == len(expected_names)
            and len(timing1_names) == len(expected_names)
            and set(timing1_names) == expected_names
            and len(timing1_names) == len(set(timing1_names))
        )
    return zero_ok and expected_ok and timing1_ok, details


def cdc_rule_counts(path: Path) -> dict[str, dict[str, int]]:
    content = path.read_text(encoding="utf-8", errors="replace")
    counts: dict[str, dict[str, int]] = {}
    pattern = re.compile(r"(?m)^\s*(CDC-[0-9]+)\s+(Critical|Warning|Info)\s+([0-9]+)\b")
    for match in pattern.finditer(content):
        counts.setdefault(match.group(1), {})[match.group(2)] = int(match.group(3))
    if not counts:
        raise ValueError("CDC report contains no rule summary table")
    return counts


def gray_pointer_cdc_path_counts(path: Path, policy: dict[str, Any]) -> dict[str, Any]:
    content = path.read_text(encoding="utf-8", errors="replace")
    row_pattern = re.compile(
        r"^\s*\d+\s+CDC-6\s+Warning\s+Multi-bit synchronized with ASYNC_REG property"
        r"\s+2\s+Max Delay Datapath Only\s+(\S+)\s+(\S+)\s*$"
    )
    rows = []
    src_clock = dst_clock = ""
    for line in content.splitlines():
        if line.startswith("Source Clock:"):
            src_clock, dst_clock = line.partition(":")[2].strip(), ""
        elif line.startswith("Destination Clock:"):
            dst_clock = line.partition(":")[2].strip()
        elif "u_audio_fifo/" in line and "gray" in line and "CDC-" in line:
            # Other CDC-6 rows (gain and profile transfers) are not FIFO pointers.
            match = row_pattern.fullmatch(line)
            rows.append((*(match.groups() if match else (line.strip(), "")), src_clock, dst_clock))
    spec = policy["cdc"]["gray_pointer_paths"]
    patterns = {
        "read": (re.compile(str(spec["read_source_regex"])), re.compile(str(spec["read_destination_regex"]))),
        "write": (re.compile(str(spec["write_source_regex"])), re.compile(str(spec["write_destination_regex"]))),
    }
    counts = {"read": 0, "write": 0}
    unexpected: list[dict[str, str]] = []
    pairs = {"read": [], "write": []}
    for source, destination, source_clock, destination_clock in rows:
        matched = False
        for direction, (source_pattern, destination_pattern) in patterns.items():
            if source_pattern.search(source) and destination_pattern.search(destination):
                counts[direction] += 1
                pairs[direction].append((source_clock, destination_clock))
                matched = True
                break
        if not matched:
            unexpected.append({"source": source, "destination": destination})
    return {**counts, "unexpected": unexpected, "matched_rows": len(rows), "pairs": pairs}


def _exact_audio_crossings(gray_paths: dict[str, Any], pixels: list[str]) -> bool:
    # Reject duplicate clock pairs even when read/write totals are correct.
    return (
        sorted(gray_paths["pairs"]["read"]) == sorted((pixel, "clk_fpga_1") for pixel in pixels)
        and sorted(gray_paths["pairs"]["write"]) == sorted(("clk_fpga_1", pixel) for pixel in pixels)
    )


def combined_cdc_gate(path: Path, policy: dict[str, Any] | None = None) -> tuple[bool, dict[str, Any]]:
    policy = policy or load_policy()
    counts = cdc_rule_counts(path)
    expected = policy["cdc"]["combined_critical_counts"]
    actual_critical = {
        rule: values.get("Critical", 0) for rule, values in counts.items()
        if values.get("Critical", 0) > 0
    }
    expected_critical = {str(rule): int(value) for rule, value in expected.items() if int(value) > 0}
    counts_match = all(
        counts.get(rule, {}).get("Critical", 0) == int(value)
        for rule, value in expected.items()
    ) and actual_critical == expected_critical
    gray_paths = gray_pointer_cdc_path_counts(path, policy)
    per_direction = int(policy["cdc"]["gray_pointer_paths"]["combined_per_direction"])
    gray_paths_ok = (
        gray_paths["read"] == per_direction
        and gray_paths["write"] == per_direction
        and not gray_paths["unexpected"]
        and gray_paths["matched_rows"] == per_direction * 2
        and _exact_audio_crossings(gray_paths, [
            clock.removesuffix("_serdes") + "_pixel"
            for clock in policy["methodology"]["expected_dynamic_timing1_clocks"]
        ])
    )
    passed = counts_match and gray_paths_ok
    return passed, {
        "critical_counts": actual_critical,
        "expected_critical_counts": expected_critical,
        "gray_pointer_paths": gray_paths,
        "expected_gray_pointer_paths_per_direction": per_direction,
        "passed": passed,
    }


def _expected_serializer_data_endpoints() -> set[str]:
    endpoints = {
        f"u_data{lane}_serdes/serializer_master/D{bit}"
        for lane in range(3)
        for bit in range(1, 9)
    }
    endpoints.update(
        f"u_data{lane}_serdes/serializer_slave/D{bit}"
        for lane in range(3)
        for bit in (3, 4)
    )
    return endpoints


def _serializer_data_path_evidence(path: Path) -> tuple[bool, dict[str, Any]]:
    expected = _expected_serializer_data_endpoints()
    endpoints: dict[str, dict[str, float]] = {"setup": {}, "hold": {}}
    malformed: list[str] = []
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    if not lines or lines[0] != "kind\tendpoint\tslack_ns":
        malformed.append("missing or invalid TSV header")
    for line_number, line in enumerate(lines[1:], start=2):
        if not line:
            continue
        fields = line.split("\t")
        if len(fields) != 3 or fields[0] not in endpoints:
            malformed.append(f"invalid row {line_number}")
            continue
        kind, endpoint, raw_slack = fields
        suffix = next(
            (item for item in expected if endpoint == item or endpoint.endswith("/" + item)),
            None,
        )
        if suffix is None:
            malformed.append(f"unexpected endpoint {endpoint}")
            continue
        try:
            slack = float(raw_slack)
        except ValueError:
            malformed.append(f"nonnumeric slack at {endpoint}")
            continue
        if not math.isfinite(slack):
            malformed.append(f"nonfinite slack at {endpoint}")
            continue
        if suffix in endpoints[kind]:
            malformed.append(f"duplicate {kind} endpoint {endpoint}")
            continue
        endpoints[kind][suffix] = slack
    setup_set = set(endpoints["setup"])
    hold_set = set(endpoints["hold"])
    details = {
        "expected_endpoint_count": len(expected),
        "setup_path_count": len(endpoints["setup"]),
        "hold_path_count": len(endpoints["hold"]),
        "setup_missing": sorted(expected - setup_set),
        "setup_extra": sorted(setup_set - expected),
        "hold_missing": sorted(expected - hold_set),
        "hold_extra": sorted(hold_set - expected),
        "setup_wns_ns": min(endpoints["setup"].values()) if endpoints["setup"] else -999999.0,
        "hold_whs_ns": min(endpoints["hold"].values()) if endpoints["hold"] else -999999.0,
        "malformed_rows": malformed,
    }
    passed = (
        len(expected) == 30
        and setup_set == expected
        and hold_set == expected
        and not malformed
    )
    details["passed"] = passed
    return passed, details


def _profile_scenarios_gate(directory: Path, policy: dict[str, Any]) -> tuple[bool, dict[str, Any]]:
    results: dict[str, Any] = {}
    passed = True
    for profile in policy["profiles"]:
        name = str(profile["name"])
        mode_dir = directory / name
        required = {
            "timing": mode_dir / "timing_summary.rpt",
            "profile_metrics": mode_dir / "profile_timing_metrics.tsv",
            "profile_config": mode_dir / "profile_config.tsv",
            "clock_map": mode_dir / "profile_clock_map.tsv",
            "drc": mode_dir / "drc.rpt",
            "methodology": mode_dir / "methodology.rpt",
            "cdc": mode_dir / "cdc.rpt",
            "bus_skew": mode_dir / "bus_skew.rpt",
            "clocks": mode_dir / "clocks.rpt",
            "clock_interaction": mode_dir / "clock_interaction.rpt",
            "serializer_paths": mode_dir / "serializer_data_paths.tsv",
        }
        missing = [str(path) for path in required.values() if not path.is_file()]
        if missing:
            raise ValueError(f"{name} static timing scenario is missing reports: {', '.join(missing)}")
        config_values = _read_key_values(required["profile_config"])
        expected_config = {
            "profile_id": str(profile["id"]),
            "profile_name": str(profile["name"]),
            "clock_prefix": str(profile["clock_prefix"]),
            "ref_pin": str(profile["ref_pin"]),
            "ref_clock": str(profile["ref_clock"]),
            "ref_period_ns": str(profile["ref_period_ns"]),
            "case_value": str(profile["case_value"]),
            "clkout0_divide_f": str(profile["clkout0_divide_f"]),
            "clkout1_divide": str(profile["clkout1_divide"]),
            "clkout2_divide": str(profile["clkout2_divide"]),
            "clkout3_divide": str(profile["clkout3_divide"]),
        }
        config_ok = all(config_values.get(key) == value for key, value in expected_config.items())
        clock_map = _read_key_values(required["clock_map"])
        expected_periods = {
            "serial": float(profile["ref_period_ns"]) * float(profile["clkout0_divide_f"]) / SERIALIZER_MULTIPLIER,
            "serdes": float(profile["ref_period_ns"]) * int(profile["clkout1_divide"]) / SERIALIZER_MULTIPLIER,
            "pixel": float(profile["ref_period_ns"]) * int(profile["clkout2_divide"]) / SERIALIZER_MULTIPLIER,
            "monitor": float(profile["ref_period_ns"]) * int(profile["clkout3_divide"]) / SERIALIZER_MULTIPLIER,
        }
        clock_periods: dict[str, float] = {}
        clock_map_ok = True
        for suffix, expected_period in expected_periods.items():
            name_key = f"{suffix}_clock_name"
            period_key = f"{suffix}_period_ns"
            if name_key not in clock_map or period_key not in clock_map:
                clock_map_ok = False
                continue
            clock_period = float(clock_map[period_key])
            clock_periods[suffix] = clock_period
            if abs(clock_period - expected_period) > 0.003:
                clock_map_ok = False
        clock_names = [clock_map.get(f"{suffix}_clock_name", "") for suffix in expected_periods]
        if any(not name for name in clock_names) or len(set(clock_names)) != 4:
            clock_map_ok = False
        metric_values = _read_key_values(required["profile_metrics"])
        metric_keys = (
            "setup_wns_ns", "setup_tns_ns", "setup_fail_count",
            "hold_whs_ns", "hold_ths_ns", "hold_fail_count",
            "setup_path_count", "hold_path_count",
            "serializer_data_setup_wns_ns", "serializer_data_hold_whs_ns",
            "serializer_data_setup_path_count", "serializer_data_hold_path_count",
            "serializer_data_ignored_setup_count", "serializer_data_ignored_hold_count",
            "gain_bundle_path_count", "gain_bundle_wns_ns",
            "gain_bundle_requirement_ns", "gain_bundle_ignored_count",
        )
        missing_metrics = [key for key in metric_keys if key not in metric_values]
        if missing_metrics:
            raise ValueError(f"{name} profile metrics are missing: {', '.join(missing_metrics)}")
        timing = {
            "wns_ns": float(metric_values["setup_wns_ns"]),
            "tns_ns": float(metric_values["setup_tns_ns"]),
            "whs_ns": float(metric_values["hold_whs_ns"]),
            "ths_ns": float(metric_values["hold_ths_ns"]),
        }
        thresholds = policy["timing"]
        serializer_evidence_ok, serializer_evidence = _serializer_data_path_evidence(
            required["serializer_paths"]
        )
        serializer_setup_wns = float(metric_values["serializer_data_setup_wns_ns"])
        serializer_hold_whs = float(metric_values["serializer_data_hold_whs_ns"])
        serializer_counts_ok = (
            int(metric_values["serializer_data_setup_path_count"]) == serializer_evidence["setup_path_count"]
            and int(metric_values["serializer_data_hold_path_count"]) == serializer_evidence["hold_path_count"]
            and serializer_evidence["setup_path_count"] == serializer_evidence["expected_endpoint_count"]
            and serializer_evidence["hold_path_count"] == serializer_evidence["expected_endpoint_count"]
        )
        serializer_metrics_match = (
            abs(serializer_setup_wns - float(serializer_evidence["setup_wns_ns"])) <= 0.001
            and abs(serializer_hold_whs - float(serializer_evidence["hold_whs_ns"])) <= 0.001
        )
        serializer_ignored_ok = (
            int(metric_values["serializer_data_ignored_setup_count"]) == 0
            and int(metric_values["serializer_data_ignored_hold_count"]) == 0
        )
        serializer_data_timing_ok = (
            serializer_evidence_ok
            and serializer_counts_ok
            and serializer_metrics_match
            and serializer_ignored_ok
            and serializer_setup_wns >= float(thresholds["setup_wns_min_ns"])
            and serializer_hold_whs >= float(thresholds["hold_whs_min_ns"])
        )
        gain_bundle_policy = policy["bundled_gain"]
        gain_bundle_path_count = int(metric_values["gain_bundle_path_count"])
        gain_bundle_wns = float(metric_values["gain_bundle_wns_ns"])
        gain_bundle_requirement = float(metric_values["gain_bundle_requirement_ns"])
        gain_bundle_ignored = int(metric_values["gain_bundle_ignored_count"])
        gain_bundle_timing_ok = (
            gain_bundle_path_count == int(gain_bundle_policy["expected_paths"])
            and gain_bundle_ignored == 0
            and gain_bundle_wns >= float(gain_bundle_policy["minimum_slack_ns"])
            and abs(gain_bundle_requirement - float(gain_bundle_policy["max_delay_ns"])) <= 0.001
        )
        timing_ok = (
            timing["wns_ns"] >= float(thresholds["setup_wns_min_ns"])
            and timing["whs_ns"] >= float(thresholds["hold_whs_min_ns"])
            and abs(timing["tns_ns"]) <= float(thresholds["tns_abs_max_ns"])
            and abs(timing["ths_ns"]) <= float(thresholds["ths_abs_max_ns"])
            and int(metric_values["setup_fail_count"]) == 0
            and int(metric_values["hold_fail_count"]) == 0
        )
        inactive_timing1 = []
        critical_count = sum(
            row["severity"] == "Critical Warning"
            for row in _drc_instances(required["drc"])
        )
        error_count = sum(
            row["severity"] == "Error"
            for row in _drc_instances(required["drc"])
        )
        drc_ok, drc_details = drc_report_gate(
            required["drc"], error_count, critical_count, policy,
            expected_timing1=inactive_timing1,
        )
        method_ok, method_details = methodology_gate(
            required["methodology"],
            list(policy["methodology"]["profile_zero_warning_rules"]),
            policy["methodology"]["profile_expected_warning_counts"],
            [],
        )
        cdc_counts = cdc_rule_counts(required["cdc"])
        cdc_zero_details = {
            rule: cdc_counts.get(rule, {}).get("Critical", 0)
            for rule in policy["cdc"]["profile_zero_critical_rules"]
        }
        cdc_expected = policy["cdc"]["profile_expected_critical_counts"]
        cdc_expected_details = {
            rule: cdc_counts.get(rule, {}).get("Critical", 0)
            for rule in cdc_expected
        }
        gray_paths = gray_pointer_cdc_path_counts(required["cdc"], policy)
        per_direction = int(policy["cdc"]["gray_pointer_paths"]["profile_per_direction"])
        gray_paths_ok = (
            gray_paths["read"] == per_direction
            and gray_paths["write"] == per_direction
            and not gray_paths["unexpected"]
            and gray_paths["matched_rows"] == per_direction * 2
            and _exact_audio_crossings(gray_paths, [clock_map.get("pixel_clock_name", "")])
        )
        cdc_ok = (
            not any(row.get("Critical", 0) for row in cdc_counts.values())
            and all(value == 0 for value in cdc_zero_details.values())
            and all(cdc_expected_details[rule] == int(value) for rule, value in cdc_expected.items())
            and gray_paths_ok
        )
        cdc_details = {
            **cdc_zero_details,
            **cdc_expected_details,
            "gray_pointer_paths": gray_paths,
            "expected_gray_pointer_paths_per_direction": per_direction,
        }
        bus_ok, bus_details = bus_skew_gate(required["bus_skew"], policy)
        clock_text = required["clocks"].read_text(encoding="utf-8", errors="replace")
        expected_clocks = clock_names
        clock_rows = {
            match.group(1): float(match.group(2))
            for match in re.finditer(rf"(?m)^[ \t]*(\S+)[ \t]+({NUMBER})[ \t]+\{{[^\n]*?\}}[ \t]+\S+", clock_text)
        }
        clocks_ok = clock_map_ok and all(
            clock in clock_rows and abs(clock_rows[clock] - clock_periods[suffix]) <= 0.003
            for suffix, clock in zip(expected_periods, expected_clocks)
        )
        interaction_text = required["clock_interaction"].read_text(encoding="utf-8", errors="replace")
        # The serial clock only clocks OSERDES primitives, so Vivado omits
        # it from this fabric path table. It is checked in report_clocks.
        pixel, serdes = (re.escape(clock_map.get(f"{suffix}_clock_name", ""))
                         for suffix in ("pixel", "serdes"))
        interaction_match = re.search(
            rf"(?m)^\s*{pixel}[ \t]+{serdes}[ \t]+[^\n]*\bClean[ \t]+(Timed|Partial[ \t]+False[ \t]+Path)[ \t]*$",
            interaction_text,
        )
        interaction_constraint = (
            re.sub(r"[ \t]+", " ", interaction_match.group(1))
            if interaction_match is not None else None
        )
        interaction_ok = (
            clock_map_ok
            and interaction_match is not None
            and serializer_data_timing_ok
        )
        mode_ok = config_ok and timing_ok and serializer_data_timing_ok and gain_bundle_timing_ok and drc_ok and method_ok and cdc_ok and bus_ok and clock_map_ok and clocks_ok and interaction_ok
        results[name] = {
            "configuration": config_values,
            "configuration_passed": config_ok,
            "clock_periods_ns": clock_periods,
            "clock_map_passed": clock_map_ok,
            "timing": timing,
            "timing_passed": timing_ok,
            "serializer_data_paths": serializer_evidence,
            "serializer_data_setup_wns_ns": serializer_setup_wns,
            "serializer_data_hold_whs_ns": serializer_hold_whs,
            "serializer_data_timing_passed": serializer_data_timing_ok,
            "gain_bundle_path_count": gain_bundle_path_count,
            "gain_bundle_wns_ns": gain_bundle_wns,
            "gain_bundle_requirement_ns": gain_bundle_requirement,
            "gain_bundle_ignored_count": gain_bundle_ignored,
            "gain_bundle_timing_passed": gain_bundle_timing_ok,
            "clock_interaction_constraint": interaction_constraint,
            "drc": drc_details,
            "methodology_zero_rules": method_details,
            "methodology_passed": method_ok,
            "cdc_critical_counts": cdc_details,
            "cdc_passed": cdc_ok,
            "bus_skew": bus_details,
            "bus_skew_passed": bus_ok,
            "expected_clocks": expected_clocks,
            "clock_reports_passed": clocks_ok and interaction_ok,
            "passed": mode_ok,
        }
        passed = passed and mode_ok
    return passed, {"profiles": results, "passed": passed}


def _gate_details(
    args: argparse.Namespace,
    policy: dict[str, Any],
) -> tuple[bool, dict[str, Any]]:
    timing_ok, timing = gate(
        args.timing_report,
        args.drc_errors,
        args.critical_warnings,
        pre_route=args.pre_route,
        policy=policy,
    )
    experiment = bool(args.experiment_1080p60)
    pulse_ok, pulse_violations = pulse_gate(args.pulse_report, experiment, policy)
    drc_ok, drc_details = drc_report_gate(
        args.drc_report, args.drc_errors, args.critical_warnings, policy
    )
    method_rules = list(policy["methodology"]["combined_zero_warning_rules"])
    method_ok, method_details = methodology_gate(
        args.methodology_report, method_rules,
        policy["methodology"]["combined_expected_warning_counts"],
        policy["methodology"]["expected_dynamic_timing1_clocks"],
    )
    cdc_ok, cdc_details = combined_cdc_gate(args.cdc_report, policy)
    details: dict[str, Any] = {
        "policy_version": int(policy["policy"]["version"]),
        "pre_route": bool(args.pre_route),
        "experiment_1080p60": experiment,
        "timing": timing,
        "timing_thresholds": policy["timing"],
        "drc": drc_details,
        "drc_gate_passed": drc_ok,
        "methodology_zero_rules": method_details,
        "methodology_gate_passed": method_ok,
        "cdc": cdc_details,
        "cdc_gate_passed": cdc_ok,
        "pulse_violations": pulse_violations,
        "pulse_gate_passed": pulse_ok,
    }
    passed = timing_ok and drc_ok and method_ok and cdc_ok and pulse_ok

    if args.pre_route:
        details["bus_skew_gate_passed"] = None
        details["hold_resource_gate_passed"] = None
        details["hold_cleanup_gate_passed"] = None
        return passed, details

    required_paths = (
        args.hold_baseline_util,
        args.hold_final_util,
        args.hold_audit,
        args.valid_exceptions_report,
        args.original_constraints_snapshot,
        args.profile_scenarios_dir,
    )
    if any(path is None for path in required_paths):
        raise ValueError("final QoR gate requires hold, cleanup, and four static profile scenario reports")

    bus_ok, bus_details = bus_skew_gate(args.bus_skew_report, policy)
    hold_resources_ok, resource_details = hold_resource_gate(
        args.hold_baseline_util, args.hold_final_util, policy
    )
    cleanup_ok, cleanup_details = hold_cleanup_gate(
        args.hold_audit, args.valid_exceptions_report,
        args.original_constraints_snapshot, policy
    )
    profiles_ok, profiles_details = _profile_scenarios_gate(args.profile_scenarios_dir, policy)
    details["bus_skew"] = bus_details
    details["bus_skew_gate_passed"] = bus_ok
    details["hold_resources"] = resource_details
    details["hold_resource_gate_passed"] = hold_resources_ok
    details["hold_cleanup"] = cleanup_details
    details["hold_cleanup_gate_passed"] = cleanup_ok
    details["profile_scenarios"] = profiles_details
    details["profile_scenarios_gate_passed"] = profiles_ok
    passed = passed and bus_ok and hold_resources_ok and cleanup_ok and profiles_ok
    details["accepted"] = passed
    return passed, details


def hardware_design_fingerprint(
    root: Path,
    manifest_path: Path,
    vivado_version: str,
) -> tuple[str, int]:
    root = root.resolve(strict=True)
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ValueError(f"cannot read hardware resume manifest: {exc}") from exc
    required = {"schema_version", "recipe_revision", "part", "board_part", "top", "files", "source_roots"}
    if not isinstance(manifest, dict) or set(manifest) != required:
        raise ValueError("hardware resume manifest has invalid keys")
    if manifest["schema_version"] != 1 or not isinstance(manifest["recipe_revision"], int):
        raise ValueError("hardware resume manifest version fields are invalid")
    if not isinstance(vivado_version, str) or not vivado_version.strip():
        raise ValueError("Vivado version is required for hardware resume identity")

    content_hashes: dict[str, str] = {}

    def add_file(relative: str) -> None:
        rel = Path(relative)
        if rel.is_absolute() or ".." in rel.parts:
            raise ValueError(f"hardware resume path escapes project root: {relative}")
        candidate = root / rel
        if candidate.is_symlink():
            raise ValueError(f"symlink in hardware resume inputs: {relative}")
        try:
            resolved = candidate.resolve(strict=True)
            resolved.relative_to(root)
        except (OSError, ValueError) as exc:
            raise ValueError(f"hardware resume input is missing or escapes project root: {relative}") from exc
        if not resolved.is_file():
            raise ValueError(f"hardware resume input is not a file: {relative}")
        digest = hashlib.sha256()
        with resolved.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        content_hashes[rel.as_posix()] = digest.hexdigest()

    for relative in manifest["files"]:
        add_file(str(relative))
    for relative_root in manifest["source_roots"]:
        rel = Path(str(relative_root))
        if rel.is_absolute() or ".." in rel.parts:
            raise ValueError(f"hardware source root escapes project root: {relative_root}")
        directory = root / rel
        if directory.is_symlink():
            raise ValueError(f"symlink in hardware source root: {relative_root}")
        try:
            resolved_root = directory.resolve(strict=True)
            resolved_root.relative_to(root)
        except (OSError, ValueError) as exc:
            raise ValueError(f"hardware source root is missing or escapes project root: {relative_root}") from exc
        if not resolved_root.is_dir():
            raise ValueError(f"hardware source root is not a directory: {relative_root}")
        found = 0
        for candidate in sorted(resolved_root.rglob("*")):
            if candidate.is_symlink():
                raise ValueError(f"symlink in hardware source root: {candidate.relative_to(root)}")
            if candidate.is_file():
                add_file(candidate.relative_to(root).as_posix())
                found += 1
        if not found:
            raise ValueError(f"hardware source root is empty: {relative_root}")

    identity = {
        "schema_version": int(manifest["schema_version"]),
        "recipe_revision": int(manifest["recipe_revision"]),
        "part": str(manifest["part"]),
        "board_part": str(manifest["board_part"]),
        "top": str(manifest["top"]),
        "vivado_version": vivado_version.strip(),
        "files": dict(sorted(content_hashes.items())),
    }
    payload = json.dumps(identity, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(payload).hexdigest(), len(content_hashes)



def _checkpoint_digest(root: Path, checkpoint: Path) -> tuple[str, str, int]:
    root = root.resolve(strict=True)
    if checkpoint.is_symlink():
        raise ValueError(f"resume checkpoint is a symlink: {checkpoint}")
    checkpoint = checkpoint.resolve(strict=True)
    try:
        relative = checkpoint.relative_to(root).as_posix()
    except ValueError as exc:
        raise ValueError(f"resume checkpoint is outside the project root: {checkpoint}") from exc
    if not checkpoint.is_file():
        raise ValueError(f"resume checkpoint is not a file: {checkpoint}")
    digest = hashlib.sha256()
    with checkpoint.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return relative, digest.hexdigest(), checkpoint.stat().st_size


def hardware_resume_matches(
    root: Path,
    manifest_path: Path,
    state_path: Path,
    vivado_version: str,
    stage: str,
    checkpoint: Path,
) -> tuple[bool, str]:
    if stage not in {"synth", "routed"}:
        raise ValueError(f"unsupported resume stage: {stage}")
    try:
        state = json.loads(state_path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return False, "resume state is missing"
    except (OSError, json.JSONDecodeError) as exc:
        return False, f"resume state is unreadable: {exc}"
    if not isinstance(state, dict) or state.get("schema_version") != 1:
        return False, "resume state schema does not match"
    current_fingerprint, _ = hardware_design_fingerprint(root, manifest_path, vivado_version)
    if state.get("design_fingerprint") != current_fingerprint:
        return False, "hardware design fingerprint changed"
    if state.get("vivado_version") != vivado_version.strip():
        return False, "Vivado version changed"
    checkpoints = state.get("checkpoints")
    if not isinstance(checkpoints, dict):
        return False, "resume checkpoint map is invalid"
    recorded = checkpoints.get(stage)
    if not isinstance(recorded, dict):
        return False, f"{stage} checkpoint has no resume record"
    try:
        relative, digest, size = _checkpoint_digest(root, checkpoint)
    except (OSError, ValueError) as exc:
        return False, str(exc)
    if recorded.get("path") != relative:
        return False, f"{stage} checkpoint path changed"
    if recorded.get("sha256") != digest or recorded.get("size") != size:
        return False, f"{stage} checkpoint content changed"
    return True, f"{stage} checkpoint matches design fingerprint {current_fingerprint}"


def record_hardware_resume_state(
    root: Path,
    manifest_path: Path,
    state_path: Path,
    vivado_version: str,
    stage: str,
    checkpoint: Path,
) -> tuple[str, str]:
    if stage not in {"synth", "routed"}:
        raise ValueError(f"unsupported resume stage: {stage}")
    fingerprint, input_count = hardware_design_fingerprint(root, manifest_path, vivado_version)
    relative, digest, size = _checkpoint_digest(root, checkpoint)
    state_path = state_path.resolve()
    state_path.parent.mkdir(parents=True, exist_ok=True)
    state: dict[str, Any] = {}
    try:
        previous = json.loads(state_path.read_text(encoding="utf-8"))
        if (
            isinstance(previous, dict)
            and previous.get("schema_version") == 1
            and previous.get("design_fingerprint") == fingerprint
            and previous.get("vivado_version") == vivado_version.strip()
        ):
            state = previous
    except (OSError, json.JSONDecodeError):
        pass
    checkpoints = state.get("checkpoints")
    if not isinstance(checkpoints, dict):
        checkpoints = {}
    checkpoints[stage] = {"path": relative, "sha256": digest, "size": size}
    updated = {
        "schema_version": 1,
        "design_fingerprint": fingerprint,
        "input_file_count": input_count,
        "vivado_version": vivado_version.strip(),
        "checkpoints": checkpoints,
    }
    temporary = state_path.with_name(state_path.name + ".tmp")
    temporary.write_text(json.dumps(updated, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(state_path)
    return fingerprint, digest


def _write_profile_values(policy: dict[str, Any]) -> str:
    fields = (
        "id", "name", "clock_prefix", "ref_pin", "ref_clock", "case_value",
        "clkout0_divide_f", "clkout1_divide", "clkout2_divide", "clkout3_divide",
        "pixel_clock_hz", "ref_period_ns", "h_total", "h_active", "h_sync_start",
        "v_total", "v_active", "v_sync_start",
    )
    return "\n".join(
        "\t".join(str(profile[field]) for field in fields)
        for profile in policy["profiles"]
    )


def _write_policy_values(policy: dict[str, Any]) -> str:
    hold = policy["hold_fix"]
    values = {
        "policy_version": policy["policy"]["version"],
        "setup_wns_min_ns": policy["timing"]["setup_wns_min_ns"],
        "hold_whs_min_ns": policy["timing"]["hold_whs_min_ns"],
        "setup_margin_clocks": " ".join(policy["implementation_margins"]["setup_clocks"]),
        "hold_margin_clocks": " ".join(policy["implementation_margins"]["hold_clocks"]),
        "candidate_slack_limit_ns": hold["candidate_slack_limit_ns"],
        "target_whs_ns": hold["target_whs_ns"],
        "target_guardband_ns": hold["target_guardband_ns"],
        "collection_limit": hold["collection_limit"],
        "max_lut_delta": hold["max_lut_delta"],
        "max_bram_tile_delta": hold["max_bram_tile_delta"],
        "directive": hold["directive"],
    }
    return "\n".join(f"{key}\t{value}" for key, value in values.items())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    policy_parser = sub.add_parser("policy-values")
    policy_parser.add_argument("--policy", type=Path, default=DEFAULT_POLICY)
    profile_parser = sub.add_parser("profile-values")
    profile_parser.add_argument("--policy", type=Path, default=DEFAULT_POLICY)
    fingerprint_parser = sub.add_parser("design-fingerprint")
    fingerprint_parser.add_argument("--root", type=Path, required=True)
    fingerprint_parser.add_argument("--manifest", type=Path, required=True)
    fingerprint_parser.add_argument("--vivado-version", required=True)
    resume_check_parser = sub.add_parser("design-resume-check")
    resume_check_parser.add_argument("--root", type=Path, required=True)
    resume_check_parser.add_argument("--manifest", type=Path, required=True)
    resume_check_parser.add_argument("--state", type=Path, required=True)
    resume_check_parser.add_argument("--vivado-version", required=True)
    resume_check_parser.add_argument("--stage", choices=("synth", "routed"), required=True)
    resume_check_parser.add_argument("--checkpoint", type=Path, required=True)
    resume_record_parser = sub.add_parser("design-resume-record")
    resume_record_parser.add_argument("--root", type=Path, required=True)
    resume_record_parser.add_argument("--manifest", type=Path, required=True)
    resume_record_parser.add_argument("--state", type=Path, required=True)
    resume_record_parser.add_argument("--vivado-version", required=True)
    resume_record_parser.add_argument("--stage", choices=("synth", "routed"), required=True)
    resume_record_parser.add_argument("--checkpoint", type=Path, required=True)
    gate_parser = sub.add_parser("gate")
    gate_parser.add_argument("--policy", type=Path, default=DEFAULT_POLICY)
    gate_parser.add_argument("--timing-report", type=Path, required=True)
    gate_parser.add_argument("--drc-report", type=Path, required=True)
    gate_parser.add_argument("--methodology-report", type=Path, required=True)
    gate_parser.add_argument("--cdc-report", type=Path, required=True)
    gate_parser.add_argument("--drc-errors", type=int, required=True)
    gate_parser.add_argument("--critical-warnings", type=int, required=True)
    gate_parser.add_argument("--pulse-report", type=Path, required=True)
    gate_parser.add_argument("--bus-skew-report", type=Path, required=True)
    gate_parser.add_argument("--hold-baseline-util", type=Path)
    gate_parser.add_argument("--hold-final-util", type=Path)
    gate_parser.add_argument("--hold-audit", type=Path)
    gate_parser.add_argument("--valid-exceptions-report", type=Path)
    gate_parser.add_argument("--original-constraints-snapshot", type=Path)
    gate_parser.add_argument("--profile-scenarios-dir", type=Path)
    gate_parser.add_argument("--experiment-1080p60", action="store_true")
    gate_parser.add_argument("--pre-route", action="store_true",
                             help="screen placement/DRC before routing; final margin gates run after routing")
    args = parser.parse_args()
    try:
        if args.command == "design-fingerprint":
            fingerprint, file_count = hardware_design_fingerprint(
                args.root, args.manifest, args.vivado_version
            )
            print(f"{fingerprint}\t{file_count}")
            return 0
        if args.command == "design-resume-check":
            matches, detail = hardware_resume_matches(
                args.root, args.manifest, args.state, args.vivado_version,
                args.stage, args.checkpoint
            )
            print(("match" if matches else "mismatch") + "\t" + detail)
            return 0
        if args.command == "design-resume-record":
            fingerprint, checkpoint_hash = record_hardware_resume_state(
                args.root, args.manifest, args.state, args.vivado_version,
                args.stage, args.checkpoint
            )
            print(f"{fingerprint}\t{args.stage}\t{checkpoint_hash}")
            return 0
        policy = load_policy(args.policy)
        if args.command == "policy-values":
            print(_write_policy_values(policy))
            return 0
        if args.command == "profile-values":
            print(_write_profile_values(policy))
            return 0
        passed, details = _gate_details(args, policy)
        detail_text = json.dumps(details, indent=2) + "\n"
        args.pulse_report.with_name("experiment_1080p60.json").write_text(
            detail_text, encoding="utf-8"
        )
        args.pulse_report.with_name("qor_gate_details.json").write_text(
            detail_text, encoding="utf-8"
        )
        timing = details["timing"]
        print("\t".join((
            "1" if passed else "0",
            str(timing["wns_ns"]), str(timing["tns_ns"]),
            str(timing["whs_ns"]), str(timing["ths_ns"]),
            str(args.drc_errors), str(args.critical_warnings),
        )))
        return 0
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print(f"[GBA-QOR-GATE] {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
