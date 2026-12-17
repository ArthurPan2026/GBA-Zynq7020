#pragma once
#include "Gamepad/pad_service.h"
#include "Gamepad/pad_calibration.h"

typedef struct {
    uint8_t layout,deadzone,pause,rumble,custom;
    uint8_t key[10]; /* U D L R A B L R START SELECT */
} PadProfile;

typedef struct {
    PsAppInputUsbDeviceInfo info;
    uint32_t reports,rejected;
    uint16_t desc_len;
    uint8_t desc[2048],sample[8][64],length[8],count,next,source;
} PadTrace;

typedef struct {
    char id[56];
    uint32_t generation,revision;
    PadProfile profile;
    PadCalibration cal;
    const PadTrace *trace;
    uint8_t calibrated,export_kind;
    uint8_t save,success,found;
} PadJob;

uint32_t PadProfile_Crc(const uint8_t *data,size_t len);
void PadStorage_Start(void);
int PadStorage_Post(const PadJob *job);
int PadStorage_Result(PadJob *job);
int PadProfile_Valid(const PadProfile *profile);
