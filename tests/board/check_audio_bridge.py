"""Check the ordered audio snapshots of a single JTAG regression."""
import argparse
import json
from pathlib import Path


def fields(line):
    result = {}
    for token in line.split():
        key, value = token.split("=", 1)
        if key in result:
            raise ValueError(f"duplicate {key}")
        result[key] = value
    return result


def inspect(logs):
    snapshots = []
    for path in logs:
        route = None
        count = 0
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("[CMD] audio rate="):
                if route is not None:
                    raise ValueError(f"{path}: missing IP snapshot")
                route = fields(line.removeprefix("[CMD] audio "))
                expected = dict(rate="48000", bits="16", route="idle", err="0", pcm_overflow="0")
                if any(route.get(k) != v for k, v in expected.items()) or route["path"] != route["requested"]:
                    raise ValueError(line)
            if not line.startswith("[AUDIO_IP] "):
                continue
            if route is None:
                raise ValueError(f"{path}: no preceding audio status")
            values = {k: int(v) for k, v in fields(line.removeprefix("[AUDIO_IP] ")).items()}
            enabled = route["path"] == "I2S" and route["mute"] == "0" and int(route["vol"]) > 0
            if values["valid"] != 1 or values["status"] != (3 if enabled else 1):
                raise ValueError(line)
            if any(values[k] for k in ("flags", "underrun_lo", "monitor_drop_lo", "max_gap_lo")):
                raise ValueError(line)
            if snapshots:
                prev = snapshots[-1]
                delta = [(values[k] - prev[k]) & 0xffffffff for k in ("frames_lo", "played_lo")]
                if prev["epoch"] != values["epoch"] or not 0 < delta[0] < 2**31 or delta[0] != delta[1]:
                    raise ValueError(f"{path}: inconsistent frame counts {delta}")
            snapshots.append(dict(path=route["path"], **values))
            count += 1
            route = None
        if route is not None or not count:
            raise ValueError(f"{path}: missing audio evidence")
    if {row["path"] for row in snapshots} != {"HDMI", "I2S"}:
        raise ValueError("both routes are required")
    return snapshots


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path, help="smoke, four modes and runtime stdout.log in order")
    print(json.dumps(inspect(parser.parse_args().logs), indent=2))
