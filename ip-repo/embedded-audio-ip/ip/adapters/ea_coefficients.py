# SPDX-License-Identifier: CERN-OHL-W-2.0
"""Build normalized, fractional-delay 24-bit stereo ASRC coefficient tables."""
import math
from pathlib import Path
import sys

RATES = (32000, 44100, 48000, 88200, 96000, 176400, 192000)

def bank(rate):
    taps = 64 if rate <= 48000 else 128 if rate <= 96000 else 256
    cutoff = .458 * min(1., 48000 / rate)
    for phase in range(33):
        center = taps // 2 - 1 + phase / 32
        row = []
        for i in range(taps):
            x = i - center
            a = math.pi * x / (taps // 2)
            win = .42 + .5 * math.cos(a) + .08 * math.cos(2*a)
            row.append(win * (2*cutoff if not x else math.sin(2*math.pi*cutoff*x)/(math.pi*x)))
        q = [round(v * 131072 / sum(row)) for v in row]
        q[round(center)] += 131072 - sum(q)
        assert min(q) >= -131072 and max(q) < 131072
        yield q

def table(rate):
    return ''.join(f'{v & 0x3ffff:05x}\n' for row in bank(rate) for v in row)

if __name__ == '__main__':
    if len(sys.argv) == 2 and sys.argv[1] == '--check':
        for rate in RATES:
            assert (Path(__file__).parent / f'ea_{rate}.mem').read_text() == table(rate)
        print('ASRC_ROM_PASS')
    else:
        rate = int(sys.argv[1])
        assert rate in RATES
        sys.stdout.write(table(rate))
