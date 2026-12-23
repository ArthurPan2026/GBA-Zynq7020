"""Short dual-output check. Run from the menu, with a 48k/24 HDMI sink."""
import argparse
import re
import time
import serial
from scripts.board.uart_protocol import Session


def fields(text, marker):
    line = next((line for line in text.splitlines() if marker in line), None)
    if not line:
        raise RuntimeError(text)
    return dict(re.findall(r"(\w+)=(\w+)", line))


def exercise(session):
    def ask(cmd):
        return session.ask(cmd, 5)

    def read():
        text = ask("audio status")
        print(text, flush=True)
        state = fields(text, "[CMD] audio ")
        for key in ["[OUTPUT]", "[AUDIO_IP]", "[AUDIO_GUARD]", "[DAC]"]:
            state.update(fields(text, key))
        return state

    def route(path):
        ask("audio path "+path.lower())
        for _ in range(12):
            time.sleep(.06)
            s = read()
            if s["route"] == "idle" and s["path"] == path:
                return s
        raise RuntimeError("Route did not settle: "+path)

    def tx():
        diag = ask("hdmi diag")
        print(diag, flush=True)
        e = fields(diag, "[EVIP]")
        assert int(e["build"],16)==0x45560301
        assert [e[k] for k in ("run","valid","ref","local","rate")]==["1","1","1","0","2"]
        assert not int(fields(diag,"[HDMI-AXIS]")["frame_errors"],16)
        return int(fields(diag,"[HDMI-AUDIO]")["gain_q15"],0)

    def keys(path):
        ask("audio keys "+path.lower())

    assert "rom loaded=0" in ask("rom status")
    before=read()
    assert before["route"]=="idle" and before["ready"]=="1"
    pref=("I2S","HDMI")[int(before["pref"])]
    try:
        assert route("BOTH")["keys"]==pref
        keys("HDMI")
        ask("audio vol 100")
        ask("audio mute off")
        keys("I2S")
        ask("audio vol 60")
        ask("audio mute off")
        time.sleep(.15)
        s=read()
        assert (s["keys"],s["hp"],s["hdmi"],s["live"])==("I2S","60","100","1")
        assert tx()==32768
        ask("audio vol 55")
        ask("audio mute on")
        s=read()
        assert (s["hp"],s["hp_mute"],s["hdmi_mute"])==("55","1","0")
        assert tx()==32768
        assert route("HDMI")["keys"]=="HDMI"
        assert tx()==32768
        route("BOTH")
        keys("HDMI")
        ask("audio mute on")
        keys("I2S")
        ask("audio mute off")
        keys("HDMI")
        s=route("I2S")
        assert s["keys"]=="I2S" and s["live"]=="0"
        ask("audio vol 56")
        end=route("BOTH")
        assert (end["keys"],end["hp"],end["hdmi"],end["hdmi_mute"])==("HDMI","56","100","1")
        assert int(end["played_lo"])!=int(before["played_lo"])
        assert all(int(end[k])==0 for k in ("underrun_lo","monitor_drop_lo","pcm_overflow","fault","flags"))
    finally:
        route("BOTH")
        for target,k in (("I2S","hp"),("HDMI","hdmi")):
            keys(target)
            ask("audio vol "+before[k])
            ask("audio mute "+("on" if before[k+"_mute"]=="1" else "off"))
        keys(pref)
        restored=route(before["path"])
        assert all(restored[k]==before[k] for k in ("keys","hp","hp_mute","hdmi","hdmi_mute","pref"))
    print("DUAL_AUDIO_PASS")


if __name__=="__main__":
    if not __debug__:
        raise RuntimeError("Run with assertions enabled")
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    with serial.Serial(parser.parse_args().port,115200,timeout=.015,exclusive=True) as port:
        with Session(port.write,lambda _:port.read(2048)) as link:
            exercise(link)
