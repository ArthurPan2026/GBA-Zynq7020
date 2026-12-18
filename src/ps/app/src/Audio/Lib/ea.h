// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <stdint.h>
#include "ea_regs.h"
enum { EA_TX=1, EA_RX=2, EA_MUTE=4, EA_ALLOW_OUTPUT=8, EA_RAMP=16,
       EA_LOOP=32, EA_SAFE=64, EA_RESET=128 };
enum { EA_UNITY=32768, EA_MINUS_4_DB=20675, EA_MINUS_6_DB=16423,
       EA_FILLED=65536, EA_LOW=131072, EA_QUIET=262144 };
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
// Call with TX stopped. Keep PCM flowing, padding short clips with zeros.
static inline int ea_start_safe(AudioIP ip,unsigned hz,unsigned bits,
                                unsigned ceiling,unsigned rx) {
    if(ceiling>EA_UNITY || ea_read(ip,EA_BUILD)!=0x10000 ||
       !(ea_read(ip,EA_CAPS)&1) || (rx && !(ea_read(ip,EA_CAPS)&2))) return -1;
    if(ea_configure(ip,hz,bits)) return -2;
    ea_write(ip,EA_CEILING,ceiling);
    ea_write(ip,EA_GAIN,EA_UNITY);
    ea_write(ip,EA_CONTROL,EA_SAFE|EA_MUTE|EA_TX|(rx?EA_RX:0));
    return 0;
}
// Nonblocking. Keep supplying PCM until ea_quiet() succeeds.
static inline int ea_soft_mute(AudioIP ip,int mute) {
    unsigned mode=ea_read(ip,EA_CONTROL);
    if((mode&(EA_SAFE|EA_TX))!=(EA_SAFE|EA_TX)) return -1;
    ea_write(ip,EA_CONTROL,mute?(mode|EA_MUTE):((mode|EA_ALLOW_OUTPUT)&~EA_MUTE));
    return 0;
}
static inline int ea_quiet(AudioIP ip) {
    return (ea_read(ip,EA_CONTROL)&(EA_SAFE|EA_MUTE))==(EA_SAFE|EA_MUTE)
        && (ea_read(ip,EA_GUARD)&EA_QUIET) && (ea_read(ip,EA_STATUS)&3)==1;
}
typedef struct {uint32_t block,peak_l,peak_r,ms_l,ms_r,rail_frames;} AudioMeter;
// The generation check covers block data. rail_frames is a live counter.
static inline int ea_meter_read(AudioIP ip,AudioMeter *m) {
    if(!m || ea_read(ip,EA_BUILD)!=0x10000 || !(ea_read(ip,EA_STATUS)&1))return -1;
    unsigned e=ea_read(ip,EA_EPOCH);
    m->block=ea_read(ip,EA_BLOCKS);
    m->peak_l=ea_read(ip,EA_TX_PEAK_L);m->peak_r=ea_read(ip,EA_TX_PEAK_R);
    m->ms_l=ea_read(ip,EA_MS_L);m->ms_r=ea_read(ip,EA_MS_R);
    m->rail_frames=ea_read(ip,EA_RAILS);
    return m->block && ea_read(ip,EA_BLOCKS)==m->block &&
        e==ea_read(ip,EA_EPOCH) && (ea_read(ip,EA_STATUS)&1)?0:-2;
}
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
