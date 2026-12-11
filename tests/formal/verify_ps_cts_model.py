#!/usr/bin/env python3
"""Run source-level CBMC proofs for the PS HDMI finite-state model.

The proofs use symbolic bit-vector inputs and explicit unwinding assertions.
They check production C helpers directly and a finite abstraction of the link
service. They do not model physical I2C/HPD waveforms or compile the full ARM
application binary.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "src/ps/app/src"
VIDEO_LIB = APP / "Video/Lib"
FORMAL = ROOT / "tests/formal"
CBMC_DEFAULT_TIMEOUT_SECONDS = 300


@dataclass(frozen=True)
class Proof:
    name: str
    entrypoint: str
    sources: tuple[str, ...]
    unwind: int
    claim: str
    symbolic_domain: str
    assumptions: tuple[str, ...] = ()
    defines: tuple[str, ...] = ()


PROOFS: tuple[Proof, ...] = (
    Proof(
        "eddc-location-u16",
        "harness_eddc_location_all_u16",
        ("tests/formal/ps_cts_eddc.c", "src/ps/app/src/Hdmi/Src/ps_app_edid.c"),
        5,
        "All 65536 absolute block indices and nullable output-pointer combinations map or reject exactly as the production E-DDC helper specifies.",
        "u16 block index, all 2^8 null-flag values",
    ),
    Proof(
        "ddc-cts-constants",
        "harness_cts_ddc_contract_constants",
        ("tests/formal/ps_cts_eddc.c", "src/ps/app/src/Hdmi/Src/ps_app_edid.c"),
        5,
        "The compiled production contract encodes SCL <= 100 kHz, 128-byte blocks, and CTS wire addresses 0x60/0xA0/0xA1.",
        "Compile-time constants",
    ),
    Proof(
        "edid-checksum-bytes",
        "harness_edid_checksum_all_byte_values",
        ("tests/formal/ps_cts_eddc.c", "src/ps/app/src/Hdmi/Src/ps_app_edid.c"),
        130,
        "The production checksum predicate is equivalent to the 128-byte modulo-256 checksum rule for every byte string.",
        "128 symbolic bytes (1024 input bits)",
    ),
    Proof(
        "hpd-transition",
        "harness_hpd_update_all_inputs",
        ("tests/formal/ps_cts_hpd.c", "src/ps/app/src/Hdmi/Src/ps_app_hdmi_hpd_logic.c"),
        5,
        "Every production HPD debounce state and input value follows the specified one-step transition, including u32 tick/generation wrap.",
        "u8 state/input fields and all u32 timestamps, settle intervals, and generations",
    ),
    Proof(
        "hpd-freshness-guards",
        "harness_hpd_freshness_guards_all_generations",
        ("tests/formal/ps_cts_hpd.c", "src/ps/app/src/Hdmi/Src/ps_app_hdmi_hpd_logic.c"),
        5,
        "EDID publication and mode-request freshness are exact predicates over all generation and event-flag values.",
        "All u32 generations and all u8 HPD event/level flags",
    ),
    Proof(
        "lpcm-same-sad",
        "harness_lpcm_same_descriptor_all_reachable_sads",
        ("tests/formal/ps_cts_lpcm.c", "src/ps/app/src/Hdmi/Src/ps_app_edid.c"),
        42,
        "The production LPCM capability query accepts rate, sample size, and channel count only when one SAD advertises their conjunction; Basic Audio contributes only its defined 16-bit cases.",
        "0..40 SADs, all descriptor/query byte values",
        ("The parser merges at most one CTA extension; a CTA block can contain at most 40 three-byte SAD payloads."),
    ),
    Proof(
        "lpcm-summary",
        "harness_lpcm_summary_all_reachable_sads",
        ("tests/formal/ps_cts_lpcm.c", "src/ps/app/src/Hdmi/Src/ps_app_edid.c"),
        42,
        "Production LPCM summaries equal the max-channel and bitwise-union definition for all reachable SAD counts and values.",
        "0..40 SADs, arbitrary SAD bytes and Basic Audio state",
        ("The parser merges at most one CTA extension; a CTA block can contain at most 40 three-byte SAD payloads."),
    ),
    Proof(
        "hardware-mode-mask",
        "harness_hardware_mode_mask_all_status_words",
        ("tests/formal/ps_cts/ps_cts_modes.c", "src/ps/app/src/Video/Src/ps_app_video_mode_logic.c",
         "src/ps/app/src/Hdmi/Src/ps_app_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c",
         "src/ps/app/src/Video/Lib/Src/video_out.c"),
        8,
        "The production hardware-profile capability decoder decodes STATUS[9:6] and rejects capability masks without VIC 1.",
        "All 2^32 status-register values",
        defines=("PS_APP_NATIVE_720P_INPUT=1",),
    ),
    Proof(
        "mode-selection-capability-space",
        "harness_mode_selection_all_4bit_masks",
        ("tests/formal/ps_cts/ps_cts_modes.c", "src/ps/app/src/Video/Src/ps_app_video_mode_logic.c",
         "src/ps/app/src/Hdmi/Src/ps_app_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c",
         "src/ps/app/src/Video/Lib/Src/video_out.c"),
        8,
        "Every selected mode is common to Sink and hardware, within TMDS limits, and maximal by native-VIC then rank priority; no eligible profile is lost.",
        "All 16 hardware masks, Sink VIC support and native subsets, HDMI/DVI Sink, DVI-only build, u16 Sink TMDS limits, and all u8 support-query values",
        ("EDID capability fields obey parser constraints. VIC 1 is the implicit Sink baseline and is mandatory in the hardware mask for mode selection."),
        ("PS_APP_NATIVE_720P_INPUT=1",),
    ),
    Proof(
        "video-profile-geometry",
        "harness_video_profile_compute_all_inputs",
        ("tests/formal/ps_cts/ps_cts_modes.c", "src/ps/app/src/Video/Src/ps_app_video_mode_logic.c",
         "src/ps/app/src/Hdmi/Src/ps_app_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c",
         "src/ps/app/src/Video/Lib/Src/video_out.c"),
        8,
        "Output geometry is centered, with the largest fitting integer scale for GBA and the largest fitting aspect-ratio scale rounded down for other inputs. Unsupported dimensions and modes reject.",
        "All u8 mode IDs and u16 input dimensions",
        defines=("PS_APP_NATIVE_720P_INPUT=1",),
    ),
    Proof(
        "native-profile-geometry",
        "harness_native_profile_compute_all_modes",
        ("tests/formal/ps_cts/ps_cts_modes.c", "src/ps/app/src/Video/Src/ps_app_video_mode_logic.c",
         "src/ps/app/src/Hdmi/Src/ps_app_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c",
         "src/ps/app/src/Video/Lib/Src/video_out.c"),
        8,
        "Each valid native mode maps to exact 1:1 centered geometry and invalid mode IDs reject.",
        "All u8 mode IDs",
        defines=("PS_APP_NATIVE_720P_INPUT=1",),
    ),
    Proof(
        "preferred-dtd-clock",
        "harness_mode_preferred_dtd_clock_all_values",
        ("tests/formal/ps_cts/ps_cts_modes.c", "src/ps/app/src/Video/Src/ps_app_video_mode_logic.c",
         "src/ps/app/src/Hdmi/Src/ps_app_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c",
         "src/ps/app/src/Video/Lib/Src/video_out.c"),
        8,
        "Preferred DTD precedence follows the production +0.5%/-0.6% clock tolerance over the full u32 clock domain, including the shared 1080p30/60 geometry case.",
        "Four exact GBA profile geometries and all u32 DTD pixel-clock values",
        defines=("PS_APP_NATIVE_720P_INPUT=1",),
    ),
    Proof(
        "audio-48k24-sad-intersection",
        "harness_audio_48k24_intersection_all_reachable_sads",
        ("tests/formal/ps_cts/ps_cts_modes.c", "src/ps/app/src/Video/Src/ps_app_video_mode_logic.c",
         "src/ps/app/src/Hdmi/Src/ps_app_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c",
         "src/ps/app/src/Video/Lib/Src/video_out.c"),
        42,
        "The GBA 48-kHz/24-bit selection matrix is the exact max channel intersection from one compatible SAD, with no cross-SAD capability synthesis.",
        "0..40 parser-valid SADs, arbitrary LPCM channel/rate/size combinations and Basic Audio",
        ("The parser merges at most one CTA extension; parser-produced SAD code, channel, rate, and LPCM size fields are valid."),
        ("PS_APP_NATIVE_720P_INPUT=1",),
    ),
    Proof(
        "cts-7-1-two-block-layout",
        "harness_cts_7_1_two_block_all_read_outcomes",
        ("tests/formal/ps_cts/ps_cts_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c"),
        130,
        "The real EDID parser reads block 0 then required CEA block 1, commits a valid six-byte HDMI VSDB, and never commits required caps after read/checksum failure.",
        "All independent read-failure and checksum-corruption masks on blocks 0..3",
        ("The fixture is CTS 7-1 EDID 1.3 plus CEA revision 3; callback failure abstracts NAK, timeout, or bus-busy as a failed block read."),
    ),
    Proof(
        "cts-7-1-four-block-map-layout",
        "harness_cts_7_1_four_block_map_all_read_outcomes",
        ("tests/formal/ps_cts/ps_cts_edid.c", "src/ps/app/src/Video/Lib/Src/video_edid.c"),
        130,
        "The real EDID parser follows the Extension Map to block 2, commits only the required CEA/HDMI VSDB there, validates optional block 3's single DTD, and handles every read/checksum outcome safely.",
        "All independent read-failure and checksum-corruption masks on blocks 0..3",
        ("The fixture is CTS 7-1 four-block EDID 1.3/Extension Map/CEA/CEA-with-one-DTD; physical DDC signaling is outside the callback abstraction."),
    ),
    Proof(
        "video-mode-status-register",
        "harness_video_mode_register_status_all_words",
        ("tests/formal/ps_cts/ps_cts_mode_commit.c", "src/ps/app/src/Video/Lib/Src/video_out.c",
         "src/ps/app/src/Video/Lib/Src/video_edid.c"),
        8,
        "VideoOut_GetStatus rejects invalid build capability encodings and otherwise decodes every status field without MMIO writes.",
        "All u32 status, control, frame-count, frame-error and audio-status words",
        ("Both status reads observe the same snapshot, including build capability bits.",),
    ),
    Proof(
        "video-mode-register-commit",
        "harness_video_mode_commit_atomic_register_protocol",
        ("tests/formal/ps_cts/ps_cts_mode_commit.c", "src/ps/app/src/Video/Lib/Src/video_out.c",
         "src/ps/app/src/Video/Lib/Src/video_edid.c"),
        8,
        "VideoOut_ConfigureMode writes exactly INPUT_SIZE then CONTROL with a single COMMIT and the requested mode, enable, and effective HDMI, YCbCr, LPCM and mute policy.",
        "All four output modes, valid build/selection fields and policy flags, arbitrary initial STATUS and CONTROL",
        ("The caller has already selected the mode and configured the upstream route, scaler and VDMA. The production link service guards submission on MODE_BUSY.",),
    ),
    Proof(
        "video-mode-invalid-request-reject",
        "harness_video_mode_commit_rejects_invalid_request",
        ("tests/formal/ps_cts/ps_cts_mode_commit.c", "src/ps/app/src/Video/Lib/Src/video_out.c",
         "src/ps/app/src/Video/Lib/Src/video_edid.c"),
        8,
        "VideoOut_ConfigureMode rejects invalid IO/capabilities, VIC, output geometry or link/color/audio policy before any MMIO write.",
        "All u16 width/height and u8 VIC/policy/capability fields, all 256 target-ABI encodings of each enum, all null input/callback combinations; at least one validation rule violated",
        ("Vitis 2025.2.1 GCC 13.3.0 for Cortex-A9 encodes VideoOutColorMode and VideoEdidLinkProtocol as unsigned one-byte enums; the CBMC model supplies every value of that domain via u8 inputs.",),
    ),
    Proof(
        "video-mode-dvi-safe-and-disconnect",
        "harness_video_mode_dvi_safe_and_disconnect",
        ("tests/formal/ps_cts/ps_cts_mode_commit.c", "src/ps/app/src/Video/Lib/Src/video_out.c",
         "src/ps/app/src/Video/Lib/Src/video_edid.c"),
        8,
        "DVI-safe fallback commits 640x480 VIC 1, and disconnect clears presentation enable. Both clear HDMI, YCbCr and audio enable and force mute with a single CONTROL commit.",
        "All u32 initial CONTROL values and both recovery operations",
    ),

    Proof(
        "ps-hdmi-fsm-initial-state",
        "harness_ps_hdmi_fsm_initial_state",
        ("tests/formal/ps_cts/ps_cts_fsm.c", "src/ps/app/src/Hdmi/Src/ps_app_hdmi_hpd_logic.c"),
        5,
        "The finite PS link-state abstraction starts in a valid disconnected state using the production HPD initializer.",
        "Concrete initial state",
    ),
    Proof(
        "ps-hdmi-fsm-inductive-transition",
        "harness_ps_hdmi_fsm_inductive_step",
        ("tests/formal/ps_cts/ps_cts_fsm.c", "src/ps/app/src/Hdmi/Src/ps_app_hdmi_hpd_logic.c"),
        5,
        "One-step transition preserves the finite-state safety invariants for every symbolic event combination; together with the initial-state proof this is an inductive all-traces safety proof of the abstraction.",
        "All boolean ISR/service/read/select/commit/hardware events and all u32 generations/ticks",
        ("The abstraction equates software hpd_level with the production debounce stable_level; XIicPs, GPIO pin sampling, VDMA status, and interrupt scheduling are environment inputs."),
    ),
    Proof(
        "ps-hdmi-fsm-hot-unplug-during-edid",
        "harness_ps_hdmi_fsm_discards_low_pulse_during_edid",
        ("tests/formal/ps_cts/ps_cts_fsm.c", "src/ps/app/src/Hdmi/Src/ps_app_hdmi_hpd_logic.c"),
        5,
        "A low HPD pulse captured during an EDID read rejects the snapshot even if the pin returns high before completion, so no mode commit or presentation enable is authorized.",
        "Concrete low-pulse-high-return event sequence with symbolic-free boundary conditions",
    ),
)


def check_source_anchors() -> dict[str, int]:
    link = (APP / "Hdmi/Src/ps_app_hdmi_link.c").read_text(encoding="utf-8")
    vdma = (APP / "Vdma/Src/ps_hdmi_vdma.c").read_text(encoding="utf-8")
    app_video = (APP / "Video/Src/ps_app_video.c").read_text(encoding="utf-8")
    def function_body(source: str, signature: str) -> str:
        # 函数结束的大括号位于行首，限制锚点只能匹配目标函数。
        _, found, body = source.partition("\n" + signature)
        return body.split("\n}", 1)[0] if found else ""

    service = function_body(link, "static void PsAppHdmiLink_ServiceVideoMode(")
    status_reader = function_body(vdma, "XStatus PsHdmiVdma_ReadOutputModeStatus(")
    mode_applier = function_body(vdma, "XStatus PsHdmiVdma_ApplyOutputMode(")
    app_applier = function_body(app_video, "XStatus PsAppVideo_ApplyOutputMode(")
    required = {
        "edid_snapshot_guard_calls": (link.count("PsAppHdmiHpd_EdidSnapshotCurrent("), 3),
        "mode_request_guard_calls": (link.count("PsAppHdmiHpd_ModeRequestCurrent("), 3),
        "production_edid_reader_calls": (link.count("VideoEdid_ReadSink("), 1),
        "production_eddc_location_calls": (link.count("PsAppHdmiEdid_GetEddcLocation("), 1),
        "mode_busy_defer_before_submit": (int(re.search(
            r"status = PsHdmiVdma_ReadOutputModeStatus\(ctx->vdma, &mode_status\);"
            r".*?if \(state->video_mode_commit_sent == 0U\) \{"
            r"\s*if \(mode_status\.busy != 0U\) \{"
            r"\s*if \(elapsed >= timeout_ticks\) \{[^}]*\}\s*return;\s*\}"
            r".*?PsAppVideo_ApplyOutputMode\(.*?: PsHdmiVdma_ApplyOutputMode\(",
            service, re.S) is not None), 1),
        "mode_presentation_waits_for_completion": (int(re.search(
            r"if \(\(mode_status\.busy == 0U\) &&\s*"
            r"\(mode_status\.active_mode == state->video_mode_request\) &&\s*"
            r"\(mode_status\.error == 0U\)\) \{.*?"
            r"state->present_enable = state->video_mode_present_after;",
            service, re.S) is not None), 1),
        "vdma_mode_status_forwarding": (int(re.search(
            r"VideoOut_GetStatus\(&video_io, &hardware_status\).*?;"
            r"\s*status->active_mode = hardware_status\.active_mode;"
            r"\s*status->busy = hardware_status\.mode_busy;"
            r"\s*status->error = hardware_status\.mode_error;",
            status_reader, re.S) is not None), 1),
        "vdma_mode_commit_call": (int(re.search(
            r"PsHdmiVdma_ConfigureGeometryStopped\(.*?PsHdmiVdma_SetVideoConfig\("
            r".*?VideoOut_ConfigureMode\(&io, selection, &ctx->build_capabilities,\s*"
            r"\(u16\)profile->output_width, \(u16\)profile->output_height,",
            mode_applier, re.S) is not None), 1),
        "app_video_mode_commit_forwarding": (int(re.search(
            r"PsAppVideo_StopAtFrameBoundaryLocked\(ctx\);\s*if \(status == XST_SUCCESS\)"
            r"\s*status = PsHdmiVdma_ApplyOutputMode\(ctx->vdma, profile, selection\);",
            app_applier, re.S) is not None), 1),
    }
    bad = [f"{name}={actual} (required >= {minimum})"
           for name, (actual, minimum) in required.items() if actual < minimum]
    if bad:
        raise RuntimeError("PS source no longer matches the formal abstraction anchors: " +
                           "; ".join(bad))
    return {name: actual for name, (actual, _minimum) in required.items()}


def resolve_cbmc() -> Path:
    configured = os.environ.get("CBMC_BIN")
    selected = configured or shutil.which("cbmc")
    if not selected:
        raise RuntimeError("CBMC is required; configure CBMC_BIN in the FPGAFlow local stage environment.")
    path = Path(selected).expanduser()
    if not path.is_file():
        raise RuntimeError(f"CBMC executable does not exist: {path}")
    return path.resolve()


def main() -> int:
    cbmc = resolve_cbmc()
    output_dir = Path(os.environ.get("FPGA_FLOW_OUTPUT_DIR", ROOT / "build/ps-cts-formal"))
    output_dir.mkdir(parents=True, exist_ok=True)
    log_dir = output_dir / "cbmc_logs"
    log_dir.mkdir(parents=True, exist_ok=True)

    anchors = check_source_anchors()
    version_run = subprocess.run([str(cbmc), "--version"], text=True,
                                 capture_output=True, check=False)
    version = (version_run.stdout + version_run.stderr).strip()
    if version_run.returncode != 0 or "6.11.0" not in version:
        raise RuntimeError(f"Expected CBMC 6.11.0, got {version!r}")

    base_includes = (
        FORMAL / "stubs",
        ROOT / "tests/formal/ps_cts",
        APP,
        VIDEO_LIB / "Inc",
    )
    report = {
        "schema_version": 1,
        "checker": "CBMC",
        "checker_version": version,
        "proof_method": "symbolic bit-vector model checking of C harnesses with required unwinding assertions",
        "compiled_firmware_binary_proof": False,
        "source_contract_anchors": anchors,
        "proof_boundary": {
            "verified": [
                "production C EDID/E-DDC helpers",
                "production C HPD debounce and freshness guards",
                "production C EDID parser on the CTS two-block and four-block-map fixture families",
                "production C GBA mode selection, profile geometry, preferred-DTD tolerance, and LPCM intersection",
                "production C mode-status decoding and normal-path commit register transaction",
                "an inductive finite abstraction of the PS HDMI link-service lifecycle",
            ],
            "not_verified": [
                "ARM machine code or a full link of the Xilinx application",
                "physical DDC SCL timing, repeated-start/ACK waveforms, clock stretching, or the 750 pF CTS setup",
                "analog HPD voltage/load requirements",
                "arbitrary EDID byte strings and extension counts outside the stated fixture/domain assumptions",
                "internal behavior of XIicPs, GPIO, VDMA, and the FPGA hardware",
                "VDMA stop/reconfiguration, busy polling and abort recovery on the Xilinx adapter",
            ],
        },
        "proofs": [],
    }

    failed = False
    for proof in PROOFS:
        command: list[str] = [
            str(cbmc), "--32", "--function", proof.entrypoint,
            "--pointer-check", "--bounds-check", "--signed-overflow-check",
            "--undefined-shift-check", "--unwinding-assertions",
            "--unwind", str(proof.unwind),
        ]
        for define in proof.defines:
            command.append("-D" + define)
        for include in base_includes:
            command.extend(("-I", str(include)))
        command.extend(str(ROOT / source) for source in proof.sources)

        print(f"CBMC_START {proof.name}", flush=True)
        started = time.monotonic()
        try:
            completed = subprocess.run(
                command,
                cwd=ROOT,
                text=True,
                capture_output=True,
                check=False,
                timeout=CBMC_DEFAULT_TIMEOUT_SECONDS,
            )
            combined = completed.stdout + completed.stderr
            exit_code = completed.returncode
            timed_out = False
        except subprocess.TimeoutExpired as exc:
            stdout = exc.stdout or ""
            stderr = exc.stderr or ""
            if isinstance(stdout, bytes):
                stdout = stdout.decode("utf-8", errors="replace")
            if isinstance(stderr, bytes):
                stderr = stderr.decode("utf-8", errors="replace")
            combined = stdout + stderr + "\nCBMC_TIMEOUT\n"
            exit_code = -1
            timed_out = True

        elapsed = time.monotonic() - started
        log_path = log_dir / f"{proof.name}.log"
        log_path.write_text(combined, encoding="utf-8", newline="\n")
        failed_properties = re.findall(
            r"^\[([^\]]+)\].*: FAILURE\s*$", combined, flags=re.MULTILINE
        )
        verified_property_ids = re.findall(
            r"^\[([^\]]+)\].*: SUCCESS\s*$", combined, flags=re.MULTILINE
        )
        passed = (exit_code == 0 and not timed_out and
                  "VERIFICATION SUCCESSFUL" in combined and
                  "VERIFICATION FAILED" not in combined)
        failed = failed or not passed
        entry_properties = [
            property_id for property_id in verified_property_ids
            if property_id.startswith(proof.entrypoint + ".assertion.")
        ]
        proof_record = asdict(proof)
        proof_record.update({
            "status": "VERIFIED" if passed else "FAILED",
            "elapsed_seconds": round(elapsed, 3),
            "exit_code": exit_code,
            "timed_out": timed_out,
            "verified_harness_assertions": len(entry_properties),
            "failed_properties": failed_properties,
            "log": f"cbmc_logs/{proof.name}.log",
        })
        report["proofs"].append(proof_record)
        print(
            f"CBMC_{'PASS' if passed else 'FAIL'} {proof.name} "
            f"({elapsed:.2f}s, harness assertions={len(entry_properties)})",
            flush=True,
        )
        if not passed:
            for property_id in failed_properties[:12]:
                print(f"CBMC_COUNTEREXAMPLE {proof.name}: {property_id}", flush=True)

    report["result"] = "failed" if failed else "passed"
    report["proof_count"] = len(PROOFS)
    report["verified_proof_count"] = sum(
        1 for item in report["proofs"] if item["status"] == "VERIFIED"
    )
    report_path = output_dir / "ps_cts_formal_report.json"
    report_path.write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
        newline="\n",
    )

    if failed:
        print(f"PS_CTS_FORMAL_FAIL {report_path}", flush=True)
        return 1
    print(
        f"PS_CTS_FORMAL_PASS {report['verified_proof_count']}/{report['proof_count']} "
        f"CBMC proofs; report={report_path}",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"PS_CTS_FORMAL_FAIL {type(exc).__name__}: {exc}", file=sys.stderr, flush=True)
        raise SystemExit(1)
