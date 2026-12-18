"""Content-addressed replay and board evidence. No game data is stored."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import sqlite3


def canonical(obj):
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)


def digest(value):
    if not isinstance(value, str) or not re.fullmatch("[0-9a-f]{64}", value):
        raise ValueError("expected lowercase SHA-256")
    return value


def open_db(path):
    db = sqlite3.connect(path)
    db.execute("""CREATE TABLE IF NOT EXISTS history (
               rom_sha256 TEXT NOT NULL, revision TEXT NOT NULL, source TEXT NOT NULL,
               record_sha256 TEXT NOT NULL PRIMARY KEY, data TEXT NOT NULL)""")
    db.execute("CREATE INDEX IF NOT EXISTS by_rom ON history(rom_sha256, revision, source)")
    return db


def record(db, revision, obj):
    if not revision.strip() or obj.get("schema") != 1:
        raise ValueError("missing revision or unknown format")
    key = digest(obj["rom_sha256"])
    kind = obj["profile"]
    if kind == "board-observation":
        if not obj["observation"].strip() or not obj["board"].strip():
            raise ValueError("missing observation or board")
        for field in ("bitstream_sha256", "elf_sha256", "evidence_sha256"):
            digest(obj[field])
    elif kind in {"board", "generic", "stress"}:
        digest(obj["runner_sha256"])
        if not any(event["event"] == "result" for event in obj["events"]):
            raise ValueError("replay has no result")
        kind = "simulation/" + kind
    elif kind == "legacy-screen":
        if not obj["assessment"].strip():
            raise ValueError("missing assessment")
        digest(obj["evidence_sha256"])
    else:
        raise ValueError("unknown evidence type")
    body = canonical(obj)
    rid = sha256(canonical([revision, obj]).encode()).hexdigest()
    db.execute("INSERT OR IGNORE INTO history VALUES (?,?,?,?,?)", (key, revision, kind, rid, body))
    return rid


def lookup(db, key):
    rows = db.execute("SELECT revision, source, record_sha256, data FROM history "
                      "WHERE rom_sha256=? ORDER BY rowid", (digest(key),))
    return [dict(revision=r, source=s, id=i, data=json.loads(b)) for r, s, i, b in rows]


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("database", type=Path)
    sub = p.add_subparsers(required=True)
    put = sub.add_parser("add")
    put.add_argument("revision")
    put.add_argument("records", nargs="+", type=Path)
    get = sub.add_parser("find")
    get.add_argument("sha256")
    args = p.parse_args()
    with open_db(args.database) as db:
        if hasattr(args, "records"):
            for f in args.records:
                record(db, args.revision, json.loads(f.read_text(encoding="utf-8")))
            print(f"Inserted {db.total_changes} records")
        else:
            print(json.dumps(lookup(db, args.sha256), indent=2, ensure_ascii=False))
