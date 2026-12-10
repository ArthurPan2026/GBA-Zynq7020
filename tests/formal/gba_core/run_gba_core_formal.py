#!/usr/bin/env python3
"""运行 GBA Core VHDL/SV 形式化验证套件（9 大核心子系统，共 18 项无界证明与可达覆盖）。"""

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
LOCK_PATH = ROOT / "tests/formal/rtl/toolchain.lock.json"
FLOW_OUTPUT_BASE = pathlib.Path(
    os.environ.get("FPGA_FLOW_OUTPUT_DIR", str(ROOT / "build/fpga-flow"))
).resolve()
OUTPUT_DIR = FLOW_OUTPUT_BASE / "rtl_core_formal"
TOP_REPORT_PATH = FLOW_OUTPUT_BASE / "rtl_core_formal_report.json"
CANONICAL_OUTPUT_DIR = ROOT / "build/fpga-flow/rtl_core_formal"
CANONICAL_TOP_REPORT_PATH = ROOT / "build/fpga-flow/rtl_core_formal_report.json"

IN_FIELDS = ("[din]", "[adr]", "[rnw]", "[ena]", "[acc]", "[bena]", "[rst]")
OUT_FIELDS = ("[dout]", "[done]")
RE_MOD_Z = re.compile(r"^  connect\s+\S+\s+\d+'z+(?:\s+#.*)?$")
RE_Z_TOK = re.compile(r"\b(\d+)'z+\b")

AIG_PDR_PREP = (
    "opt -full\n"
    "techmap\n"
    "opt -fast\n"
    "setundef -zero -params -undriven -init\n"
    "opt_clean"
)

AIG_PDR_GPIO_PREP = (
    "opt -full\n"
    "techmap\n"
    "opt -fast\n"
    "setundef -zero -params -undriven -init\n"
    "setattr -unset init w:GPIO_Din_o\n"
    "opt_clean"
)

