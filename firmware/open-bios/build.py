"""Rebuild the BIOS from the pinned ARM7TDMI sources. No network required."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
MEM = HERE.parents[1] / "src/rtl/gba-core/rtl/gba_bios.mem"


def assemble(prefix):
    with tempfile.TemporaryDirectory() as d:
        obj = Path(d) / "bios.o"
        image = Path(d) / "bios.bin"
        subprocess.run([prefix + "as", "entrypoint.s", "-mcpu=arm7tdmi", "-o", obj],
                       cwd=HERE / "upstream", check=True)
        subprocess.run([prefix + "objcopy", obj, image, "-O", "binary"], check=True)
        data = image.read_bytes()
    if len(data) != 16384:
        raise ValueError("expected 16 KiB BIOS")
    return data


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--prefix", default="arm-none-eabi-")
    parser.add_argument("--binary", type=Path, help="optional binary for offline tests")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--write", action="store_true")
    group.add_argument("--check", action="store_true")
    args = parser.parse_args()
    data = assemble(args.prefix)
    lines = b"".join(f"{int.from_bytes(data[i:i+4], 'little'):08X}\n".encode("ascii")
                     for i in range(0, len(data), 4))
    if args.write:
        MEM.write_bytes(lines)
    elif lines != MEM.read_bytes().replace(b"\r\n", b"\n"):
        raise SystemExit("gba_bios.mem differs from assembler output")
    if args.binary:
        args.binary.write_bytes(data)
    print("BIOS_SHA256", hashlib.sha256(data).hexdigest())


if __name__ == "__main__":
    main()
