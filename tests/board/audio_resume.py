"""Exercise explicit checkpoint restore after a fresh start on the same MechPlatoon card.

Requires a known valid checkpoint, J5 to J7, no headphones, a menu with I2S
enabled and no physical controller. Run with python -m tests.board.audio_resume PORT.
Leaves the game running. Does not write any manual slot.
"""
import argparse
import re
import serial
from scripts.board.uart_protocol import Session, ProtocolError


def check(condition, evidence):
    if not condition:
        raise AssertionError(evidence)


def run(port):
    captured = bytearray()

    def read(_):
        chunk = port.read(2048)
        captured.extend(chunk)
        return chunk

    with Session(port.write, read) as session:
        def ask(command, timeout=6):
            reply = session.ask(command, timeout)
            print(command, reply, flush=True)
            return reply

        def fields(command="audio status", timeout=6):
            return dict(re.findall(r"(\w+)=([^\s]+)", ask(command, timeout)))

        def audio():
            d = fields()
            check(d["path"] == d["requested"] == "I2S" and d["route"] == "idle"
                  and d["build"] == "65537" and d["ready"] == "1"
                  and (int(d["out"]) & 7) == 3 and d["hp_code"] == "121", d)
            for key in ("err", "mute", "flags", "underrun_lo", "monitor_drop_lo",
                        "max_gap_lo", "pcm_overflow", "hold", "user_mute", "fault"):
                check(d[key] == "0", d)
            if "rails" in d:
                check(d["rails"] == "0", d)
            return d

        check("rom loaded=0" in ask("rom status"), "Start at the game library")
        for bad in ("rom fresh", "rom fresh 0:/games/MechPlatoon.gba extra"):
            try:
                ask(bad)
            except ProtocolError as error:
                check("failed" in str(error), error)
                print("REJECTED", bad, error)
            else:
                raise AssertionError("Malformed command accepted")
        check("rom loaded=0" in ask("rom status"), "Invalid command changed game")
        a = audio()
        captured.clear()
        check("rom load ok" in ask("rom checkpoint 0:/games/MechPlatoon.gba", 45), "load failed")
        check("rom path=0:/games/MechPlatoon.gba" in ask("rom status"), "wrong cartridge")
        event = re.search(rb"\[REWIND\] validated checkpoint idx=\d+", captured)
        check(event and b"restore policy=3 status=0" in captured and b"checkpoint_restore=skipped" not in captured, "checkpoint was not restored")
        print(event.group().decode())
        now = fields("status")
        check(now["vdma_err"] == "0" and int(now["dma_err"], 0) == 0, now)
        window = fields("fps 10 100", 22)
        check(window["valid"] == window["game"] == window["budget_ok"] == "1", window)
        check(int(window["target_cycles_delta"]) > 0 and
              int(window["miss_start"]) == int(window["miss_end"]) and
              int(window["miss_start"]) % 16384 == int(now["miss"]), window)
        check(all(int(window[key]) == 0 for key in
                  ("faults", "dma_errors", "cycles_missing_delta", "peak_miss")), window)
        check(all(int(window[key]) < 100 for key in ("cap_gap_ms", "submit_gap_ms")), window)
        check(all(58 <= float(window[key]) <= 60.5 for key in
                  ("capture_seq_fps", "ps_frame_submit_fps")), window)
        b = audio()
        delta = [(int(b[k])-int(a[k])) % 2**32 for k in ("frames_lo", "played_lo")]
        check(a["epoch"] == b["epoch"] and 0 < delta[0] == delta[1], (a, b))
        print("RESUME_AUDIO_PASS", delta, "baseline", window["miss_start"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    args = parser.parse_args()
    with serial.Serial(args.port, 115200, timeout=.025, exclusive=True) as port:
        run(port)