JOBS: list[dict[str, object]] = [
    # 1) 2-way Set-Associative Cache
    {
        "name": "gba_cache_safety",
        "kind": "vhdl",
        "top": "gba_cache_formal",
        "mode": "prove",
        "engine": "abc pdr",
        "timeout_seconds": 300,
        "prep_extra": "memory_map\nsetundef -zero -undriven -init",
        "mem_sources": ["tests/formal/gba_core/common/mem_formal_stubs.vhd"],
        "sources": [
            "src/rtl/gba-core/rtl/cache.vhd",
            "tests/formal/gba_core/gba_cache_formal.vhd",
        ],
        "use_proc_bus": False,
        "claim": "2路组相联只读缓存关机清零无泄漏、清零未完成不命中、命中数据与ROM真值严格一致且外部读地址对齐。",
    },
    {
        "name": "gba_cache_cover",
        "kind": "vhdl",
        "top": "gba_cache_formal",
        "mode": "cover",
        "engine": "btor btormc",
        "depth": 35,
        "timeout_seconds": 180,
        "mem_sources": ["tests/formal/gba_core/common/mem_formal_stubs.vhd"],
        "sources": [
            "src/rtl/gba-core/rtl/cache.vhd",
            "tests/formal/gba_core/gba_cache_formal.vhd",
        ],
        "use_proc_bus": False,
        "claim": "可达覆盖：缓存清零 -> 至少 2 次 miss 回填 -> 至少 3 次命中 -> 再关机清空。",
    },
    # 2) GPIO / Solar / S-3511A RTC / Rumble
    {
        "name": "gba_gpio_solar_rtc_safety",
        "kind": "vhdl",
        "top": "gba_gpio_solar_rtc_formal",
        "mode": "prove",
        "engine": "abc pdr",
        "timeout_seconds": 300,
        "prep_extra": AIG_PDR_GPIO_PREP,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_system.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_gpioRTCSolarGyro.vhd",
            "tests/formal/gba_core/gba_gpio_solar_rtc_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "太阳传感器阈值判定与 RTC 严格隔离、CS=0 轮询不误置 RTC_inuse、GPIO_done 单拍对齐与震动门控安全。",
    },
    {
        "name": "gba_gpio_solar_rtc_cover",
        "kind": "vhdl",
        "top": "gba_gpio_solar_rtc_formal",
        "mode": "cover",
        "engine": "btor btormc",
        "depth": 70,
        "timeout_seconds": 180,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_system.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_gpioRTCSolarGyro.vhd",
            "tests/formal/gba_core/gba_gpio_solar_rtc_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：光照计阈值翻转（0->1）以及独立场景下 RTC_inuse=1。",
    },
    # 3) GPU Timing & DISPSTAT IRQ
    {
        "name": "gba_gpu_timing_safety",
        "kind": "vhdl",
        "top": "gba_gpu_timing_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "timeout_seconds": 300,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_display.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_gpu_timing.vhd",
            "tests/formal/gba_core/gba_gpu_timing_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "PPU 扫描行单步无越界、VBlank 触发与 DISPSTAT 标志位归纳契约、3路 LCD 中断使能门控无泄漏。",
    },
    {
        "name": "gba_gpu_timing_cover",
        "kind": "vhdl",
        "top": "gba_gpu_timing_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 120,
        "timeout_seconds": 180,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_display.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_gpu_timing.vhd",
            "tests/formal/gba_core/gba_gpu_timing_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：通过 MMIO 写 DISPSTAT 后扫描行推进至第 1 行并触发 HBlank IRQ。",
    },
    # 4) 4-Channel Timer & Count-up Cascade
    {
        "name": "gba_timer_safety",
        "kind": "vhdl",
        "top": "gba_timer_formal",
        "mode": "prove",
        "engine": "abc pdr",
        "timeout_seconds": 300,
        "prep_extra": AIG_PDR_PREP,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_timer.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_timer_module.vhd",
            "src/rtl/gba-core/rtl/gba_timer.vhd",
            "tests/formal/gba_core/gba_timer_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "4路定时器复位清零、IRQ/启停门控无泄漏，且 Count-up 级联模式下严格隔离系统时钟增量。",
    },
    {
        "name": "gba_timer_cover",
        "kind": "vhdl",
        "top": "gba_timer_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 25,
        "timeout_seconds": 180,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_timer.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_timer_module.vhd",
            "src/rtl/gba-core/rtl/gba_timer.vhd",
            "tests/formal/gba_core/gba_timer_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：TM0 溢出级联触发 TM1 Count-up 并打出 IRP_Timer(1)。",
    },
    # 5) 4-Channel DMA Priority & Bus Mutex
    {
        "name": "gba_dma_safety",
        "kind": "vhdl",
        "top": "gba_dma_formal",
        "mode": "prove",
        "engine": "abc pdr",
        "timeout_seconds": 300,
        "prep_extra": AIG_PDR_PREP,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_dma.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_dma_module.vhd",
            "src/rtl/gba-core/rtl/gba_dma.vhd",
            "tests/formal/gba_core/gba_dma_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "DMA 静态优先级 0>1>2>3 裁决、总线占用一致性、4路完成中断单拍互斥与 IRQ 使能门控。",
    },
    {
        "name": "gba_dma_cover",
        "kind": "vhdl",
        "top": "gba_dma_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 40,
        "timeout_seconds": 180,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_dma.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_dma_module.vhd",
            "src/rtl/gba-core/rtl/gba_dma.vhd",
            "tests/formal/gba_core/gba_dma_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：配置 DMA0 完成真实总线读写传输并触发 IRP_DMA(0)。",
    },
    # 6) DirectSound FIFO & DMA Request
    {
        "name": "gba_sound_dma_safety",
        "kind": "vhdl",
        "top": "gba_sound_dma_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "timeout_seconds": 300,
        "mem_sources": ["src/rtl/gba-core/rtl/SyncFifo.vhd"],
        "sources": [
            "src/rtl/gba-core/rtl/reggba_sound.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_sound_dma.vhd",
            "tests/formal/gba_core/gba_sound_dma_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "DirectSound FIFO 计数严格位于 0..7、左右声道静音门控、定时器/开关门控及 Reset_FIFO 归零安全。",
    },
    {
        "name": "gba_sound_dma_cover",
        "kind": "vhdl",
        "top": "gba_sound_dma_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 30,
        "timeout_seconds": 180,
        "mem_sources": ["src/rtl/gba-core/rtl/SyncFifo.vhd"],
        "sources": [
            "src/rtl/gba-core/rtl/reggba_sound.vhd",
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "src/rtl/gba-core/rtl/gba_sound_dma.vhd",
            "tests/formal/gba_core/gba_sound_dma_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：向 FIFO_A 写入采样并由 Timer 消费产出非零左声道 PCM 与 dma_req。",
    },
    # 7) Joypad KEYCNT & Statemanager Mutex
    {
        "name": "gba_joypad_statemgr_safety",
        "kind": "vhdl",
        "top": "gba_joypad_statemgr_formal",
        "mode": "prove",
        "engine": "abc pdr",
        "timeout_seconds": 300,
        "prep_extra": AIG_PDR_PREP,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_keypad.vhd",
            "src/rtl/gba-core/rtl/gba_joypad.vhd",
            "src/rtl/gba-core/rtl/gba_statemanager.vhd",
            "tests/formal/gba_core/gba_joypad_statemgr_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "KEYCNT IRQ 使能/OR空掩码/AND全键匹配门控，以及 Statemanager 存取档绝对互斥、忙/关机门控与槽位地址对齐。",
    },
    {
        "name": "gba_joypad_statemgr_cover",
        "kind": "vhdl",
        "top": "gba_joypad_statemgr_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 20,
        "timeout_seconds": 180,
        "sources": [
            "src/rtl/gba-core/rtl/reggba_keypad.vhd",
            "src/rtl/gba-core/rtl/gba_joypad.vhd",
            "src/rtl/gba-core/rtl/gba_statemanager.vhd",
            "tests/formal/gba_core/gba_joypad_statemgr_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：Joypad AND 模式中断触发，以及 Statemanager 存取档双路径可达。",
    },
    # 8) MemoryMux Decode, BIOS_IF 0x03007FF8 & GPIO Routing
    {
        "name": "gba_memorymux_safety",
        "kind": "vhdl",
        "top": "gba_memorymux_formal",
        "mode": "prove",
        "engine": "abc pdr",
        "timeout_seconds": 300,
        "prep_extra": AIG_PDR_PREP,
        "mem_sources": ["tests/formal/gba_core/common/gba_memorymux_mem_stub.vhd"],
        "sources": [
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "tests/formal/gba_core/common/gba_memorymux_stubs.vhd",
            "src/rtl/gba-core/rtl/gba_memorymux.vhd",
            "tests/formal/gba_core/gba_memorymux_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "读操作零写副作用、0x03007FF8 (BIOS_IF) 读写不因 PC_in_BIOS 丢失、GPIO 路由受 specialmodule 与 0x080000Cx 严格限定、Open-bus 零污染。",
    },
    {
        "name": "gba_memorymux_cover",
        "kind": "vhdl",
        "top": "gba_memorymux_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 25,
        "timeout_seconds": 180,
        "mem_sources": ["tests/formal/gba_core/common/gba_memorymux_mem_stub.vhd"],
        "sources": [
            "src/rtl/gba-core/rtl/reg_savestates.vhd",
            "tests/formal/gba_core/common/gba_memorymux_stubs.vhd",
            "src/rtl/gba-core/rtl/gba_memorymux.vhd",
            "tests/formal/gba_core/gba_memorymux_formal.vhd",
        ],
        "use_proc_bus": True,
        "claim": "可达覆盖：IWRAM 0x03007FF8 写后读回、GPIO 0x080000C4 读路由与 Open-bus 响应完成。",
    },
    # 9) Top-Level IRQ / W1C / HALT Wake Arbitration (SV + VHDL structural binding check)
    {
        "name": "gba_irq_halt_arb_safety",
        "kind": "sv",
        "top": "gba_irq_halt_arb_formal",
        "mode": "prove",
        "engine": "smtbmc bitwuzla",
        "timeout_seconds": 180,
        "sources": ["tests/formal/gba_core/gba_irq_halt_arb_formal.sv"],
        "binding_sources": ["src/rtl/gba-core/rtl/gba_top.vhd"],
        "claim": "W1C 清位与硬件中断（含 VBlank 兜底）同拍竞争不丢中断，cpu_halt_wake 解耦于 IME，cpu_IRP 严格受 IME 门控。",
    },
    {
        "name": "gba_irq_halt_arb_cover",
        "kind": "sv",
        "top": "gba_irq_halt_arb_formal",
        "mode": "cover",
        "engine": "smtbmc bitwuzla",
        "depth": 15,
        "timeout_seconds": 120,
        "sources": ["tests/formal/gba_core/gba_irq_halt_arb_formal.sv"],
        "binding_sources": ["src/rtl/gba-core/rtl/gba_top.vhd"],
        "claim": "可达覆盖：同拍 W1C+VBlank 竞争保留置位，以及 IME=0 下 VBlank 兜底唤醒 HALT 且 cpu_irp=0。",
    },
]

RUN_DIR = OUTPUT_DIR / "runs" / "pending"


def sha256(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_gba_top_irq_halt_binding() -> None:
    """校验 gba_top.vhd 的 IRQ/HALT 仲裁核心语句与 gba_irq_halt_arb_formal.sv 保持结构一致。"""
    top_vhd = (ROOT / "src/rtl/gba-core/rtl/gba_top.vhd").read_text(encoding="utf-8")
    required_snippets = [
        "if (IF_written = '1') then",
        "irp_next := irp_next and not REG_IRP_IF;",
        "if (vblank_trigger = '1' and DISPSTAT_debug(3) = '1') then",
        "if ((irp_next and REG_IRP_IE) /= x\"0000\") then",
        "cpu_halt_wake <= '1';",
        "if (REG_IME(0) = '1') then",
        "cpu_IRP <= '1';",
        "if (REG_HALTCNT_written = '1' and loading_savestate = '0') then",
    ]
    missing = [s for s in required_snippets if s not in top_vhd]
    if missing:
        raise RuntimeError(
            "gba_top.vhd IRQ/HALT 逻辑与 gba_irq_halt_arb_formal.sv 结构绑定校验失败，缺失语句: "
            + ", ".join(missing)
        )


def resolve_suite_root() -> pathlib.Path:
    suite_value = os.environ.get("OSS_CAD_SUITE_ROOT")
    if suite_value:
        return pathlib.Path(suite_value).resolve()
    lock = json.loads(LOCK_PATH.read_text(encoding="utf-8"))
    default_root = pathlib.Path.home() / ".local/share/oss-cad-suite" / lock["release"]
    if (default_root / "bin/sby").is_file():
        return default_root.resolve()
    raise RuntimeError("OSS_CAD_SUITE_ROOT 未设置且默认路径未找到锁定版本的 OSS CAD Suite。")


def tool_version(cmd: list[str], env: dict[str, str]) -> str:
    res = subprocess.run(cmd, env=env, capture_output=True, text=True, check=True)
    return (res.stdout or res.stderr).strip()


def generate_proc_bus_formal(out_path: pathlib.Path) -> pathlib.Path:
    src = (ROOT / "src/rtl/gba-core/rtl/proc_bus_gba.vhd").read_text(encoding="utf-8")
    if "   goutput :" not in src:
        raise RuntimeError("proc_bus_gba.vhd 格式异常，无法生成形式化 proc_bus 镜像。")
    head = src.split("   goutput :")[0]
    tail = (
        "\n   -- 形式化专用零三态占位（仅用于 SBY 临时工作目录，不修改 src/ 生产 RTL）\n"
        "   proc_bus.done <= proc_bus.ena;\n"
        "   proc_bus.Dout <= proc_bus.Din;\n"
        "end architecture;\n"
    )
    out = (head + tail).replace(
        " := ((others => 'Z'), (others => 'Z'), (others => 'Z'), 'Z', 'Z', 'Z', \"ZZ\", \"ZZZZ\", 'Z')",
        "",
    )
    out_path.write_text(out, encoding="utf-8")
    return out_path


def clean_ghdl_rtlil(raw_text: str) -> str:
    """移除 GHDL 对 VHDL inout 记录端口生成的幽灵 1'z 自赋值，并将 proc_bus 字段端口方向显式化。"""
    out: list[str] = []
    cur_wires: list[str] = []
    cur_body: list[str] = []
    in_mod = False
    in_cell = False
    sink_idx = 0
    for line in raw_text.splitlines():
        if line.startswith("module "):
            in_mod = True
            in_cell = False
            cur_wires = []
            cur_body = [line]
            continue
        if in_mod and line == "end":
            out.append(cur_body[0])
            out.extend(cur_wires)
            out.extend(cur_body[1:])
            out.append(line)
            in_mod = False
            continue
        if in_mod:
            if line.startswith("  cell "):
                in_cell = True
            elif line == "  end":
                in_cell = False
            elif not in_cell:
                if RE_MOD_Z.match(line):
                    continue
                if line.startswith("  wire ") and " inout " in line:
                    is_master = "gb_bus_out[" in line
                    if any(f in line for f in IN_FIELDS):
                        line = line.replace(" inout ", " output " if is_master else " input ", 1)
                    elif any(f in line for f in OUT_FIELDS):
                        line = line.replace(" inout ", " input " if is_master else " output ", 1)
                elif line.startswith("  connect ") and "'z" in line:
                    parts = line.split("#", 1)

                    def _repl(m: re.Match[str]) -> str:
                        nonlocal sink_idx
                        w = int(m.group(1))
                        name = f"\\$zopen_{sink_idx}"
                        sink_idx += 1
                        cur_wires.append(f"  wire width {w} {name}" if w > 1 else f"  wire {name}")
                        return name

                    line = RE_Z_TOK.sub(_repl, parts[0]) + ("#" + parts[1] if len(parts) > 1 else "")
            cur_body.append(line)
        else:
            out.append(line)
    return "\n".join(out) + "\n"


def elaborate_vhdl_to_clean_il(
    job: dict[str, object],
    job_dir: pathlib.Path,
    proc_bus_path: pathlib.Path,
    yosys: pathlib.Path,
    ghdl: pathlib.Path,
    env: dict[str, str],
) -> pathlib.Path:
    ghdl_wd = job_dir / "ghdl_work"
    ghdl_wd.mkdir(parents=True, exist_ok=True)
    flags = ["--std=08", "-frelaxed", "-fsynopsys"]
    mem_sources = [ROOT / str(p) for p in job.get("mem_sources", [])]
    for src in mem_sources:
        if not src.is_file():
            raise FileNotFoundError(src)
    if mem_sources:
        subprocess.run(
            [str(ghdl), "-a", *flags, "--work=mem", f"--workdir={ghdl_wd}", *[str(s) for s in mem_sources]],
            cwd=ghdl_wd,
            env=env,
            check=True,
            capture_output=True,
            text=True,
        )
        flags.append(f"-P{ghdl_wd}")

    vhdl_files: list[pathlib.Path] = []
    if job.get("use_proc_bus", False):
        vhdl_files.append(proc_bus_path)
    for item in job["sources"]:
        p = ROOT / str(item)
        if not p.is_file():
            raise FileNotFoundError(p)
        vhdl_files.append(p)

    raw_il = job_dir / "raw.il"
    top = str(job["top"])
    yosys_script = f"ghdl {' '.join(flags)} {' '.join(str(p) for p in vhdl_files)} -e {top}; write_rtlil {raw_il}"
    res = subprocess.run(
        [str(yosys), "-m", "ghdl", "-q", "-p", yosys_script],
        cwd=ghdl_wd,
        env=env,
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise RuntimeError(f"GHDL/Yosys 展开失败 ({job['name']}):\n{res.stderr[-1200:]}")

    clean_il = job_dir / "clean.il"
    clean_il.write_text(clean_ghdl_rtlil(raw_il.read_text(encoding="utf-8")), encoding="utf-8")
    return clean_il


def make_sby_config(job: dict[str, object], clean_il: pathlib.Path | None) -> str:
    depth = f"depth {job['depth']}\n" if "depth" in job else ""
    engine = str(job["engine"])
    top = str(job["top"])
    if job["kind"] == "vhdl":
        assert clean_il is not None
        prep_extra = str(job.get("prep_extra", ""))
        extra_block = (prep_extra + "\n") if prep_extra else ""
        return (
            "[options]\n"
            f"mode {job['mode']}\n"
            f"{depth}"
            "[engines]\n"
            f"{engine}\n"
            "[script]\n"
            f"read_rtlil {clean_il}\n"
            f"prep -top {top} -flatten\n"
            f"{extra_block}"
        )
    sources = " ".join(str(ROOT / str(s)) for s in job["sources"])
    return (
        "[options]\n"
        f"mode {job['mode']}\n"
        f"{depth}"
        "[engines]\n"
        f"{engine}\n"
        "[script]\n"
        "plugin -i slang\n"
        f"read_slang --std 1800-2017 --formal -D FORMAL --top {top} {sources}\n"
        f"prep -top {top}\n"
    )


def run_job(
    job: dict[str, object],
    sby: pathlib.Path,
    yosys: pathlib.Path,
    ghdl: pathlib.Path,
    proc_bus_path: pathlib.Path,
    env: dict[str, str],
) -> dict[str, object]:
    job_dir = RUN_DIR / str(job["name"])
    job_dir.mkdir(parents=True, exist_ok=True)
    log_path = RUN_DIR / f"{job['name']}.log"
    start = time.monotonic()
    print(f"RTL_CORE_FORMAL_START {job['name']}", flush=True)

    clean_il: pathlib.Path | None = None
    if job["kind"] == "vhdl":
        clean_il = elaborate_vhdl_to_clean_il(job, job_dir, proc_bus_path, yosys, ghdl, env)

    config_path = RUN_DIR / f"{job['name']}.sby"
    config_path.write_text(make_sby_config(job, clean_il), encoding="utf-8")
    sby_work = job_dir / "sby"
    command = [str(sby), "-f", "-j", "1", "-d", str(sby_work), str(config_path)]

    with log_path.open("w", encoding="utf-8") as log:
        process = subprocess.Popen(
            command,
            cwd=ROOT,
            env=env,
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        try:
            exit_code = process.wait(timeout=int(job["timeout_seconds"]))
            status_path = sby_work / "status"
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

    all_inputs = list(job["sources"]) + list(job.get("mem_sources", [])) + list(job.get("binding_sources", []))
    if job.get("use_proc_bus", False):
        all_inputs.append("src/rtl/gba-core/rtl/proc_bus_gba.vhd")
    source_hashes = {str(ROOT / str(s)): sha256(ROOT / str(s)) for s in all_inputs}
    elapsed = round(time.monotonic() - start, 3)
    result = {
        "name": job["name"],
        "status": status,
        "mode": job["mode"],
        "engine": job["engine"],
        "elapsed_seconds": elapsed,
        "timeout_seconds": job["timeout_seconds"],
        "claim": job["claim"],
        "sources_sha256": source_hashes,
        "log": str(log_path.relative_to(ROOT)),
        "sby_workdir": str(sby_work.relative_to(ROOT)),
        "exit_code": exit_code,
    }
    print(f"RTL_CORE_FORMAL_{status} {job['name']} ({elapsed:.2f}s)", flush=True)
    return result


def main() -> int:
    global RUN_DIR
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", action="append", help="仅运行指定名称的证明任务，可重复指定。")
    args = parser.parse_args()

    verify_gba_top_irq_halt_binding()

    suite_root = resolve_suite_root()
    bin_dir = suite_root / "bin"
    yosys = bin_dir / "yosys"
    sby = bin_dir / "sby"
    ghdl = bin_dir / "ghdl"
    for tool in (yosys, sby, ghdl):
        if not tool.is_file():
            raise RuntimeError(f"缺少形式化工具: {tool}")

    env = os.environ.copy()
    env["PATH"] = f"{bin_dir}:{suite_root / 'libexec'}:{env.get('PATH', '')}"

    lock = json.loads(LOCK_PATH.read_text(encoding="utf-8"))
    yosys_ver = tool_version([str(yosys), "-V"], env)
    sby_ver = tool_version([str(sby), "--version"], env)
    if lock["yosys_version"] not in yosys_ver:
        raise RuntimeError(f"Yosys 版本不匹配锁定值: {yosys_ver}")
    if lock["sby_version"] not in sby_ver:
        raise RuntimeError(f"SBY 版本不匹配锁定值: {sby_ver}")

    selected = JOBS
    if args.only:
        wanted = set(args.only)
        selected = [j for j in JOBS if j["name"] in wanted]
        missing = wanted - {str(j["name"]) for j in selected}
        if missing:
            raise RuntimeError(f"未知形式化任务名: {', '.join(sorted(missing))}")

    run_id = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()) + "-" + uuid.uuid4().hex[:8]
    RUN_DIR = OUTPUT_DIR / "runs" / run_id
    RUN_DIR.mkdir(parents=True, exist_ok=True)
    proc_bus_path = generate_proc_bus_formal(RUN_DIR / "proc_bus_formal.vhd")

    t0 = time.monotonic()
    results = [run_job(job, sby, yosys, ghdl, proc_bus_path, env) for job in selected]
    passed = all(r["status"] == "PASS" for r in results)

    report = {
        "status": "PASS" if passed else "FAIL",
        "run_id": run_id,
        "elapsed_seconds": round(time.monotonic() - t0, 3),
        "oss_cad_suite_release": lock["release"],
        "oss_cad_suite_sha256": lock["sha256"],
        "yosys_version": yosys_ver,
        "sby_version": sby_ver,
        "job_count": len(results),
        "jobs": results,
    }
    report_text = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
    TOP_REPORT_PATH.parent.mkdir(parents=True, exist_ok=True)
    TOP_REPORT_PATH.write_text(report_text, encoding="utf-8")
    if CANONICAL_TOP_REPORT_PATH != TOP_REPORT_PATH:
        CANONICAL_TOP_REPORT_PATH.parent.mkdir(parents=True, exist_ok=True)
        CANONICAL_TOP_REPORT_PATH.write_text(report_text, encoding="utf-8")

    if passed:
        print(f"RTL_CORE_FORMAL_PASS ({len(results)}/{len(results)} jobs, {report['elapsed_seconds']:.2f}s)", flush=True)
        return 0
    failed = [str(r["name"]) for r in results if r["status"] != "PASS"]
    print(f"RTL_CORE_FORMAL_FAIL failed={', '.join(failed)}", flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
