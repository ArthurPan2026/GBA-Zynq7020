"""Deterministic, synthetic HID layouts. No captured controller data required."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SRC = Path(__file__).resolve().parents[2] / "src/ps/app/src"

HARNESS = r"""
#include "Gamepad/pad_hid.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static uint32_t state = 0x145a2b63;
static uint32_t random32(void) {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return state;
}

/* Byte writer for short items. The oracle constructs packets one bit at a
 * time, independent of the compiler's input cursor and extraction code. */
typedef struct { uint8_t data[192]; size_t n; } Descriptor;
static void emit(Descriptor *d, unsigned tag, unsigned n, uint32_t value) {
    assert(d->n + n + 1 <= sizeof(d->data));
    d->data[d->n++] = tag | (n == 4 ? 3 : n);
    for (unsigned i = 0; i < n; ++i)
        d->data[d->n++] = (uint8_t)(value >> (8 * i));
}

static void put(uint8_t *bytes, unsigned *bit, unsigned width, uint32_t value) {
    for (unsigned i = 0; i < width; i++, (*bit)++)
        if ((value >> i) & 1) bytes[*bit / 8] |= 1u << (*bit % 8);
}

static void sweep(void) {
    static const unsigned widths[] = {2, 4, 8, 10, 12, 14, 16, 32};
    static const uint8_t hats[] = {1, 9, 8, 10, 2, 6, 4, 5, 0};
    PadHid layout;
    for (unsigned k = 0; k < 256; k++) {
        Descriptor d = {{0}, 0};
        unsigned axis = k % 8;
        unsigned w = widths[(k / 2) % 8];
        unsigned numbered = k & 1;
        unsigned neg = (k >> 4) & 1;
        unsigned count = ((k >> 5) & 3) * 5 + 3;
        unsigned base = k >> 7;
        unsigned id = (k % 254) + 1;
        uint32_t max = UINT32_MAX >> (32 - w);
        uint32_t sign = neg ? UINT32_C(1) << (w - 1) : 0;
        emit(&d, 0x04, 1, 1);
        emit(&d, 0x08, 1, numbered ? 4 : 5);
        emit(&d, 0xa0, 1, 1);
        if (numbered) emit(&d, 0x84, 1, id);
        emit(&d, 0x04, 1, 9);
        emit(&d, 0x18, 1, 1);
        emit(&d, 0x28, 1, count);
        emit(&d, 0x14, 1, 0);
        emit(&d, 0x24, 1, 1);
        emit(&d, 0x74, 1, 1);
        emit(&d, 0x94, 1, count);
        emit(&d, 0x80, 1, 2);
        emit(&d, 0x08, 4, 0x10039);
        emit(&d, 0x14, 1, base);
        emit(&d, 0x24, 1, base + 7);
        emit(&d, 0x74, 1, 4);
        emit(&d, 0x94, 1, 1);
        emit(&d, 0x80, 1, 0x42);
        emit(&d, 0x04, 1, 1);
        emit(&d, 0x08, 1, 0x30 + axis);
        emit(&d, 0x14, 4, 0u - sign);
        emit(&d, 0x24, 4, max - sign);
        emit(&d, 0x74, 1, w);
        emit(&d, 0x80, 1, 2);
        emit(&d, 0xc0, 0, 0);
        assert(PadHid_Compile(&layout, d.data, d.n) == 1);
        assert(layout.axis_mask == 1u << axis && layout.has_hat);
        assert(layout.button_mask == (1u << count) - 1u);
        for (unsigned n = 0; n < 64; n++) {
            uint8_t packet[16] = {0};
            unsigned bit = 0, direction = n % 9;
            unsigned buttons = random32() & layout.button_mask;
            uint32_t offset = n == 0 ? 0 : n == 1 ? max : (random32() & max);
            if (numbered) put(packet, &bit, 8, id);
            put(packet, &bit, count, buttons);
            put(packet, &bit, 4, direction + base);
            put(packet, &bit, w, offset ^ sign);
            size_t len = (bit + 7) / 8;
            assert(layout.max_bytes == len);
            PadRaw raw = {0};
            assert(PadHid_Decode(&layout, packet, len, &raw) == 1);
            assert(raw.buttons == buttons && raw.hat == hats[direction]);
            int expected = (int)((double)offset * 65535.0 / max + 0.5) - 32768;
            assert(raw.axis[axis] == expected);
            PadRaw prior;
            memcpy(&prior, &raw, sizeof raw);
            assert(PadHid_Decode(&layout, packet, len - 1, &raw) == -1);
            assert(memcmp(&raw, &prior, sizeof raw) == 0);
        }
    }
    puts("synthetic_layouts=256 packets=16384 truncated=16384");
}

