#pragma once
#include <stddef.h>
#include <stdint.h>
#include "Input/Inc/ps_app_input_device.h"

enum { PAD_LAYOUT, PAD_LEARN, PAD_CANCEL, PAD_RESET, PAD_DEADZONE, PAD_PAUSE,
       PAD_RUMBLE, PAD_CONFIRM, PAD_SKIP, PAD_CENTER, PAD_RANGE_SAVE,
       PAD_CAL_CANCEL, PAD_CLEAR_CAL, PAD_EXPORT_PROFILE, PAD_EXPORT_DIAG, PAD_ACCEPT_DEFAULT, PAD_LATER };
enum { PAD_LEGACY, PAD_HID, PAD_DS4, PAD_DUALSENSE, PAD_GIP };
typedef struct {
    char name[32];
    uint16_t vid,pid,buttons;
    int16_t lx,ly,rx,ry;
    uint8_t connected,layout,learning,step,deadzone,pause,rumble,saved,dirty;
    uint8_t lt,rt,capable,needs_setup,first_use,waiting;
    uint32_t crc,generation;
    uint8_t has_custom,source,calibrated,calibrating,range_mask,can_calibrate;
    uint8_t export_state,export_kind,protocol,interface_number;
    int16_t center[2];
    uint32_t reports,rejected;
} PadView;

void PadService_Get(PadView *out);
int PadService_Command(int cmd, int arg);
int PadService_RumbleEnabled(void);
int PadService_Probe(PsAppInputUsbDeviceInfo *info, const uint8_t *desc, size_t len);
int PadService_Attach(const PsAppInputUsbDeviceInfo *info, const char *name, int capable);
int PadService_Detach(void);
void PadService_Start(void);
int PadService_Decode(const PsAppInputUsbDeviceInfo *info, const uint8_t *data,
                      size_t len, PsAppInputPadState *out);
void PadService_Apply(PsAppInputPadState *state);
int PadService_SwapAB(void);
int PadService_Threshold(void);
void PadService_Poll(void);
void PadService_Dump(void);
void PadService_Report(const uint8_t *data,size_t len,int accepted);
