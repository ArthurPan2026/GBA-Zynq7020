"""Exercise the library on a MechPlatoon card with a checkpoint and slot 2.
No pad attached. Auto-resume and rewind must be off. Never confirm deletion.
"""
import re
import sys
import time
import serial
from scripts.board.uart_protocol import Session

A,B,X,Y=4096,8192,16384,32768
UP,DOWN,LEFT,RIGHT=1,2,4,8

def run(port):
    raw=bytearray()
    def read(_):
        data=port.read(2048)
        raw.extend(data)
        return data

    # Keep 20-byte injected reports within 64 wire bytes while the board
    # is handing off display buffers. Never retry destructive actions.
    transport=Session(port.write,read)
    transport.identifier %= 900000
    with transport as s:
        def ask(cmd):
            return s.ask(cmd,35)

        def report(mask):
            ask("input inject 0014"+mask.to_bytes(2,"little").hex()+"00"*16)

        def press(mask,seconds=.13):
            end=time.monotonic()+seconds
            while time.monotonic()<end:
                report(mask)
                time.sleep(.03)
            report(0)
            time.sleep(.16)

        def ui(**wanted):
            text=ask("video ui")
            d={k:int(v) for k,v in re.findall(r"(\w+)=(\d+)",text.split("[UI-AUDIO]")[0])}
            assert all(d[k]==v for k,v in wanted.items()),(wanted,text)
            return d

        def select():
            d=ui(rom=0,panel=0)
            item=re.search(r"index=(\d+) path=0:/games/MechPlatoon\.gba\r?\n",ask("rom list"))
            assert item
            idx=int(item[1])
            for _ in range((idx-d["index"])%d["games"]):
                press(DOWN)
            ui(index=idx,panel=0)

        def enter(row):
            press(RIGHT)
            ui(page=7,panel=1,row=0)
            for _ in range(row): press(DOWN)
            ui(page=7,panel=1,row=row)

        def play(marker):
            raw.clear()
            press(A)
            end=time.monotonic()+25
            while time.monotonic()<end:
                text=ask("rom status")
                if "rom loaded=1" in text and ui()["mode"]==2: break
                time.sleep(.25)
            assert "rom path=0:/games/MechPlatoon.gba" in text and "rom loaded=1" in text,text
            assert marker.encode() in raw,raw[-1650:]
            if "fresh" in marker:
                assert b"restore policy=" not in raw and b"validated checkpoint" not in raw
            print("PLAY",marker,flush=True)
            a=ask("audio status")
            assert all(field+"=0" in a for field in ["pcm_overflow","fault","underrun_lo","monitor_drop_lo"]),a

        def leave():
            report(Y)
            time.sleep(.15)
            end=time.monotonic()+1.41
            while time.monotonic()<end:
                report(Y|16)
                time.sleep(.04)
            # The virtual pad keeps its last state. Let the 1.5 s chord
            # complete without streaming more reports during SD flush.
            time.sleep(1.25)
            report(0)
            time.sleep(1.1)
            assert "rom loaded=0" in ask("rom status")
            if ui()["panel"]: press(B)
            select()

        assert "rewind is off" in ask("rewind")
        ui(auto_resume=0,rom=0)
        ask("input detach")
        try:
            report(0)
            time.sleep(.3)
            select()
            enter(3)
            press(A)
            ui(manage=1,row=0)
            for _ in range(2): press(DOWN)
            press(A)
            ui(row=2,checked=1)
            press(X)
            ui(checked=2)
            press(B)
            ui(checked=1)
            press(B)
            ui(manage=0,row=3)
            press(B)
            ui(panel=0)
            print("SLOT2_VERIFIED_DELETE_CANCELLED",flush=True)
            play("launch=fresh checkpoint_restore=skipped")
            leave()
            enter(1)
            play("restore policy=3 status=0")
            leave()
            enter(2)
            press(LEFT)
            ui(slot=3)
            press(LEFT)
            ui(slot=2)
            play("restore policy=7 status=0")
            leave()
            enter(0)
            play("launch=fresh checkpoint_restore=skipped")
            leave()
            ui(auto_resume=0,rom=0)
            print("LIBRARY_LAUNCH_PASS")
        finally:
            report(0)
            ask("input detach")

if __name__=="__main__":
    if not __debug__: raise RuntimeError("enable assertions")
    with serial.Serial(sys.argv[1],115200,timeout=.015,exclusive=True) as port:
        run(port)
