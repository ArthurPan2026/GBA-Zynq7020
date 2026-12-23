#ifndef PS_STATE_IMAGE_H
#define PS_STATE_IMAGE_H

#include <stdint.h>
#include <string.h>
#include "ps_pl_contract_generated.h"

/* The core consumes a fixed number of 32-bit words. Store the metadata
 * immediately after this region. Never export the unused DDR slot tail. */
#define PS_STATE_WORDS 0x18346U
#define PS_STATE_FILE_BYTES ((PS_STATE_WORDS + 24U) * 4U)
#if PS_STATE_FILE_BYTES > PS_PL_DDR_SLOT_SIZE
#error Snapshot exceeds DDR slot
#endif

static inline uint32_t PsState_Crc32(const void *data, uint32_t bytes) {
    const uint8_t *p = (const uint8_t *)data;
    uint32_t crc = UINT32_MAX;
    uint32_t i;
    for (i = 0; i < bytes; ++i) {
        unsigned bit;
        crc ^= p[i];
        for (bit = 0; bit < 8U; ++bit) {
            crc = (crc >> 1) ^ ((0U - (crc & 1U)) & 0xEDB88320U);
        }
    }
    return ~crc;
}

static inline uint32_t PsState_Checksum(const uint32_t *image) {
    return PsState_Crc32(image, PS_STATE_FILE_BYTES - 4U);
}

static inline int PsState_Seal(uint32_t *image, uint32_t rom_crc, uint32_t rom_bytes, const char *profile) {
    if (!profile || strlen(profile)!=76 || !image || image[1] != PS_STATE_WORDS || !rom_bytes) return 0;
    image[0] = 0; /* Header counter disabled in zynq_gba_top. */
    image[PS_STATE_WORDS] = 0x32535347U; /* GSS2 */
    image[PS_STATE_WORDS+1U] = PS_PL_ABI_BUILD_ID;
    image[PS_STATE_WORDS+2U] = rom_crc;
    image[PS_STATE_WORDS+3U] = rom_bytes;
    memcpy(image+PS_STATE_WORDS+4U,profile,76U);
    image[PS_STATE_WORDS+23U] = PsState_Checksum(image);
    return 1;
}

static inline int PsState_Valid(const uint32_t *image, uint32_t bytes,
                                uint32_t rom_crc, uint32_t rom_bytes, const char *profile) {
    return image && bytes == PS_STATE_FILE_BYTES && rom_bytes &&
           image[0] == 0U && image[1] == PS_STATE_WORDS &&
           image[PS_STATE_WORDS] == 0x32535347U &&
           image[PS_STATE_WORDS+1U] == PS_PL_ABI_BUILD_ID &&
           image[PS_STATE_WORDS+2U] == rom_crc &&
           image[PS_STATE_WORDS+3U] == rom_bytes &&
           profile && strlen(profile)==76 && !memcmp(image+PS_STATE_WORDS+4U,profile,76U) &&
           image[PS_STATE_WORDS+23U] == PsState_Checksum(image);
}

#endif
