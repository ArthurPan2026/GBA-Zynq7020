#ifndef PS_CART_DETECT_H
#define PS_CART_DETECT_H
#include <stdint.h>
#include <stddef.h>
#include <string.h>

/* Fallback for modified headers. Inspect the final contiguous image, so
 * signatures spanning two filesystem chunks are not missed. Require the
 * RTC library, all three aligned I/O references and a reserved window. */
static inline int PsCart_HasRtc(const uint8_t *rom, size_t bytes) {
    size_t i;
    unsigned mask = 0;
    const uint8_t *p;
    if (!rom || bytes < 0xCAU) return 0;
    for (i = 0xC4U; i < 0xCAU; ++i) if (rom[i]) return 0;
    p = rom;
    while ((size_t)(rom + bytes - p) >= 11U) {
        p = (const uint8_t *)memchr(p, 'S', (size_t)(rom + bytes - p) - 10U);
        if (!p) return 0;
        if (memcmp(p, "SIIRTC_V001", 11U) == 0) {
            for (i = 0; i <= bytes - 4U; i += 4U) {
                if (rom[i+1U] || rom[i+2U] || rom[i+3U] != 8U) continue;
                if (rom[i] == 0xC4U) mask |= 1U;
                if (rom[i] == 0xC6U) mask |= 2U;
                if (rom[i] == 0xC8U) mask |= 4U;
                if (mask == 7U) return 1;
            }
            return 0;
        }
        ++p;
    }
    return 0;
}
#endif
