"""Exercise the actual LVGL settings panel with the board's XInput test transport."""
import argparse
import re
import time
import serial
from scripts.board.uart_protocol import Session


def exercise(session):
    def ask(cmd):
        return session.ask(cmd, 5)

    def report(key):
        ask("input inject 0014" + key.to_bytes(2, "little").hex() + "00"*16)

    def press(key, seconds=0.135):
        end = time.monotonic()+seconds
        while time.monotonic()<end:
            report(key)
            time.sleep(.03)
        report(0)
        time.sleep(.13)

    def read():
        panel = ask("video ui")
        page = re.search(r"panel=(\d+) page=(\d+) row=(\d+)",panel)
        audio = re.search(r"UI-AUDIO\] row=(\d+) level=(\d+) mute=(\d+)",panel)
        result = tuple(map(int,page.groups()+audio.groups()))
        print("panel page menu_row audio_row volume mute",*result,flush=True)
        return result

    def status():
        text=ask("audio status")
        data=dict(re.findall(r"(\w+)=(\w+)",text))
        assert all(data[k]=="0" for k in ("err","flags","underrun_lo","monitor_drop_lo","pcm_overflow","rails")), text
        return data

    up,down,left,right,a,b,y=1,2,4,8,4096,8192,32768
    assert "rom loaded=0" in ask("rom status")
    assert not read()[0]
    original=status()
    ask("input detach")
    try:
        report(0)
        time.sleep(.25)
        press(y)
        r=read()
        assert r[:2]==(1,0)
        for i in range((1-r[2])%6):
            press(down)
        press(a)
        r=read()
        assert r[:4]==(1,2,1,1)
        if original["path"]=="BOTH":
            press(a)
            switched=status()
            assert switched["keys"]!=original["keys"]
            assert read()[4]==int(switched["vol"])
            press(a)
            assert status()["keys"]==original["keys"]
        ask("audio vol 60")
        time.sleep(.2)
        press(right)
        assert read()[4]==61
        press(left)
        assert read()[4]==60
        press(right,1.45)
        assert read()[4]>65
        ask("audio vol 100")
        press(right)
        assert read()[4]==100
        press(down)
        assert read()[3]==2
        press(a)
        assert read()[4:]==(100,1) and status()["mute"]=="1"
        press(a)
        assert read()[4:]==(100,0) and status()["mute"]=="0"
        press(up)
        ask("audio vol 0")
        press(left)
        assert read()[4]==0 and status()["mute"]=="1"
        press(right)
        assert read()[4]==1 and status()["mute"]=="0"
        press(up)
        assert read()[3]==0
        press(b)
        assert read()[:2]==(1,0)
        press(b)
        assert not read()[0]
    finally:
        report(0)
        ask("input detach")
        if original["path"]=="BOTH":
            ask("audio keys "+original["keys"].lower())
        ask("audio vol "+original["vol"])
        ask("audio mute "+("on" if original["user_mute"]=="1" else "off"))
    print("AUDIO_UI_PASS")


if __name__=="__main__":
    if not __debug__:
        raise RuntimeError("Run with assertions enabled")
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    args=parser.parse_args()
    with serial.Serial(args.port,115200,timeout=.015,exclusive=True) as port:
        with Session(port.write,lambda _:port.read(2048)) as session:
            exercise(session)