static void composite(void) {
    static const uint8_t d[] = {
        5,1,9,6,0xa1,1,0x85,1,5,9,9,1,0x75,8,0x95,1,0x81,2,0xc0,
        5,1,9,5,0xa1,1,9,1,0xa1,0,
        0xa4,5,9,9,64,0x75,1,0x81,2,0xb4,
        0x75,7,0x81,3,0x91,2,0xb1,2,
        9,0x30,0x15,0x80,0x25,0x7f,0x75,8,0x81,2,0xc0,
        0x85,2,0x19,0x90,0x29,0x93,0x75,1,0x95,4,0x15,0,0x25,1,0x81,2,
        0x85,3,6,0,0xff,9,1,0x81,2,0xc0,
        5,1,9,5,0xa1,1,0x85,4,5,9,9,2,0x81,2,0xc0
    };
    PadHid layout;
    PadRaw raw = {0};
    assert(PadHid_Compile(&layout, d, sizeof d) == 1);
    assert(layout.button_mask == UINT64_C(1) << 63);
    assert(layout.max_bytes == 4 && layout.axis_mask == 1 && layout.has_hat);
    uint8_t a[] = {1,255,1,0x80}, b[64] = {2,5};
    assert(PadHid_Decode(&layout, a, sizeof a, &raw) == 1);
    assert(raw.buttons == layout.button_mask && raw.axis[0] == -32768);
    assert(PadHid_Decode(&layout, b, sizeof b, &raw) == 1);
    assert(raw.hat == 9 && raw.buttons == layout.button_mask && raw.axis[0] == -32768);
    a[2] = 0;
    a[3] = 127;
    assert(PadHid_Decode(&layout, a, sizeof a, &raw) == 1);
    assert(raw.hat == 9 && raw.buttons == 0 && raw.axis[0] == 32767);
    b[1] = 10;
    assert(PadHid_Decode(&layout, b, 2, &raw) == 1 && raw.hat == 6);
    for (unsigned i = 3; i <= 5; i++) {
        a[0] = i;
        assert(PadHid_Decode(&layout, a, sizeof a, &raw) == 0);
        assert(raw.hat == 6 && raw.buttons == 0 && raw.axis[0] == 32767);
    }
    assert(PadHid_Compile(&layout, d, 19) == 0);
    assert(!layout.field_count);
    static const uint8_t mouse[] = {5,1,9,2,0xa1,1,5,9,9,1,0x75,8,0x95,1,0x81,2,0xc0};
    assert(PadHid_Compile(&layout, mouse, sizeof mouse) == 0);
}

static void vendor_features(void) {
    /* A USB gamepad may have many more Feature IDs than Input IDs. */
    uint8_t d[4096] = {5,1,9,5,0xa1,1,0x85,1,5,9,0x19,1,0x29,8,0x75,1,0x95,8,0x81,2,
                       6,0,255,9,1,0x75,8,0x95,62,0x81,2};
    size_t n = 31;
    for (unsigned id = 2; id <= 255; id++) {
        const uint8_t ext[] = {0x85,(uint8_t)id,9,1,0x96,0,2,0xb1,2};
        memcpy(d + n, ext, sizeof ext);
        n += sizeof ext;
    }
    d[n++] = 0xc0;
    PadHid p;
    assert(PadHid_Compile(&p, d, n) == 1);
    assert(p.report_count == 1 && p.max_bytes == 64 && p.button_mask == 255);
}

