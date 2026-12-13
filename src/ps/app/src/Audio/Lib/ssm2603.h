// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <stdint.h>
typedef struct {
    void *arg;
    int (*write)(void *, uint8_t, const uint8_t *, unsigned);
    void (*wait_us)(void *, uint32_t);
    uint8_t address;
} SsmBus;
enum { EA_LINE=1, EA_MIC=2 };
int ssm_rate(unsigned hz, uint16_t *value);
int ssm_word(unsigned bits, uint16_t *value);
int ssm_set(const SsmBus *b, unsigned reg, unsigned val);
int ssm_volume(const SsmBus *b, unsigned code);
int ssm_init(const SsmBus *b, unsigned rate, unsigned bits, unsigned input);
int ssm_input_gain(const SsmBus *b, unsigned gain);
int ssm_mute(const SsmBus *b, int mute);
