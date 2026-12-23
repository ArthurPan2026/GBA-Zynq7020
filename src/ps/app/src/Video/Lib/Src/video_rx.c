#include "video_rx.h"
#include <stddef.h>
static inline volatile uint32_t *reg32(uintptr_t base, unsigned offset) {
    return (volatile uint32_t *)(base + offset);
}

int evip_rx_read(uintptr_t base, evip_rx_status *out) {
    if (!out || !base || *reg32(base, EVIP_RX_ID) != 0x45560300u) return -1;
    for (unsigned retry = 0; retry < 8; ++retry) {
        uint32_t link = *reg32(base, EVIP_RX_LINK);
        if ((link & 0xe3u) != 0xe3u) return -2;
        uint32_t frames = *reg32(base, EVIP_RX_FRAMES);
        uint32_t size = *reg32(base, EVIP_RX_SIZE);
        uint32_t khz = *reg32(base, EVIP_RX_CLOCK_KHZ);
        uint32_t n = *reg32(base, EVIP_RX_N);
        uint32_t cts = *reg32(base, EVIP_RX_CTS);
        uint32_t info = *reg32(base, EVIP_RX_INFO);
        uint32_t drops = *reg32(base, EVIP_RX_DROPS);
        uint32_t errors = *reg32(base, EVIP_RX_ERRORS);
        if (!(info & 4u) || frames != *reg32(base, EVIP_RX_FRAMES) ||
            link != *reg32(base, EVIP_RX_LINK)) continue;
        if (n != *reg32(base, EVIP_RX_N) || cts != *reg32(base, EVIP_RX_CTS)) continue;
        uint64_t denom = (*reg32(base, EVIP_RX_REF_VALID) & 1u) ? (uint64_t)128 * cts : 0;
        uint32_t hz = denom ? (uint32_t)(((uint64_t)khz*1000*n + denom/2)/denom) : 0;
        *out = (evip_rx_status){size & 65535u, size >> 16, khz, frames, hz, drops, errors, info};
        return 0;
    }
    return -3;
}

int evip_rx_set_edid(uintptr_t base, const uint8_t edid[256], unsigned timeout_reads) {
    if (!base || !edid || *reg32(base, EVIP_RX_ID) != 0x45560300u) return -1;
    if (*reg32(base, EVIP_RX_LINK) & 8u) return -2;
    for (unsigned block = 0; block < 2; ++block) {
        uint8_t sum = 0;
        for (unsigned i = 0; i < 128; ++i) sum += edid[block*128+i];
        if (sum) return -3;
    }
    for (unsigned i=0; i<256; i+=4) {
        uint32_t word = 0;
        for (unsigned j=0; j<4; ++j) word |= (uint32_t)edid[i+j] << (8*j);
        *reg32(base, EVIP_RX_SHADOW+i) = word;
    }
    *reg32(base, EVIP_RX_CONTROL) |= 4u;
    while (timeout_reads--) {
        uint32_t link = *reg32(base, EVIP_RX_LINK);
        if (!(link & 8u)) return link & 16u ? -4 : 0;
    }
    return -5;
}
