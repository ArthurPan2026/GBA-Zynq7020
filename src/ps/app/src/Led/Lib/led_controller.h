#ifndef LED_CONTROLLER_H
#define LED_CONTROLLER_H
#include <stdint.h>
enum led_mode { LED_STEADY, LED_BLINK, LED_CHASE, LED_BREATHE };
/* Channels 0..3: LD0..3. Channels 4..6 and 7..9: LD5 and LD6 in RGB order. */
static inline uint32_t led_word(enum led_mode mode, const uint8_t level[10]) {
    uint32_t word = (uint32_t)mode << 30;
    for (unsigned i=0; i<10; ++i)
        word |= ((uint32_t)(level[i] & 7u)) << (3u*i);
    return word;
}
/* Use a mapped, uncached AXI device base address. */
static inline void led_write(uintptr_t base, uint32_t word) {
    *(volatile uint32_t *)base = word;
}
static inline uint32_t led_status(uintptr_t base) {
    return *(volatile const uint32_t *)(base + 4u);
}
#endif
