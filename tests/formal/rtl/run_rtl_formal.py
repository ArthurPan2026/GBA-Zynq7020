#!/usr/bin/env python3
"""Run the GBA RTL formal suite with the pinned OSS CAD tools."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import time
import uuid


ROOT = pathlib.Path(__file__).resolve().parents[3]
FORMAL_DIR = pathlib.Path(__file__).resolve().parent
FLOW_OUTPUT_BASE = pathlib.Path(
    os.environ.get("FPGA_FLOW_OUTPUT_DIR", str(ROOT / "build/fpga-flow"))
).resolve()
OUTPUT_DIR = FLOW_OUTPUT_BASE / "rtl_formal"
TOP_REPORT_PATH = FLOW_OUTPUT_BASE / "rtl_formal_report.json"
CANONICAL_OUTPUT_DIR = ROOT / "build/fpga-flow/rtl_formal"
CANONICAL_TOP_REPORT_PATH = ROOT / "build/fpga-flow/rtl_formal_report.json"
LOCK_PATH = FORMAL_DIR / "toolchain.lock.json"

JOBS = [
    {
        "name": "frame_capture_safety",
        "top": "frame_capture_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "timeout_seconds": 1800,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/frame_capture_formal.sv",
            "src/rtl/common/fb_ddr_arbiter.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Software-reset synchronization, sequential 0..38399 full-frame publication, bank isolation, and generation monotonicity hold unboundedly for all symbolic pixel sequences.",
        "assumptions": [
            "The system reset is asserted in the initial formal state.",
            "The XPM dual-port RAM is an explicit black box; this proof covers write enables/addresses, bank isolation, and descriptor publication, not AMD BRAM primitive internals.",
            "The software reset input is the AXI register output; AXI bus write semantics and analog metastability probabilities are outside this digital RTL slice.",
        ],
    },
    {
        "name": "frame_capture_reachable_recovery",
        "top": "frame_capture_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/frame_capture_formal.sv",
            "src/rtl/common/fb_ddr_arbiter.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "After synchronized software reset and malformed pixels setting ERROR, a new SOF followed by sequential pixels recovers capture cleanly.",
        "assumptions": ["Only the initial system reset is constrained; software reset and pixel stimulus are symbolic."],
    },
    {
        "name": "frame_capture_reachable_full_frame",
        "top": "frame_capture_full_frame_cover",
        "mode": "cover",
        "engine": "btor btormc",
        "depth": 38410,
        "timeout_seconds": 1200,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/frame_capture_formal.sv",
            "src/rtl/common/fb_ddr_arbiter.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "A complete 240x160 (0..38399) pixel sequence reaches descriptor publication (frame_seq=1, bank0_gen=1, VALID=1) in actual geometry after reset.",
        "assumptions": [
            "For this reachability cover only, sys_rst_n is released after cycle 0, sw_reset_axi is low, and pixel_addr steps sequentially 0..38399 with symbolic pixel_data."
        ],
    },
    {
        "name": "cdc_mailbox_safety",
        "top": "cdc_mailbox_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": True,
        "sources": ["tests/formal/rtl/cdc_mailbox_formal.sv", "src/rtl/common/cdc_toggle_mailbox.sv"],
        "claim": "The largest production mailbox width (2720 bits) preserves one-entry 4-phase toggle order, non-overwrite while busy, backpressure stability, and no duplicate delivery under arbitrary clock interleavings.",
        "assumptions": [
            "Both clock domains share the same system reset epoch (each samples reset for at least two edges before release).",
            "Clock edges of src_clk and dst_clk are fully unconstrained and arbitrarily interleaved (including simultaneous edges) for safety.",
        ],
    },
    {
        "name": "cdc_mailbox_liveness",
        "top": "cdc_mailbox_liveness_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": True,
        "sources": ["tests/formal/rtl/cdc_mailbox_formal.sv", "src/rtl/common/cdc_toggle_mailbox.sv"],
        "claim": "Under destination-ready, every accepted request is delivered within 4 dst_clk edges, accepted on the next dst_clk edge, and acknowledged back to src_ready within 2 src_clk edges (bounded-response liveness, no deadlock).",
        "assumptions": [
            "Both clock domains share the same system reset epoch (each samples reset for at least two edges).",
            "dst_ready is asserted. Wall-clock completion additionally requires both clocks to keep toggling; bounds are counted in each domain's own clock edges.",
        ],
    },
    {
        "name": "cdc_mailbox_reachable_delivery",
        "top": "cdc_mailbox_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 600,
        "multiclock": True,
        "sources": ["tests/formal/rtl/cdc_mailbox_formal.sv", "src/rtl/common/cdc_toggle_mailbox.sv"],
        "claim": "A complete post-reset source->destination->ack round-trip delivers a tagged payload and returns src_ready high.",
        "assumptions": ["The cover search chooses clock ticks, stimulus, and dst_ready to witness a full post-reset round-trip."],
    },
    {
        "name": "axis_route_safety",
        "top": "axis_route_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": ["tests/formal/rtl/axis_route_formal.sv", "src/rtl/video/gba_axis_video_mode_route.sv"],
        "binding_sources": ["src/rtl/video/gba_axis_video_mode_route_bd.v"],
        "claim": "The two-entry source-route FIFO never overflows or underflows, preserves exact FIFO order against a reference queue, holds outputs stable under backpressure, and never leaks pre-flush pixels.",
        "assumptions": [
            "AXI producers hold each valid beat stable until ready while not in reset/flush.",
            "Source selection cfg[2] changes only while stream_flushn is asserted low.",
        ],
    },
    {
        "name": "axis_route_reachability",
        "top": "axis_route_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": ["tests/formal/rtl/axis_route_formal.sv", "src/rtl/video/gba_axis_video_mode_route.sv"],
        "binding_sources": ["src/rtl/video/gba_axis_video_mode_route_bd.v"],
        "claim": "The router reaches full 2-entry backpressured raw traffic, flushes cleanly, switches to the scaled path, and emits scaled beats.",
        "assumptions": ["Same producer and flush-switch protocol assumptions as axis_route_safety."],
    },
    {
        "name": "nn_canvas_safety",
        "top": "nn_canvas_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": False,
        "sources": ["tests/formal/rtl/nn_canvas_formal.sv", "src/rtl/video/gba_axis_nn_canvas.sv"],
        "claim": "Across all four output modes, emitted canvas frames have stable AXI payloads under backpressure, exact selected-mode SOF/EOL geometry, black bars, and nearest-neighbor line-buffer pixel replication.",
        "assumptions": [
            "The source emits compliant 240x160 AXI frames (SOF at (0,0), EOL at x=239) and holds blocked beats stable.",
            "Output mode cfg[1:0] switches only while aresetn is asserted low (within the existing flush/reset flow).",
            "Upstream s_valid bubbles and downstream m_ready backpressure are unconstrained.",
        ],
    },
    {
        "name": "nn_canvas_mode_480_reachability",
        "top": "nn_canvas_mode_480_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 300,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": ["tests/formal/rtl/nn_canvas_formal.sv", "src/rtl/video/gba_axis_nn_canvas.sv"],
        "claim": "A compliant 240x160 source reaches the first output SOF in 480p60 mode.",
        "assumptions": [
            "The source emits compliant 240x160 AXI frames with SOF on the first pixel and EOL on each line.",
            "For this cover only, mode is fixed to 480p60 (cfg[1:0]=0), s_valid=1, and m_ready=1.",
        ],
    },
    {
        "name": "nn_canvas_mode_720_reachability",
        "top": "nn_canvas_mode_720_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 300,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": ["tests/formal/rtl/nn_canvas_formal.sv", "src/rtl/video/gba_axis_nn_canvas.sv"],
        "claim": "A compliant 240x160 source reaches the first output SOF in 720p60 mode.",
        "assumptions": [
            "The source emits compliant 240x160 AXI frames with SOF on the first pixel and EOL on each line.",
            "For this cover only, mode is fixed to 720p60 (cfg[1:0]=1), s_valid=1, and m_ready=1.",
        ],
    },
    {
        "name": "nn_canvas_mode_1080p30_reachability",
        "top": "nn_canvas_mode_1080p30_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 300,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": ["tests/formal/rtl/nn_canvas_formal.sv", "src/rtl/video/gba_axis_nn_canvas.sv"],
        "claim": "A compliant 240x160 source reaches the first output SOF in 1080p30 mode.",
        "assumptions": [
            "The source emits compliant 240x160 AXI frames with SOF on the first pixel and EOL on each line.",
            "For this cover only, mode is fixed to 1080p30 (cfg[1:0]=2), s_valid=1, and m_ready=1.",
        ],
    },
    {
        "name": "nn_canvas_mode_1080p60_reachability",
        "top": "nn_canvas_mode_1080p60_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 300,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": ["tests/formal/rtl/nn_canvas_formal.sv", "src/rtl/video/gba_axis_nn_canvas.sv"],
        "claim": "A compliant 240x160 source reaches the first output SOF in 1080p60 mode.",
        "assumptions": [
            "The source emits compliant 240x160 AXI frames with SOF on the first pixel and EOL on each line.",
            "For this cover only, mode is fixed to 1080p60 (cfg[1:0]=3), s_valid=1, and m_ready=1.",
        ],
    },
    {
        "name": "ddr_lifecycle_safety",
        "top": "ddr_lifecycle_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": ["tests/formal/rtl/ddr_lifecycle_formal.sv", "src/rtl/common/ddram_mux.sv"],
        "claim": "ROM epoch advances only with a flush issued while quiesced, drained, and free of fatal/soft backend faults; faults block acceptance and sticky fatal faults never auto-clear; command acknowledgements match original sequence.",
        "assumptions": [
            "Command mailbox holds cmd_valid and cmd_payload stable until cmd_ready.",
            "Backend drain and fault inputs are unconstrained for safety; no wall-clock progress claim is made here.",
        ],
    },
    {
        "name": "ddr_lifecycle_reachability",
        "top": "ddr_lifecycle_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": ["tests/formal/rtl/ddr_lifecycle_formal.sv", "src/rtl/common/ddram_mux.sv"],
        "claim": "The lifecycle controller reaches a complete QUIESCE -> FLUSH_ROM (epoch=1) -> RESUME sequence.",
        "assumptions": ["Command mailbox holds cmd_valid and cmd_payload stable until cmd_ready."],
    },
    {
        "name": "ddram_mux_safety_and_round_robin",
        "top": "ddram_mux_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1800,
        "multiclock": False,
        "sources": ["tests/formal/rtl/ddram_mux_formal.sv", "src/rtl/common/ddram_mux.sv"],
        "claim": "The mux preserves request non-loss, single-channel response ownership, latched response address decoding, 4 KiB burst bounds, stale prefetch/read rejection across epoch/write/faults, ch4_write_done gating, and all-subset round-robin grant fairness (<=4 competing grants before any pending channel is served).",
        "assumptions": [
            "Backend stalls, DDRAM_DOUT_READY, DDRAM_DONE, and error inputs are unconstrained for safety.",
            "Command mailbox holds MEM_CMD_VALID/MEM_CMD_PAYLOAD stable until MEM_CMD_READY.",
            "Round-robin fairness is proved per successful grant opportunity; wall-clock completion requires backend progress (DDR AXI backend internals are outside this slice).",
        ],
    },
    {
        "name": "ddram_mux_reachability",
        "top": "ddram_mux_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": ["tests/formal/rtl/ddram_mux_formal.sv", "src/rtl/common/ddram_mux.sv"],
        "claim": "The mux reaches prefetch fill + prefetch hit, ch4 write completion (ch4_write_done), and ROM epoch flush.",
        "assumptions": ["Command mailbox holds MEM_CMD_VALID/MEM_CMD_PAYLOAD stable until MEM_CMD_READY."],
    },
    {
        "name": "frame_capture_e2e_safety",
        "top": "frame_capture_e2e_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/frame_capture_e2e_formal.sv",
            "src/rtl/common/fb_ddr_arbiter.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "With an unbounded symbolic watchpoint BRAM model initialized to arbitrary stale garbage, every published frame guarantees that any Port B read at any pixel word 0..19199 returns the newly written RGB565 pixel pair and never leaks stale game pixels.",
        "assumptions": [
            "The system reset is asserted in the initial formal state.",
            "The symbolic watchpoint model faithfully captures XPM dual-port RAM write-first port-A updates and 1-cycle port-B reads at any constant watch_word_offset in 0..19199; actual AMD XPM parameter binding is checked by tb_frame_capture_descriptor.",
        ],
    },
    {
        "name": "frame_capture_e2e_reachability",
        "top": "frame_capture_e2e_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 20,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/frame_capture_e2e_formal.sv",
            "src/rtl/common/fb_ddr_arbiter.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Sequential pixels reach a non-zero watchpoint word and commit the packed 32-bit RGB565 pair into the watchpoint BRAM model.",
        "assumptions": ["Only the initial system reset and constant watch_word_offset range are constrained."],
    },
    {
        "name": "ddr_axi_backend_safety",
        "top": "ddr_axi_backend_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/ddr_axi_backend_formal.sv",
            "src/rtl/common/ddr_axi_backend.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "The DDR AXI4 master backend preserves mutually exclusive AXI channels, holds AR/AW/W VALID and payloads stable until READY even under watchdog timeout/faults, drops corrupted or faulted read beats, emits exact single-cycle DDRAM_DONE on retirement, flags protocol errors, and keeps FATAL_FAULT sticky.",
        "assumptions": [
            "The system reset is asserted in the initial formal state.",
            "Upstream DDRAM requests and downstream AXI4 slave responses/stalls/errors are fully unconstrained.",
        ],
    },
    {
        "name": "ddr_axi_backend_reachability",
        "top": "ddr_axi_backend_cover",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 30,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/ddr_axi_backend_formal.sv",
            "src/rtl/common/ddr_axi_backend.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "The DDR AXI4 backend reaches a clean 4-beat read, a clean write, a faulted read cleanly drained to DDRAM_DONE, and a sticky FATAL_FAULT escalation.",
        "assumptions": ["Uses shortened watchdog/drain limits (4 cycles) for bounded cover reachability only."],
    },
    {
        "name": "pcm_audio_axis_safety",
        "top": "pcm_audio_axis_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/audio_path_formal.sv",
            "src/rtl/common/gba_pcm_audio_axis.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "The 16-entry PCM AXI4-Stream FIFO matches an independent reference queue unboundedly, packs 16-bit L/R samples left-aligned into 24-bit slots, holds outputs stable under backpressure, and latches overflow_sticky monotonically.",
        "assumptions": [
            "The system reset is asserted in the initial formal state.",
            "sample_ce, sample_left/right, and downstream m_axis_tready are unconstrained.",
        ],
    },
    {
        "name": "pcm_audio_axis_reachability",
        "top": "pcm_audio_axis_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 30,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/audio_path_formal.sv",
            "src/rtl/common/gba_pcm_audio_axis.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "The PCM FIFO reaches full-occupancy simultaneous push+pop without overflow and subsequently witnesses backpressured overflow_sticky.",
        "assumptions": ["Only the initial system reset is constrained."],
    },
    {
        "name": "i2s_transmitter_safety",
        "top": "i2s_transmitter_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/audio_path_formal.sv",
            "src/rtl/common/i2s_transmitter.v",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "The I2S transmitter keeps fractional-N accumulator and divider bounds, toggles MCLK/BCLK/LRCLK strictly on divider enables, emits single-cycle sample_ce with atomic L/R latching on right-channel bit 16, and shifts 16-bit MSB-first serial data accurately.",
        "assumptions": [
            "The system reset is asserted in the initial formal state.",
            "audio_l and audio_r inputs are unconstrained.",
        ],
    },
    {
        "name": "i2s_transmitter_reachability",
        "top": "i2s_transmitter_cover",
        "mode": "cover",
        "engine": "btor btormc",
        "depth": 1250,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/audio_path_formal.sv",
            "src/rtl/common/i2s_transmitter.v",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Under production 100 MHz -> 48 kHz fractional-N divider constants, the I2S transmitter reaches sample_ce and transitions cleanly into left-channel serialization.",
        "assumptions": ["For this reachability cover only, rst_n is asserted on cycle 0 and held high thereafter."],
    },
    {
        "name": "sync_ram_be_safety",
        "top": "sync_ram_be_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/sync_ram_be_formal.sv",
            "src/rtl/gba-core/rtl/SyncRamDualByteEnable_core.sv",
        ],
        "claim": "In deterministic behavioral mode, both write_first and read_first dual-port byte-enable RAMs preserve exact byte masking, non-overlapping byte merges, strict Port B priority on same-address byte collisions, and 1-cycle read return semantics at any symbolic watch_addr.",
        "assumptions": [
            "Applies to the deterministic behavioral mode; XPM BRAM primitive equivalence is checked by tb_sync_ram_dual_collision.",
        ],
    },
    {
        "name": "sync_ram_be_reachability",
        "top": "sync_ram_be_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 10,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/sync_ram_be_formal.sv",
            "src/rtl/gba-core/rtl/SyncRamDualByteEnable_core.sv",
        ],
        "claim": "Witnesses a same-address partial-overlap byte collision where Port A writes bytes 0..1 and Port B writes bytes 1..2 with Port B winning byte 1 and byte 3 preserved.",
        "assumptions": ["Only constant watch_addr is constrained."],
    },
    {
        "name": "axi_lite_ctrl_regs_safety",
        "top": "axi_lite_ctrl_regs_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/axi_lite_ctrl_regs_formal.sv",
            "src/rtl/common/axi_lite_ctrl_regs.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "AXI4-Lite control registers preserve B/R handshake stability, gate all 5 CDC mailbox launches on src_ready, lock in-flight mailbox payloads while busy, flag protocol error on busy MEM_CMD writes, atomically latch frame snapshots on ACK, protect read-only ABI constants, and update REG_COMMIT/REG_SW_RESET accurately.",
        "assumptions": [
            "The system reset is asserted in the initial formal state.",
            "AXI4-Lite master transactions and CDC mailbox ready/ack inputs are unconstrained.",
        ],
    },
    {
        "name": "axi_lite_ctrl_regs_reachability",
        "top": "axi_lite_ctrl_regs_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 25,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/axi_lite_ctrl_regs_formal.sv",
            "src/rtl/common/axi_lite_ctrl_regs.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Witnesses MEM_CMD launch -> ACK readback, busy-write protocol error flagging, atomic frame snapshot ACK latch -> readback, and REG_SW_RESET assertion.",
        "assumptions": ["Only the initial system reset is constrained."],
    },
    {
        "name": "gba_config_mgr_safety",
        "top": "gba_config_mgr_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 1200,
        "multiclock": True,
        "sources": [
            "tests/formal/rtl/gba_config_mgr_formal.sv",
            "src/rtl/top/gba_config_mgr.v",
            "src/rtl/common/cdc_toggle_mailbox.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Across arbitrary clk_axi/clk_core interleavings, gba_config_mgr and its 374-bit cdc_toggle_mailbox atomically update all 18 core configuration fields without tearing, maintain 4-phase CDC safety, merge physical keys cleanly, and derive 5 single-edge action pulses.",
        "assumptions": [
            "Both clock domains share the same system reset epoch (each samples reset for at least two edges before release).",
            "clk_axi and clk_core edges are unconstrained and arbitrarily interleaved.",
        ],
    },
    {
        "name": "gba_config_mgr_reachability",
        "top": "gba_config_mgr_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 600,
        "multiclock": True,
        "sources": [
            "tests/formal/rtl/gba_config_mgr_formal.sv",
            "src/rtl/top/gba_config_mgr.v",
            "src/rtl/common/cdc_toggle_mailbox.sv",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Witnesses an in-flight busy commit coalescing a newer snapshot (0xBEEF) that is subsequently delivered atomically to clk_core alongside an action toggle pulse.",
        "assumptions": ["Both clock domains share the same system reset epoch."],
    },
    {
        "name": "gba_physical_key_mapper_safety",
        "top": "gba_physical_key_mapper_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "depth": 6,
        "timeout_seconds": 900,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/gba_config_mgr_formal.sv",
            "src/rtl/top/gba_config_mgr.v",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "At production DEBOUNCE_CYCLES=1_000_000, gba_physical_key_mapper enforces 2-stage pin synchronization, rejects short glitches, toggles debounced state upon full debounce saturation, and maps pins to the exact 10-bit GBA key vector.",
        "assumptions": [
            "The core reset is asserted in the initial formal state.",
            "External button and switch inputs are unconstrained.",
        ],
    },
    {
        "name": "gba_physical_key_mapper_reachability",
        "top": "gba_physical_key_mapper_cover",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 30,
        "timeout_seconds": 600,
        "multiclock": False,
        "sources": [
            "tests/formal/rtl/gba_config_mgr_formal.sv",
            "src/rtl/top/gba_config_mgr.v",
        ],
        "binding_sources": ["src/rtl/top/zynq_gba_top.v"],
        "claim": "Witnesses a sub-threshold button glitch being rejected cleanly followed by a stable press asserting the mapped GBA direction and switch key bits.",
        "assumptions": ["Uses shortened DEBOUNCE_CYCLES=4 for bounded cover reachability only."],
    },
]


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def version(command: list[str]) -> str:
    completed = subprocess.run(
        command,
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
        timeout=15,
    )
    if completed.returncode != 0:
        raise RuntimeError(f"Tool version probe failed: {command!r}\n{completed.stdout}")
    return completed.stdout.strip()


def make_config(job: dict[str, object], suite_root: pathlib.Path) -> str:
    sources = [ROOT / str(item) for item in job["sources"]]
    for source in sources:
        if not source.is_file():
            raise FileNotFoundError(source)
    include_dir = ROOT / "src/generated/rtl"
    read_sources = " ".join(str(source) for source in sources)
    multiclock = "multiclock on\n" if job["multiclock"] else ""
    depth = f"depth {job['depth']}\n" if "depth" in job else ""
    engine = str(job["engine"])
    return (
        "[options]\n"
        f"mode {job['mode']}\n"
        f"{multiclock}"
        f"{depth}"
        "[engines]\n"
        f"{engine}\n"
        "[script]\n"
        "plugin -i slang\n"
        f"read_slang --std 1800-2017 --formal --allow-use-before-declare -D SYNTHESIS --top {job['top']} "
        f"-I {include_dir} {read_sources}\n"
        f"prep -top {job['top']}\n"
    )


def run_job(job: dict[str, object], sby: pathlib.Path, suite_root: pathlib.Path) -> dict[str, object]:
    job_dir = RUN_DIR / str(job["name"])
    job_dir.mkdir(parents=True, exist_ok=True)
    config_path = RUN_DIR / f"{job['name']}.sby"
    config_path.write_text(make_config(job, suite_root), encoding="utf-8")
    log_path = RUN_DIR / f"{job['name']}.log"
    start = time.monotonic()
    command = [str(sby), "-j", "1", "-d", str(job_dir), str(config_path)]
    print(f"RTL_FORMAL_START {job['name']}", flush=True)
    with log_path.open("w", encoding="utf-8") as log:
        process = subprocess.Popen(
            command,
            cwd=ROOT,
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        try:
            exit_code = process.wait(timeout=int(job["timeout_seconds"]))
            status_path = job_dir / "status"
            status_text = status_path.read_text(encoding="utf-8").strip() if status_path.is_file() else ""
            if exit_code == 0 and status_text.startswith("PASS"):
                status = "PASS"
            elif status_text.startswith("UNKNOWN"):
                status = "UNKNOWN"
            else:
                status = "FAIL"
        except subprocess.TimeoutExpired:
            try:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(timeout=5)
            except (ProcessLookupError, subprocess.TimeoutExpired):
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait()
            status = "TIMEOUT"
            exit_code = None

    source_hashes = {
        str(ROOT / str(source)): sha256(ROOT / str(source))
        for source in list(job["sources"]) + list(job.get("binding_sources", []))
    }
    result = {
        "name": job["name"],
        "status": status,
        "mode": job["mode"],
        "engine": job["engine"],
        "elapsed_seconds": round(time.monotonic() - start, 3),
        "timeout_seconds": job["timeout_seconds"],
        "claim": job["claim"],
        "assumptions": job["assumptions"],
        "sources_sha256": source_hashes,
        "log": str(log_path.relative_to(ROOT)),
        "sby_workdir": str(job_dir.relative_to(ROOT)),
        "exit_code": exit_code,
    }
    print(f"RTL_FORMAL_{status} {job['name']} ({result['elapsed_seconds']:.2f}s)", flush=True)
    return result


def main() -> int:
    global RUN_DIR
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", action="append", help="Run one named proof job; may be repeated.")
    args = parser.parse_args()

    suite_value = os.environ.get("OSS_CAD_SUITE_ROOT")
    if not suite_value:
        raise RuntimeError("OSS_CAD_SUITE_ROOT must point to the pinned OSS CAD Suite release.")
    suite_root = pathlib.Path(suite_value).resolve()
    yosys = suite_root / "bin/yosys"
    sby = suite_root / "bin/sby"
    if not yosys.is_file() or not sby.is_file():
        raise RuntimeError(f"OSS CAD Suite tools are missing under {suite_root}")

    lock = json.loads(LOCK_PATH.read_text(encoding="utf-8"))
    yosys_version = version([str(yosys), "-V"])
    sby_version = version([str(sby), "--version"])
    if lock["yosys_version"] not in yosys_version:
        raise RuntimeError(f"Unexpected Yosys version: {yosys_version}")
    if lock["sby_version"] not in sby_version:
        raise RuntimeError(f"Unexpected SBY version: {sby_version}")

    top_path = ROOT / "src/rtl/top/zynq_gba_top.v"
    top_source = top_path.read_text(encoding="utf-8")
    required_top_wiring = [
        r"gba_sw_reset_sync\s+u_sw_reset_sync\s*\(",
        r"\.clk\s*\(clk_100\)",
        r"\.rst_n\s*\(rst_n\)",
        r"\.reset_async\s*\(w_axi_cfg_sw_reset\)",
        r"\.reset_sync\s*\(w_core_cfg_sw_reset\)",
        r"\.wr_rst_n\s*\(rst_n\s*&&\s*!w_core_cfg_sw_reset\)",
    ]
    if not all(re.search(pattern, top_source) for pattern in required_top_wiring):
        raise RuntimeError("Top-level AXI reset -> synchronizer -> frame capture wiring changed; formal slice binding check failed.")

    required_top_modules = [
        r"axi_lite_ctrl_regs\s+u_axi_regs\s*\(",
        r"gba_config_mgr\s+u_config_mgr\s*\(",
        r"cdc_toggle_mailbox\s*#\s*\(\.WIDTH\(DEBUG_SNAPSHOT_WIDTH\)\)\s+u_debug_snapshot_mailbox\s*\(",
        r"cdc_toggle_mailbox\s*#\s*\(\.WIDTH\(44\)\)\s+u_bios_wr_mailbox\s*\(",
        r"cdc_toggle_mailbox\s*#\s*\(\.WIDTH\(64\)\)\s+u_mem_cmd_mailbox\s*\(",
        r"\.sample_ce\s*\(audio_started\s*\?\s*audio_sample_ce\s*:\s*audio_pcm_tready\)",
        r"gba_pcm_audio_axis\s*#\s*\([\s\S]*?\)\s+u_gba_pcm_audio_axis\s*\(",
        r"gba_frame_capture_bram\s+u_fb_capture\s*\(",
        r"ddram_mux\s+u_ddram_mux\s*\(",
        r"ddr_axi_backend_sv\s*#\s*\([\s\S]*?\)\s+u_backend\s*\(",
    ]
    if not all(re.search(pattern, top_source) for pattern in required_top_modules):
        raise RuntimeError("Top-level custom RTL module instantiation wiring changed; formal slice binding check failed.")

    route_bd_path = ROOT / "src/rtl/video/gba_axis_video_mode_route_bd.v"
    route_bd_source = route_bd_path.read_text(encoding="utf-8")
    if not re.search(r"gba_axis_video_mode_route\s+core\s*\(", route_bd_source):
        raise RuntimeError("gba_axis_video_mode_route_bd wrapper no longer instantiates gba_axis_video_mode_route; binding check failed.")

    selected = JOBS
    if args.only:
        selected_names = {name.strip() for name in args.only}
        unknown = sorted(selected_names - {str(job["name"]) for job in JOBS})
        if unknown:
            raise ValueError(f"Unknown formal job(s): {unknown}")
        selected = [job for job in JOBS if job["name"] in selected_names]
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    run_stamp = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    RUN_DIR = OUTPUT_DIR / "runs" / f"{run_stamp}-{uuid.uuid4().hex[:8]}"
    RUN_DIR.mkdir(parents=True, exist_ok=False)
    results = [run_job(job, sby, suite_root) for job in selected]
    report = {
        "schema_version": 1,
        "python_version": sys.version,
        "oss_cad_suite_release": lock["release"],
        "oss_cad_suite_sha256": lock["sha256"],
        "yosys_version": yosys_version,
        "sby_version": sby_version,
        "selected_jobs": [job["name"] for job in selected],
        "top_reset_binding_check": "PASS",
        "top_module_binding_check": "PASS",
        "route_bd_binding_check": "PASS",
        "execution_policy": {"jobs": 1, "resource_limits": "none"},
        "run_dir": str(RUN_DIR.relative_to(ROOT)),
        "results": results,
        "passed": all(item["status"] == "PASS" for item in results),
    }
    report_text = json.dumps(report, indent=2) + "\n"
    report_path = OUTPUT_DIR / "rtl_formal_report.json"
    report_path.write_text(report_text, encoding="utf-8")
    TOP_REPORT_PATH.write_text(report_text, encoding="utf-8")
    if FLOW_OUTPUT_BASE != (ROOT / "build/fpga-flow").resolve():
        CANONICAL_OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
        (CANONICAL_OUTPUT_DIR / "rtl_formal_report.json").write_text(report_text, encoding="utf-8")
        CANONICAL_TOP_REPORT_PATH.write_text(report_text, encoding="utf-8")
    if report["passed"]:
        print(f"RTL_FORMAL_PASS report={report_path}", flush=True)
        return 0
    print(f"RTL_FORMAL_FAIL report={report_path}", flush=True)
    return 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:  # leave a structured failure record in the run log
        print(f"RTL_FORMAL_ERROR {error}", file=sys.stderr, flush=True)
        raise
