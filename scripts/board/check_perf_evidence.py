"""Recheck saved UART results independently of firmware rounding and FPGAFlow."""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

from validation import BoardValidationError, validate_fps


def read_windows(path: Path):
    if path.name == "metrics.json":
        for step in json.loads(path.read_text(encoding="utf-8"))["steps"]:
            if not step["command"].startswith("fps "):
                continue
            fields = []
            if step["errors"]:
                raise BoardValidationError(str(step["errors"]))
            for metric in step["metrics"]:
                if not metric["passed"] or len(metric["values"]) != 1:
                    raise BoardValidationError(str(metric))
                fields.append(metric["name"] + "=" + metric["values"][0])
            yield step["command"], "[FPS_RESULT] " + " ".join(fields)
    else:
        scene = ""
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("[CMD] rom path="):
                scene = line.partition("=")[2]
            if line.startswith("[FPS_RESULT]"):
                yield scene, line


def check(line, hz):
    pairs = re.findall(r"(\w+)=(\S+)", line)
    d = dict(pairs)
    if len(pairs) != len(d) or d.get("valid") != "1" or d.get("game") not in ("0", "1"):
        raise BoardValidationError(line)
    game = d["game"] == "1"
    if game:
        miss, target = int(d["cycles_missing_delta"]), int(d["target_cycles_delta"])
        if not (0 <= miss <= target and miss * 10000 < target * 6 and
                int(d["cycles_missing_ppm"]) == miss * 1000000 // target and
                d["budget_ok"] == "1" and d["faults"] == "0" and
                0 <= int(d["cap_gap_ms"]) < 100 and 0 <= int(d["submit_gap_ms"]) < 100):
            raise BoardValidationError(line)
        if int(d["peak_miss"]) > 16666:
            d["investigate"] = "continuous miss exceeds 1 ms"
    if 3000 <= int(d["elapsed_ms"]) <= 3300:
        if int(d["miss_start"]) or int(d["miss_end"]) or (game and miss):
            raise BoardValidationError(line)
        if not hz - 1 <= float(d["evip_input_sof_fps"]) <= hz + 1:
            raise BoardValidationError(line)
    else:
        validate_fps(line, game, hz)
    return d


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", type=Path, nargs="+")
    parser.add_argument("--hz", type=int, choices=(30, 60), default=60)
    parser.add_argument("--count", type=int, required=True)
    args = parser.parse_args()
    results = []
    for path in args.files:
        for scene, line in read_windows(path):
            results.append(dict(source=str(path), scene=scene, **check(line, args.hz)))
    if not results or len(results) != args.count:
        raise BoardValidationError(f"Expected {args.count} windows, found {len(results)}")
    print(json.dumps(results, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
