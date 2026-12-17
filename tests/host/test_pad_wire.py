"""Synthetic USB data only. No controller discovery, pairing or initialization."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src/ps/app/src"

HARNESS = r"""
#include "Gamepad/pad_wire.h"
#include "Gamepad/pad_service.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void unchanged(uint8_t protocol, const uint8_t *bytes, size_t n, int expected) {
    PsAppInputPadState p, backup;
    memset(&p, 0xa5, sizeof p);
    memcpy(&backup, &p, sizeof p);
    assert(PadWire_Decode(protocol, bytes, n, &p) == expected);
    assert(memcmp(&p, &backup, sizeof p) == 0);
}

static void check_sony(uint8_t protocol, unsigned keys, unsigned triggers) {
    static const uint8_t dpad[] = {1,9,8,10,2,6,4,5,0};
    static const uint16_t expected[] = {0x4000,0x1000,0x2000,0x8000,0x100,0x200,
                                       0,0,0x20,0x10,0x40,0x80,0x400,0,0,0};
    PsAppInputPadState p;
    uint8_t buf[64] = {1,0,255,255,0};
    buf[triggers] = 130;
    buf[triggers + 1] = 239;
    for (unsigned i = 0; i < 9; ++i) {
        buf[keys] = i;
        assert(PadWire_Decode(protocol, buf, 64, &p) == 1);
        assert(p.lx == -32768 && p.ly == -32768 && p.rx == 32767 && p.ry == 32767);
        assert(p.lt == 130 && p.rt == 239 && p.buttons == dpad[i]);
    }
    buf[1] = buf[4] = 128;
    buf[2] = buf[3] = 127;
    for (unsigned i = 0; i < 16; i++) {
        unsigned pos = keys + (i + 4) / 8;
        uint8_t bit = 1 << ((i + 4) % 8);
        buf[pos] |= bit;
        assert(PadWire_Decode(protocol, buf, sizeof buf, &p) == 1);
        assert(p.buttons == expected[i] && !p.lx && !p.ly && !p.rx && !p.ry);
        buf[pos] &= (uint8_t)~bit;
    }
    for (unsigned i = 0; i < 64; i++) unchanged(protocol, buf, i, -1);
    buf[keys] = 9;
    unchanged(protocol, buf, sizeof buf, -1);
    buf[0] = 0x31;
    unchanged(protocol, buf, sizeof buf, 0);
}

static void check_gip(void) {
    static const uint16_t expected[] = {0,0,0x10,0x20,0x1000,0x2000,0x4000,0x8000,
                                      1,2,4,8,0x100,0x200,0x40,0x80};
    uint8_t storage[66] = {0,0x20,0,31,14,0,0,0,2,255,3,0,128,255,127,255,255,1,0};
    uint8_t *buf = storage + 1;
    PsAppInputPadState p;
    for (unsigned i = 0; i < 16; i++) {
        buf[4 + i / 8] = 1 << (i % 8);
        assert(PadWire_Decode(PAD_GIP, buf, 18, &p) == 1);
        assert(p.buttons == expected[i] && p.lt == 128 && p.rt == 255);
        assert(p.lx == -32768 && p.ly == 32767 && p.rx == -1 && p.ry == 1);
        buf[4 + i / 8] = 0;
    }
    for (unsigned i = 0; i < 18; ++i) unchanged(PAD_GIP, buf, i, -1);
    buf[3] = 20;
    unchanged(PAD_GIP, buf, 23, -1);
    assert(PadWire_Decode(PAD_GIP, buf, 24, &p) == 1);
    assert(!p.buttons);
    buf[7] = 4;
    unchanged(PAD_GIP, buf, 24, -1);
    buf[1] = 0x40;
    unchanged(PAD_GIP, buf, 24, 0);
    buf[0] = 7;
    unchanged(PAD_GIP, buf, 24, 0);
    unchanged(PAD_GIP, buf, 65, -1);
    unchanged(PAD_GIP, NULL, 18, -1);
    unchanged(PAD_HID, buf, 24, 0);
}

int main(void) {
    check_sony(PAD_DS4, 5, 8);
    check_sony(PAD_DUALSENSE, 8, 5);
    check_gip();
    puts("wired_synthetic=ds4,dualsense,gip single_bit_cases=48 truncated=146");
}
"""


class PadWireTest(unittest.TestCase):
    def test_synthetic_reports(self):
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory) / "wire.c"
            harness.write_text(HARNESS, encoding="utf8")
            exe = harness.with_suffix(".exe")
            flags = ["-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic"]
            if os.environ.get("PAD_HID_SANITIZE") == "1":
                flags += ["-fsanitize=address,undefined", "-fno-sanitize-recover=all", "-no-pie"]
            subprocess.run(["gcc", *flags, "-I", str(SRC), "-I", str(ROOT / "tests/host/ps/stubs"),
                            str(harness), str(SRC / "Gamepad/pad_wire.c"), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True, timeout=15)