static void arrays(void) {
    static const uint8_t desc[] = {
        5,1,9,5,0xa1,1,5,9,0x19,0,0x29,64,0x15,0,0x25,64,
        0x75,8,0x95,3,0x81,0,0xc0
    };
    PadHid p;
    PadRaw raw = {0};
    assert(PadHid_Compile(&p, desc, sizeof desc) == 1 && p.button_mask == UINT64_MAX);
    uint8_t packet[] = {1,64,0};
    assert(PadHid_Decode(&p, packet, sizeof packet, &raw) == 1);
    assert(raw.buttons == (UINT64_C(1) << 63 | 1));
    packet[0] = packet[1] = 4;
    packet[2] = 255;
    assert(PadHid_Decode(&p, packet, sizeof packet, &raw) == 1 && raw.buttons == 8);
    memset(packet, 0, sizeof packet);
    assert(PadHid_Decode(&p, packet, sizeof packet, &raw) == 1 && !raw.buttons);
}

static void malformed(void) {
    const uint8_t seed[] = {5,1,9,5,0xa1,1,5,9,0x19,1,0x29,8,0x75,1,0x95,8,0x81,2,0xc0};
    const uint8_t huge[] = {5,1,9,5,0xa1,1,5,9,9,1,0x77,255,255,255,255,0x95,8,0x81,2,0xc0};
    const uint8_t wide[] = {5,1,9,5,0xa1,1,5,9,9,1,0x75,8,0x95,65,0x81,2,0xc0};
    const uint8_t *bad[] = {huge, wide};
    size_t sizes[] = {sizeof huge, sizeof wide};
    PadHid layout;
    assert(PadHid_Compile(NULL, seed, sizeof seed) < 0);
    assert(PadHid_Compile(&layout, NULL, 1) < 0);
    for (size_t n = 0; n < sizeof seed; ++n)
        assert(PadHid_Compile(&layout, seed, n) != 1);
    for (unsigned i = 0; i < 2; ++i)
        assert(PadHid_Compile(&layout, bad[i], sizes[i]) < 0);
    unsigned rejected = 0, layouts = 0;
    for (unsigned i = 0; i < 100000; ++i) {
        uint8_t data[128];
        size_t n = random32() % sizeof data;
        for (size_t j = 0; j < sizeof data; j++) data[j] = random32();
        if (i & 1) {
            n = sizeof seed;
            memcpy(data, seed, n);
            data[random32() % n] ^= (uint8_t)(1 + random32() % 255);
        }
        int rc = PadHid_Compile(&layout, data, n);
        if (rc != 1) {
            assert(!layout.max_bytes && !layout.field_count);
            rejected += rc < 0;
            continue;
        }
        ++layouts;
        assert(layout.max_bytes && layout.max_bytes <= 64);
        PadRaw raw = {0};
        for (unsigned j = 0; j < 4; ++j) {
            size_t len = random32() % 67;
            int decoded = PadHid_Decode(&layout, data + 24, len, &raw);
            if (len > 64 || !len) assert(decoded == -1);
            if (decoded == 1) assert((raw.buttons & ~layout.button_mask) == 0);
        }
    }
    assert(layouts && rejected > 50000);
    printf("mutations=100000 invalid=%u usable=%u plan_bytes=%zu\n", rejected, layouts, sizeof layout);
}

int main(void) {
    sweep();
    composite();
    vendor_features();
    arrays();
    malformed();
    return 0;
}
"""


class PadHidTest(unittest.TestCase):
    def test_synthetic_reports(self):
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory) / "replay.c"
            harness.write_text(HARNESS, encoding="utf8")
            exe = harness.with_suffix(".exe")
            flags = ["-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-pedantic"]
            if os.environ.get("PAD_HID_SANITIZE") == "1":
                flags += ["-fsanitize=address,undefined", "-fno-sanitize-recover=all", "-no-pie"]
            subprocess.run(["gcc", *flags, "-I", str(SRC), str(harness),
                            str(SRC / "Gamepad/pad_hid.c"), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True, timeout=15)
