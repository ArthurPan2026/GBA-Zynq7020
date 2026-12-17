"""Audit recorded UART sessions without touching the board.

Exit 1 for incomplete/failed transactions and 2 for independent device errors.
This is a second gate, separate from the workflow's command assertions.
"""
import argparse
import json
from pathlib import Path
import re


def check_stops(folder, raw):
    stops = scaled = 0
    for line in raw.splitlines():
        if b"[VDMA] complete-frame stop" not in line:
            continue
        fields = re.search(rb"irq=(\d+)->(\d+) .*?sr=0x(\w+) route=0x(\w+) before=0x(\w+) scaled=([01])$", line)
        if not fields:
            raise ValueError(f"{folder}: malformed frame stop {line!r}")
        irq, end, sr, route, before, game = (
            int(v, base) for v, base in zip(fields.groups(), (10, 10, 16, 16, 16, 10)))
        if (end != (irq + 1) % (1 << 32) or not sr & 1 or route & 0x980000A8
                or not (route ^ before) & (1 << 22) or (route >> 26) & 1 != game):
            raise ValueError(f"{folder}: invalid frame stop {line!r}")
        stops += 1
        scaled += game
    if folder.name.startswith("live-gameplay_return_to_menu-") and scaled != 1:
        raise ValueError(f"{folder}: expected one scaled frame stop, got {scaled}")
    return dict(frame_stops=stops, scaled_stops=scaled)


def audit(folder, check_frames=False):
    run = json.loads((folder / "execution.json").read_text(encoding="utf-8"))
    raw = (folder / "uart-rx.bin").read_bytes()
    sent = (folder / "uart-tx.bin").read_bytes().splitlines()
    ids = [line.split(b" ", 1)[0] for line in sent]
    completed, events, active, errors = [], 0, None, []
    if (not ids or len(set(ids)) != len(ids) or run.get("state") != "succeeded"
            or run.get("protocol") != "transaction-v1" or run.get("steps_completed") != run.get("step_count")
            or not sent[0].endswith(b" protocol info") or not sent[-1].endswith(b" protocol exit")):
        raise ValueError(f"{folder}: incomplete session")
    for line in raw.splitlines():
        if b"[FATAL]" in line or line.startswith(b"!EVENT "):
            events += 1
            if b"[FATAL]" in line or re.search(rb" level=(ERROR|FATAL) ", line):
                errors.append(line.decode("utf-8", errors="replace"))
            continue
        if not line.startswith(b"@"):
            if line.strip() and (active or (completed and len(completed) < len(ids))):
                raise ValueError(f"{folder}: unframed reply {line!r}")
            continue
        tag, _, payload = line.partition(b" ")
        if not re.fullmatch(rb"@[1-9][0-9]*", tag):
            raise ValueError(f"{folder}: invalid tag")
        if payload == b"BEGIN" and active is None:
            active = tag
        elif active == tag and payload.startswith(b"DATA "):
            continue
        elif active == tag and payload == b"END status=OK code=0":
            completed.append(tag)
            active = None
        else:
            raise ValueError(f"{folder}: unexpected reply {line!r}")
    if active or completed != ids:
        raise ValueError(f"{folder}: missing, duplicate or misordered transaction")
    counts = check_stops(folder, raw) if check_frames else {}
    return dict(run=folder.name, transactions=len(ids), steps=run["step_count"],
                events=events, errors=errors, **counts)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sessions", type=Path, nargs="+")
    parser.add_argument("--check-frames", action="store_true", help="require instrumented frame stops")
    args = parser.parse_args()
    rows = [audit(path, args.check_frames) for path in args.sessions]
    counts = {}
    if args.check_frames:
        counts = {key: sum(r[key] for r in rows) for key in ("frame_stops", "scaled_stops")}
        if not counts["scaled_stops"]:
            parser.error("no scaled frame stop observed")
    errors = sum(len(row["errors"]) for row in rows)
    print(json.dumps(dict(sessions=rows, transactions=sum(r["transactions"] for r in rows),
                          events=sum(r["events"] for r in rows), device_errors=errors, **counts), indent=2))
    raise SystemExit(2 if errors else 0)
