// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "ssm2603.h"

// Zybo Z7, 12.288 MHz MCLK, 48 kHz stereo in 24-bit I2S format.
// Keep the external active-low mute asserted throughout. R2 bit 8
// loads both channels. 0 is true HP mute, 0x79 is fixed unity gain.
enum { SSM_ZYBO_FIXED = 0x79 };
static inline int ssm_zybo_Prepare(const SsmBus *bus) {
    if (!bus || !bus->wait_us) return -1;
    // A reset with OUT held down in both passes left the cold channel
    // distorted. Bias the output once with both HP and DAC muted.
    for (unsigned pass=0; pass<2; ++pass) {
        if (ssm_set(bus,15,0)) goto fail;
        bus->wait_us(bus->arg,1000);
        if (ssm_set(bus,6,0x77) || ssm_mute(bus,1) || ssm_volume(bus,0) ||
            ssm_set(bus,4,2) || ssm_set(bus,0,0x197) ||
            ssm_set(bus,7,10) || ssm_set(bus,8,0)) goto fail;
        // 10.1 uF VMID, nominal settling time 72 ms (Rev D, p.11).
        bus->wait_us(bus->arg,150000);
        if (ssm_set(bus,9,1) || ssm_set(bus,4,0x12)) goto fail;
        bus->wait_us(bus->arg,20000);
        if (!pass) {
            if (ssm_set(bus,6,0x67)) goto fail;
            bus->wait_us(bus->arg,300000);
        }
    }
    return 0;
fail:
    (void)ssm_mute(bus,1);
    (void)ssm_volume(bus,0);
    (void)ssm_set(bus,6,0x77);
    return -1;
}

// Only power the headphone amplifier on first selection, after routing.
static inline int ssm_zybo_Enable(const SsmBus *bus) {
    if (!bus || !bus->wait_us || ssm_set(bus,6,0x67)) return -1;
    bus->wait_us(bus->arg,40000);
    if (ssm_volume(bus,SSM_ZYBO_FIXED)) return -1;
    bus->wait_us(bus->arg,20000);
    return 0;
}

// 48 kHz / 24-bit duplex. Keep codec_muten low until the TX path is primed.
// Do not enable the line ADC until the muted headphone bias sequence finishes.
static inline int ssm_zybo_PrepareLine(const SsmBus *bus) {
    if (ssm_zybo_Prepare(bus)) return -1;
    if (!ssm_zybo_Enable(bus) && !ssm_set(bus,6,0x62) &&
        !ssm_set(bus,0,0x117)) return 0;
    (void)ssm_mute(bus,1);
    (void)ssm_volume(bus,0);
    (void)ssm_set(bus,6,0x77);
    return -1;
}

// Same 1 dB steps as the old 0x30..0x79 mapping, expressed in Q15.
// 20675 * 10^((round(73*p/100)-73)/20), with explicit silence at 0.
static inline uint16_t ssm_zybo_Gain(unsigned percent) {
    static const uint16_t gain[101] = {
        0, 5, 5, 6, 7, 7, 7, 8, 9, 10,
        10, 12, 13, 13, 15, 16, 18, 18, 21, 23,
        26, 26, 29, 33, 37, 37, 41, 46, 46, 52,
        58, 65, 65, 73, 82, 92, 92, 104, 116, 116,
        130, 146, 164, 164, 184, 207, 232, 232, 260, 292,
        328, 328, 368, 413, 413, 463, 519, 583, 583, 654,
        734, 823, 823, 924, 1036, 1036, 1163, 1305, 1464, 1464,
        1642, 1843, 2068, 2068, 2320, 2603, 2603, 2920, 3277, 3677,
        3677, 4125, 4629, 5193, 5193, 5827, 6538, 7336, 7336, 8231,
        9235, 9235, 10362, 11626, 13045, 13045, 14637, 16423, 18427, 18427, 20675,
    };
    return gain[percent>100 ? 100 : percent];
}
