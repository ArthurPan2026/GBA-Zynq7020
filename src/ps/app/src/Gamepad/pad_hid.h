#ifndef GAMEPAD_PAD_HID_H
#define GAMEPAD_PAD_HID_H

#include <stddef.h>
#include <stdint.h>
#include "Gamepad/pad_raw.h"

/* One immutable plan per interface. Offsets include the optional report ID.
 * Only Input items advance the input cursor, including ignored collections. */
#define PAD_HID_MAX_REPORTS 16u
#define PAD_HID_MAX_FIELDS 80u
#define PAD_HID_MAX_BYTES 64u

typedef struct {
    int32_t minimum;
    uint32_t maximum;
    uint16_t bit;
    uint8_t width;
    uint8_t target;
    uint8_t id;
    uint8_t nullable;
    uint8_t slots;
    uint8_t first_usage;
} PadHidField;

typedef struct {
    uint16_t bits;
    uint8_t id;
    uint8_t used;
} PadHidReport;

typedef struct {
    uint64_t button_mask;
    uint8_t axis_mask;
    uint8_t has_hat;
    uint16_t max_bytes;
    uint8_t report_count;
    uint8_t field_count;
    uint8_t numbered;
    PadHidReport reports[PAD_HID_MAX_REPORTS];
    PadHidField fields[PAD_HID_MAX_FIELDS];
} PadHid;

/* Compile once on attach. Returns 1 for a usable layout, 0 for unrelated
 * collections and -1 for malformed or unsupported descriptors. On failure
 * the plan is cleared. Do not publish it until compilation succeeds. */
int PadHid_Compile(PadHid *plan, const uint8_t *descriptor, size_t length);

/* Zero the raw state at attach. Each ID updates only its own controls.
 * Returns 1 for an update, 0 for an unrelated ID and -1 for a bad packet.
 * Both non-success paths leave the raw state intact. */
int PadHid_Decode(const PadHid *plan, const uint8_t *packet, size_t length, PadRaw *raw);

#endif
