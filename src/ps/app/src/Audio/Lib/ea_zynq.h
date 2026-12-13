// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "xiicps.h"
#include "sleep.h"
#include "ssm2603.h"
static inline void ea_delay(void *arg, uint32_t us) {
    (void)arg;
    usleep(us);
}
static inline int ea_send(void *arg, uint8_t address, const uint8_t *bytes, unsigned n) {
    XIicPs *bus=(XIicPs *)arg;
    unsigned budget=1000000;
    while (XIicPs_BusIsBusy(bus)) if (!--budget) return -1;
    if (XIicPs_MasterSendPolled(bus,(u8 *)bytes,n,address)!=XST_SUCCESS) return -2;
    while (XIicPs_BusIsBusy(bus)) if (!--budget) return -3;
    return 0;
}
static inline SsmBus ea_bus(XIicPs *iic, uint8_t address) {
    SsmBus bus={iic,ea_send,ea_delay,address};
    return bus;
}
