#ifndef PS_ROM_SCAN_H
#define PS_ROM_SCAN_H

#include <stdint.h>
#include <string.h>
#include "ps_rom_crc_tables.h"

typedef struct {
    uint32_t flash1m_offset, flash_offset, sram_offset, eeprom_offset;
    uint32_t crc_state;
} PsRomScan;

static inline void PsRomScan_Init(PsRomScan *s) {
    s->flash1m_offset = s->flash_offset = s->sram_offset = s->eeprom_offset = UINT32_MAX;
    s->crc_state = UINT32_MAX;
}

/* Check a potential signature at its last byte. A split signature may
 * inspect the preceding chunk in the contiguous DDR image. */
static inline void PsRomScan_Match(PsRomScan *s, const uint8_t *rom, uint32_t i) {
    if (i < 5 || rom[i] != 'V' || rom[i-1] != '_') return;
    if (i >= 8 && s->flash1m_offset == UINT32_MAX &&
        !memcmp(rom + i - 8, "FLASH1M_V", 9)) s->flash1m_offset = i - 8;
    if (i >= 6 && s->flash_offset == UINT32_MAX &&
        !memcmp(rom + i - 6, "FLASH_V", 7)) s->flash_offset = i - 6;
    if (s->sram_offset == UINT32_MAX &&
        !memcmp(rom + i - 5, "SRAM_V", 6)) s->sram_offset = i - 5;
    if (i >= 7 && s->eeprom_offset == UINT32_MAX &&
        !memcmp(rom + i - 7, "EEPROM_V", 8)) s->eeprom_offset = i - 7;
}

static inline uint32_t PsRomScan_ReadLE(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
           (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

/* A zero byte after XOR indicates a possible final 'V'. */
static inline uint32_t PsRomScan_HasV(uint32_t word) {
    uint32_t x = word ^ 0x56565656U;
    return (x - 0x01010101U) & ~x & 0x80808080U;
}

static inline void PsRomScan_Append(PsRomScan *s, const uint8_t *rom,
                                    uint32_t offset, uint32_t count) {
    uint32_t crc = s->crc_state;
    while (count >= 8U) {
        uint32_t lo = PsRomScan_ReadLE(rom + offset);
        uint32_t hi = PsRomScan_ReadLE(rom + offset + 4U);
        uint32_t a = crc ^ lo;
        crc = ps_rom_crc[7][a & 255U] ^ ps_rom_crc[6][(a >> 8) & 255U] ^
              ps_rom_crc[5][(a >> 16) & 255U] ^ ps_rom_crc[4][a >> 24] ^
              ps_rom_crc[3][hi & 255U] ^ ps_rom_crc[2][(hi >> 8) & 255U] ^
              ps_rom_crc[1][(hi >> 16) & 255U] ^ ps_rom_crc[0][hi >> 24];
        if (PsRomScan_HasV(lo) | PsRomScan_HasV(hi)) {
            for (unsigned k = 0; k < 8; ++k) PsRomScan_Match(s, rom, offset+k);
        }
        offset += 8U;
        count -= 8U;
    }
    while (count != 0U) {
        crc = (crc >> 8) ^ ps_rom_crc[0][(crc ^ rom[offset]) & 255U];
        PsRomScan_Match(s, rom, offset);
        ++offset;
        --count;
    }
    s->crc_state = crc;
}
#endif
