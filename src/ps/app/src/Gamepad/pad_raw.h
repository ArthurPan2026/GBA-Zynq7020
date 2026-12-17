#pragma once
#include <stdint.h>

typedef struct {
    uint64_t buttons;
    int16_t axis[8]; /* X, Y, Z, Rx, Ry, Rz, slider, dial. Positive Y points down. */
    uint8_t hat; /* up=1 down=2 left=4 right=8 */
} PadRaw;
