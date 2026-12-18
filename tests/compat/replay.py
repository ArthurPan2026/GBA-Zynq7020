"""Run one ROM per process. Each successful invocation emits a JSON record."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path
import gzip
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
MEDIA = {"auto": 0, "sram": 1, "flash512": 2, "flash1m": 3, "eeprom": 4, "eeprom512": 5}


def identify(data):
    for tag, kind in [(b"FLASH1M_V", "flash1m"), (b"FLASH512_V", "flash512"),
                      (b"FLASH_V", "flash512"), (b"SRAM_V", "sram"), (b"SRAM_F_V", "sram")]:
        if tag in data:
            return kind
    return "auto"  # EEPROM address length is inferred from DMA.


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def run(data, profile, frames, busy, restart, media, binary, stimulus="standard"):
    if not 202 <= len(data) <= 32 << 20:
        raise ValueError("ROM outside supported size range")
    if profile == "generic":
        media = "auto"
    elif media is None:
        media = identify(data)
    delay = busy if profile == "stress" else 0 if profile == "board" else 1
    if not 1 <= frames <= 36000 or not 0 <= delay <= 10000000:
        raise ValueError("invalid cycle or frame count")
    if restart and (media != "flash512" or profile != "stress"):
        raise ValueError("retained restart needs the flash512 stress profile")
    exe = Path(binary).resolve()
    result = subprocess.run([str(exe), profile, str(frames), str(delay), str(MEDIA[media]),
                             str(int(restart)), stimulus], cwd=ROOT, input=data, capture_output=True,
                            timeout=300, check=True)
    events = []
    for line in result.stdout.decode("ascii").splitlines():
        kind, *fields = line.split()
        events.append(dict(event=kind, **dict(pair.split("=", 1) for pair in fields)))
    if sum(x["event"] == "result" for x in events) != 1 + restart:
        raise ValueError("missing replay result")
    mem = ROOT / "src/rtl/gba-core/rtl/gba_bios.mem"
    bios = b"".join(int(w, 16).to_bytes(4, "little") for w in mem.read_text().split())
    if len(bios) != 16384:
        raise ValueError("unexpected fallback BIOS size")
    return dict(schema=1, rom_sha256=sha256(data).hexdigest(), size=len(data),
                model="libmgba-0.9.3", runner_sha256=digest(exe), profile=profile,
                bios="HLE" if profile == "generic" else sha256(bios).hexdigest(),
                media=media, frames=frames, busy=delay, restart=restart,
                stimulus=stimulus, events=events)


if __name__ == "__main__":
    p = ArgumentParser(description=__doc__)
    p.add_argument("rom", help="path to an uncompressed ROM or - for stdin")
    p.add_argument("--gzip", action="store_true", help="read a gzip stream from stdin")
    p.add_argument("--binary", default="build/cart-replay")
    p.add_argument("--profile", choices=["generic", "board", "stress"], required=True)
    p.add_argument("--frames", type=int, default=3800)
    p.add_argument("--busy", type=int, help="first erase cycles under stress (1 keeps native timing)")
    p.add_argument("--restart", action="store_true")
    p.add_argument("--media", choices=MEDIA)
    p.add_argument("--input", choices=["standard", "select", "reader"], default="standard")
    a = p.parse_args()
    if (a.busy is None) == (a.profile == "stress") or a.busy is not None and a.busy < 1:
        p.error("only stress requires --busy >= 1")
    if a.gzip and a.rom != "-":
        p.error("--gzip requires stdin")
    with (gzip.GzipFile(fileobj=sys.stdin.buffer) if a.gzip else
          sys.stdin.buffer if a.rom == "-" else open(a.rom, "rb")) as src:
        blob = src.read((32 << 20)+1)
    print(json.dumps(run(blob, a.profile, a.frames, a.busy, a.restart, a.media, a.binary, a.input)))
