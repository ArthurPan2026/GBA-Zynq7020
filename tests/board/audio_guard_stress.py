"""Exercise the live GBA audio guard through the PS console. Finish muted."""
import argparse
import re
import time

import serial


def check(condition, context):
    if not condition:
        raise RuntimeError(context)


def run(port, cycles, game):
    with serial.Serial(port, 115200, timeout=0.1, exclusive=True) as uart:
        def read_line(deadline):
            data = bytearray()
            while time.monotonic() < deadline:
                data.extend(uart.readline())
                if data.endswith(b"\n"):
                    return data.decode("utf-8", "strict").strip()
            raise TimeoutError(bytes(data))

        def send(command, pattern, timeout=4):
            uart.write((command + "\r").encode())
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                line = read_line(deadline)
                if not line:
                    continue
                print(line, flush=True)
                if re.search(pattern, line):
                    return line
            raise TimeoutError(command)

        def readback(command, tag):
            line = send(command, re.escape(tag)) if command else read_next(tag)
            return dict(re.findall(r"(\w+)=(\w+)", line.split(tag, 1)[1]))

        def read_next(tag):
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                line = read_line(deadline)
                if line:
                    print(line, flush=True)
                if tag in line:
                    return line
            raise TimeoutError(tag)

        previous = None
        count = 0
        active = 0

        def verify(path, muted, swap=0):
            nonlocal previous, count, active
            time.sleep(0.25)
            route = readback("audio status", "[CMD] audio ")
            ip = readback("", "[AUDIO_IP] ")
            guard = readback("", "[AUDIO_GUARD] ")
            meter = readback("", "[AUDIO_METER] ")
            dac = readback("", "[DAC] ")
            check(route["path"] == route["requested"] == path and route["route"] == "idle"
                  and route["err"] == route["pcm_overflow"] == "0"
                  and route["rate"] == "48000" and route["bits"] == "24"
                  and int(route["mute"]) == muted and int(dac["swap"]) == swap, route)
            quiet = muted or path == "HDMI"
            check(ip["valid"] == "1" and int(ip["status"]) == (1 if quiet else 3)
                  and all(int(ip[k]) == 0 for k in ("flags", "underrun_lo", "monitor_drop_lo",
                                                   "max_gap_lo")), ip)
            state = int(guard["guard"])
            check(int(guard["build"]) == 65536 and int(guard["ceiling"]) == 20675
                  and int(guard["control"]) & 65 == 65 and (state >> 16) == (5 if quiet else 1)
                  and state & 65535 == (0 if quiet else 20675), guard)
            check(int(meter["rails"]) == 0, meter)
            if int(meter["peak_l"]) and int(meter["peak_r"]):
                active += 1
            if previous is not None:
                delta = [(int(ip[k]) - int(previous[k])) % 2**32
                         for k in ("frames_lo", "played_lo")]
                check(ip["epoch"] == previous["epoch"] and 0 < delta[0] == delta[1], delta)
            previous = ip
            count += 1

        uart.reset_input_buffer()
        try:
            send("rom status", f"rom loaded={int(game)}")
            send("audio mute on", r"audio mute=1")
            if not game:
                send("audio path i2s", "audio path request=I2S")
                time.sleep(0.25)
            # Avoid a zero-volume override when checking unmute.
            initial = readback("audio status", "[CMD] audio ")
            read_next("[DAC] ")
            check(initial["path"] == "I2S" and int(initial["vol"]) > 0, initial)
            for _ in range(cycles):
                verify("I2S", 1)
                send("audio mute off", "audio mute=0")
                verify("I2S", 0)
                send("audio swap on", "audio swap=1 st=0")
                verify("I2S", 0, 1)
                send("audio swap off", "audio swap=0 st=0")
                if game:
                    send("audio path hdmi", "audio path request rejected")
                else:
                    send("audio path hdmi", "audio path request=HDMI")
                    verify("HDMI", 0)
                    send("audio path i2s", "audio path request=I2S")
                verify("I2S", 0)
                send("audio mute on", "audio mute=1")
            send("audio fmt 44100 24", "unsupported/apply failed audio fmt")
            verify("I2S", 1)
            send("audio fmt 48000 24", "audio fmt=48000Hz/24-bit")
            verify("I2S", 1)
            check(not game or active > 0, "no stereo signal during gameplay")
            print(f"AUDIO_GUARD_PASS snapshots={count} cycles={cycles} active={active}")
        finally:
            uart.write(b"audio mute on\r")
            uart.flush()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    parser.add_argument("--cycles", type=int, default=10)
    parser.add_argument("--game", action="store_true", help="running game with I2S selected")
    args = parser.parse_args()
    run(args.port, args.cycles, args.game)
