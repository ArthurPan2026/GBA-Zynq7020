"""Run the storage and audio boundary tests with the Vivado simulator."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/gba-balance"
out.mkdir(parents=True, exist_ok=True)
tests = root / "tests/rtl"
core = root / "src/rtl/gba-core/rtl"
audio = root / "ip-repo/embedded-audio-ip"
ip = audio / "ip_repo/ArthurPanFPGA/embedded_audio_ip/src"
storage = tests / "tb_gba_storage.vhd"
drawer = (core / "gba_gpu_drawer.vhd").read_text()
bench = storage.read_text()
for start, end in [("type tPixelArray", "signal pixel_smooth : std_logic_vector(14 downto 0);"),
                   ("-- History is retained", "pixel_smooth <= history_q(history_bank);")]:
    excerpt = drawer[drawer.index(start):drawer.index(end)+len(end)]
    if " ".join(excerpt.split()) not in " ".join(bench.split()):
        raise RuntimeError(f"Stale storage fixture at {start}")


def run(*cmd):
    subprocess.run(cmd, cwd=out, check=True)


run("xvhdl", "--2008", core / "SyncFifo.vhd", storage)
run("xvlog", "-sv", "-d", "EA_SIM", ip / "ea_clock.v",
    *sorted(ip.glob("*.sv")), audio / "ip/adapters/ea_held_pcm.sv",
    root / "src/rtl/common/gba_pcm_audio_axis.sv",
    tests / "tb_pcm_transition.sv", tests / "tb_gba_audio_safe.sv",
    tests / "tb_embedded_audio_bridge.sv", tests / "tb_gba_pcm_audio_axis.sv",
    tests / "tb_gba_managed.sv")
for name in ["tb_pcm_transition", "tb_gba_pcm_audio_axis", "tb_embedded_audio_bridge",
             "tb_gba_storage", "tb_gba_audio_safe", "tb_gba_managed"]:
    result = subprocess.run(["xelab", "-a", "-R", "--timescale", "1ns/1ps", name], cwd=out,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout, flush=True)
    result.check_returncode()
    marker = "GBA_AUDIO_BRIDGE_PASS" if name == "tb_embedded_audio_bridge" else "TEST_PASS:"
    if marker not in result.stdout or "Fatal:" in result.stdout:
        raise RuntimeError(name)
