#include "Rom/Inc/ps_rom_scan.h"
#include <assert.h>
#include <stdio.h>

static uint32_t reference(const uint8_t *data, uint32_t n) {
    uint32_t crc = UINT32_MAX;
    for (uint32_t i = 0; i < n; ++i) {
        crc ^= data[i];
        for (unsigned b = 0; b < 8; ++b)
            crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320U : 0U);
    }
    return ~crc;
}

static uint32_t find(const uint8_t *p, uint32_t n, const char *str) {
    size_t len = strlen(str);
    for (uint32_t i = 0; i + len <= n; ++i)
        if (!memcmp(p+i, str, len)) return i;
    return UINT32_MAX;
}

static void check(const uint8_t *p, uint32_t n, uint32_t split) {
    PsRomScan s;
    PsRomScan_Init(&s);
    PsRomScan_Append(&s, p, 0, split);
    PsRomScan_Append(&s, p, split, n-split);
    assert(~s.crc_state == reference(p, n));
    assert(s.flash1m_offset == find(p, n, "FLASH1M_V"));
    assert(s.flash_offset == find(p, n, "FLASH_V"));
    assert(s.sram_offset == find(p, n, "SRAM_V"));
    assert(s.eeprom_offset == find(p, n, "EEPROM_V"));
}

int main(void) {
    for (unsigned b = 0; b < 256; ++b) {
        uint32_t x = b;
        for (unsigned r = 0; r < 8; ++r) {
            for (unsigned j = 0; j < 8; ++j)
                x = (x >> 1) ^ ((x & 1) ? 0xedb88320U : 0U);
            assert(x == ps_rom_crc[r][b]);
        }
    }
    uint8_t lanes[64];
    for (unsigned i = 0; i < 8; ++i) {
        memset(lanes, 'V', sizeof lanes);
        memcpy(lanes+i, "FLASH1M_VFLASH_VSRAM_VEEPROM_V", 30);
        for (unsigned j = 0; j <= sizeof lanes; ++j) check(lanes, sizeof lanes, j);
    }
    static const uint8_t p[] = "SRAM_V\0FLASH_VFLASH1M_V_SRAM_VEEPROM_VFLASH1M_V";
    static uint8_t image[131072+11];
    for (unsigned n = 0; n < sizeof p; ++n)
        for (unsigned i = 0; i <= n; ++i) check(p, n, i);
    for (unsigned i = 0; i < sizeof image; ++i) image[i] = (uint8_t)i;
    memcpy(image + 131071, "FLASH1M_V", 9);
    check(image, sizeof image, 131072);
    check(image, 131072, 131072);
    check((const uint8_t *)"123456789", 9, 3);
    assert(reference((const uint8_t *)"123456789", 9) == 0xcbf43926U);
    puts("ROM scan PASS");
    return 0;
}
