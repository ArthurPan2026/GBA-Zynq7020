"""Run on an authorized, idle menu. Tests UART and temporarily sweeps the LEDs."""
import argparse
import json
from pathlib import Path
import re
import sys
import time

import serial

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from scripts.board.uart_protocol import ProtocolError, Session


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(port, directory):
    directory.mkdir(parents=True, exist_ok=False)
    with serial.Serial(port, 115200, timeout=0.025, write_timeout=1) as uart, \
         (directory / "uart-tx.bin").open("wb") as tx, (directory / "uart-rx.bin").open("wb") as rx:
        uart.reset_input_buffer()

        def read(left):
            part = uart.read(max(1, min(uart.in_waiting, 4096)))
            rx.write(part)
            return part

        def write(data):
            tx.write(data)
            return uart.write(data)

        with Session(write, read) as session:
            def ask(command, marker):
                reply = session.ask(command, 5)
                check(marker in reply, (command, reply))
                return reply

            def reject(command, code):
                try:
                    session.ask(command, 3)
                except ProtocolError as exc:
                    check(f"status=ERROR code={code}\\" in str(exc), str(exc))
                else:
                    raise RuntimeError(f"Unexpected acceptance of {command!r}")

            check("rom=0" in ask("video ui", "mode=0"), "menu required")
            before = ask("log stats", "[RX]")
            session.identifier = 2000000000
            reject("invalid_probe", 2)
            reject("video mode set unsupported", 1)
            reject("log level input bad", 1)
            led_state = ask("led status", "[LED] OK")
            brightness = int(re.search(r"brightness=(\d+)", led_state)[1])
            session.identifier -= 1
            reject("led status", 7)
            # Wire lengths excluding CR, including the 12-byte request header.
            for n in (63, 64, 65, 66, 96, 128, 190, 191):
                for _ in range(8):
                    ask("rom status".ljust(n - 12), "rom loaded=0")
            for _ in range(3):
                ask("help", "led status")
            ask("log level video warn", "level=warn")
            ask("log stats", "level=WARN")
            ask("log level all info", "level=info")
            order, mask = [], 0
            try:
                # Read the physical digital drive bits at maximum brightness. A sample
                # taken in the PWM off interval cannot prove an inactive LED.
                ask("led brightness 100", "brightness=100")
                # RGB duty is capped at 7/16. Cover the PWM phase over several
                # sweeps and check each sweep independently for reordering.
                for sweep in range(1, 7):
                    order.clear()
                    ask("led test", "test=1")
                    end = time.monotonic() + 3.5
                    while time.monotonic() < end:
                        row = ask("led status", "[LED] OK")
                        if "test=0" in row:
                            break
                        word, status = (int(x, 16) for x in re.search(
                            r"control=([0-9a-fA-F]+) status=([0-9a-fA-F]+)", row).groups())
                        channels = [i for i in range(10) if (word >> (3*i)) & 7]
                        if len(channels) == 1:
                            i = channels[0]
                            if not order and i != 3:
                                continue
                            if not order or i != order[-1]:
                                order.append(i)
                            mask |= status & (1 << i)
                    check(order == [3, 2, 1, 0, 7, 8, 9, 4, 5, 6], order)
                    if mask == 1023:
                        break
                    time.sleep(0.037 * sweep)
            finally:
                try:
                    ask("led auto", "test=0")
                finally:
                    ask(f"led brightness {brightness}", f"brightness={brightness}")
            after = ask("log stats", "[RX]")
            check(mask == 1023, f"LED readback incomplete {mask:#x}")
            for key in ("dropped", "truncated", "important_lost", "isr_drops", "tx_errors", "errors"):
                readings = re.findall(rf"\b{key}=(\d+)", after)
                check(readings and all(int(x) == 0 for x in readings), after)
    result = dict(status="pass", length_trials=64, negative_tests=4, led_order=order,
                  sweeps=sweep, led_readback=mask, before=before, after=after)
    (directory / "result.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(result)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    run(args.port, args.output)
