// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <stdint.h>
#include "ea_regs.h"
enum { EA_TX=1, EA_RX=2, EA_MUTE=4, EA_ALLOW_OUTPUT=8, EA_RAMP=16,
       EA_LOOP=32, EA_RESET=128 };
typedef struct { uintptr_t base; } AudioIP;
static inline uint32_t ea_read(AudioIP ip, unsigned offset) {
    return *(volatile uint32_t *)(ip.base+offset);
}
static inline void ea_write(AudioIP ip, unsigned offset, uint32_t value) {
    *(volatile uint32_t *)(ip.base+offset)=value;
}
static inline int ea_configure(AudioIP ip, unsigned hz, unsigned bits) {
    if (ea_read(ip,EA_ID)!=0x45414950 || ea_read(ip,EA_ABI)!=0x10000 ||
        ea_read(ip,EA_RATE)!=hz || (ea_read(ip,EA_FORMAT)&255)!=bits) return -1;
    ea_write(ip,EA_CONTROL,EA_RESET);
    ea_write(ip,EA_CONTROL,0);
    ea_write(ip,EA_IRQ_STATUS,15);
    for(unsigned i=0;i<1000000;i++) if(ea_read(ip,EA_STATUS)&1) return 0;
    return -2;
}
typedef struct {
    uint64_t value[10];
    uint32_t epoch,peak_l,peak_r;
} AudioStats;
// Serialize snapshots in the application; reject a concurrent writer or reset.
static inline int ea_snapshot(AudioIP ip, AudioStats *out) {
    if(!out || !(ea_read(ip,EA_STATUS)&1)) return -1;
    out->epoch=ea_read(ip,EA_EPOCH);
    unsigned seq=ea_read(ip,EA_SNAP)+1;
    ea_write(ip,EA_SNAP,seq);
    for(unsigned i=0;i<10;i++) {
        unsigned lo=ea_read(ip,EA_FRAMES+8*i);
        out->value[i]=((uint64_t)ea_read(ip,EA_FRAMES+8*i+4)<<32)|lo;
    }
    out->peak_l=ea_read(ip,EA_PEAK_L);
    out->peak_r=ea_read(ip,EA_PEAK_R);
    return ea_read(ip,EA_SNAP)==seq && ea_read(ip,EA_EPOCH)==out->epoch &&
           (ea_read(ip,EA_STATUS)&1) ? 0:-1;
}
