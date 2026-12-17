#pragma once
#include <stdint.h>

/* Axis order X,Y. The sign convention is the device's right/down positive. */
typedef struct { int16_t center[2],lo[2],hi[2]; } PadCalibration;
static inline int PadCal_Valid(const PadCalibration *c) {
    for(unsigned i=0;i<2;i++) {
        int z=c->center[i];
        if(z < -8192 || z > 8192 || z-c->lo[i]<16384 || c->hi[i]-z<16384)
            return 0;
    }
    return 1;
}
static inline int16_t PadCal_Map(const PadCalibration *c,unsigned i,int16_t x) {
    int z=c->center[i];
    if(x<=c->lo[i]) return INT16_MIN;
    if(x>=c->hi[i]) return INT16_MAX;
    if(x<z) return (int16_t)(-((z-x)*32768/(z-c->lo[i])));
    return (int16_t)((x-z)*32767/(c->hi[i]-z));
}
