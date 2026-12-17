#ifndef GAMEPAD_PAD_WIRE_H
#define GAMEPAD_PAD_WIRE_H

#include <stddef.h>
#include <stdint.h>
#include "Input/Inc/ps_app_input_device.h"

/* Wired input only. The caller identifies the product and interface first.
 * 1 = complete sample, 0 = unrelated message, -1 = malformed sample.
 * Non-success never changes the output. */
int PadWire_Decode(uint8_t protocol_id, const uint8_t *data, size_t len,
                   PsAppInputPadState *out);

#endif
