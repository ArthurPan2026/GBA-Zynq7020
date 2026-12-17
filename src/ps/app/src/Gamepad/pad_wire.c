#include "Gamepad/pad_wire.h"
#include "Gamepad/pad_service.h"
#include "Input/Inc/ps_xinput_xbox360.h"

static int16_t stick8(uint8_t v) {
    /* Keep both 0x7f and 0x80 at rest. Map each half to its signed endpoint. */
    if (v < 128) return (int16_t)(-((127 - (int32_t)v) * 32768 / 127));
    return (int16_t)(((int32_t)v - 128) * 32767 / 127);
}

static int sony(const uint8_t *data, size_t len, int ds4, PsAppInputPadState *pad) {
    /* The sticks share offsets. DS4 places triggers after buttons, whereas
     * DualSense places them before the sequence number and button bytes. */
    static const uint8_t dpad[] = {1, 9, 8, 10, 2, 6, 4, 5, 0};
    if (data[0] != 1) return 0;
    if (len != 64) return -1;
    const uint8_t *keys = data + (ds4 ? 5 : 8);
    unsigned hat = keys[0] & 15;
    if (hat > 8) return -1;
    uint16_t buttons = dpad[hat];
    if (keys[0] & 0x10) buttons |= PS_XINPUT_BUTTON_MASK_X; /* west */
    if (keys[0] & 0x20) buttons |= PS_XINPUT_BUTTON_MASK_A; /* south */
    if (keys[0] & 0x40) buttons |= PS_XINPUT_BUTTON_MASK_B; /* east */
    if (keys[0] & 0x80) buttons |= PS_XINPUT_BUTTON_MASK_Y; /* north */
    if (keys[1] & 0x01) buttons |= PS_XINPUT_BUTTON_MASK_LB;
    if (keys[1] & 0x02) buttons |= PS_XINPUT_BUTTON_MASK_RB;
    if (keys[1] & 0x10) buttons |= PS_XINPUT_BUTTON_MASK_BACK;
    if (keys[1] & 0x20) buttons |= PS_XINPUT_BUTTON_MASK_START;
    if (keys[1] & 0x40) buttons |= PS_XINPUT_BUTTON_MASK_L3;
    if (keys[1] & 0x80) buttons |= PS_XINPUT_BUTTON_MASK_R3;
    if (keys[2] & 0x01) buttons |= PS_XINPUT_BUTTON_MASK_GUIDE;
    pad->buttons = buttons;
    pad->lt = data[ds4 ? 8 : 5];
    pad->rt = data[ds4 ? 9 : 6];
    pad->lx = stick8(data[1]);
    pad->ly = stick8((uint8_t)(255 - data[2]));
    pad->rx = stick8(data[3]);
    pad->ry = stick8((uint8_t)(255 - data[4]));
    return 1;
}

static uint16_t word(const uint8_t *p) {
    return (uint16_t)(p[0] | (uint16_t)p[1] << 8);
}

static int16_t stick16(const uint8_t *p) {
    int32_t v = word(p);
    return (int16_t)(v >= 32768 ? v - 65536 : v);
}

static int gip(const uint8_t *data, size_t len, PsAppInputPadState *pad) {
    /* MS-GIPUSB 3.1.5.6.1.1. Only an unfragmented primary gamepad report
     * has this layout. Extensions may follow its 14-byte standard payload. */
    if (data[0] != 0x20) return 0;
    if (len < 4) return -1;
    if (data[1] != 0) return 0;
    if (data[3] < 14 || len < 4u + data[3]) return -1;
    unsigned lt = word(data + 6), rt = word(data + 8);
    if (lt > 1023 || rt > 1023) return -1;
    uint16_t buttons = data[5] & 15;
    if (data[4] & 0x04) buttons |= PS_XINPUT_BUTTON_MASK_START;
    if (data[4] & 0x08) buttons |= PS_XINPUT_BUTTON_MASK_BACK;
    if (data[4] & 0x10) buttons |= PS_XINPUT_BUTTON_MASK_A;
    if (data[4] & 0x20) buttons |= PS_XINPUT_BUTTON_MASK_B;
    if (data[4] & 0x40) buttons |= PS_XINPUT_BUTTON_MASK_X;
    if (data[4] & 0x80) buttons |= PS_XINPUT_BUTTON_MASK_Y;
    if (data[5] & 0x10) buttons |= PS_XINPUT_BUTTON_MASK_LB;
    if (data[5] & 0x20) buttons |= PS_XINPUT_BUTTON_MASK_RB;
    if (data[5] & 0x40) buttons |= PS_XINPUT_BUTTON_MASK_L3;
    if (data[5] & 0x80) buttons |= PS_XINPUT_BUTTON_MASK_R3;
    pad->buttons = buttons;
    pad->lt = (uint8_t)((lt * 255u + 511u) / 1023u);
    pad->rt = (uint8_t)((rt * 255u + 511u) / 1023u);
    pad->lx = stick16(data + 10);
    pad->ly = stick16(data + 12);
    pad->rx = stick16(data + 14);
    pad->ry = stick16(data + 16);
    return 1;
}

int PadWire_Decode(uint8_t protocol_id, const uint8_t *data, size_t len,
                   PsAppInputPadState *out) {
    if (!out || !data || !len || len > 64) return -1;
    switch (protocol_id) {
    case PAD_DS4: return sony(data, len, 1, out);
    case PAD_DUALSENSE: return sony(data, len, 0, out);
    case PAD_GIP: return gip(data, len, out);
    default: return 0;
    }
}
