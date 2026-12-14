#ifndef PS_FAT32_GUARD_H
#define PS_FAT32_GUARD_H
#include <stdint.h>
#include <string.h>

/* Single storage owner. Read directory and allocation metadata only.
 * No FatFs open/unlink calls here: recovery itself can free a shared chain. */
typedef int (*PsFatRead)(uint32_t sector, uint8_t *dst);
typedef struct {
    uint32_t fat, fat_sectors, data, root, entries, sectors_per_cluster, copies;
    PsFatRead read;
} PsFatGeometry;
typedef enum {
    PS_FAT_OK, PS_FAT_LIMIT, PS_FAT_IO, PS_FAT_MIRROR, PS_FAT_LINK,
    PS_FAT_SHARED, PS_FAT_LENGTH
} PsFatCheck;

#define PS_FAT_MAX_ENTRIES (8U * 1024U * 1024U)
#define PS_FAT_MAX_DIRS 4096U
static uint8_t ps_fat_seen[PS_FAT_MAX_ENTRIES / 8U];
static uint32_t ps_fat_dirs[PS_FAT_MAX_DIRS];
static uint8_t ps_fat_sector[512] __attribute__((aligned(64)));
static uint8_t ps_fat_mirror[512] __attribute__((aligned(64)));
static uint8_t ps_fat_dir[512] __attribute__((aligned(64)));
static uint32_t ps_fat_cached, ps_fat_fault;

static uint32_t PsFat_U16(const uint8_t *p) {
    return p[0] | ((uint32_t)p[1] << 8);
}
static uint32_t PsFat_U32(const uint8_t *p) {
    return PsFat_U16(p) | (PsFat_U16(p+2) << 16);
}

/* Both a second owner and a cycle make a cluster unsafe to release. */
static PsFatCheck PsFat_Claim(const PsFatGeometry *g, uint32_t c, uint32_t *next) {
    ps_fat_fault = c;
    if (c < 2 || c >= g->entries) return PS_FAT_LINK;
    uint8_t mask = (uint8_t)(1U << (c & 7U));
    if (ps_fat_seen[c >> 3] & mask) return PS_FAT_SHARED;
    ps_fat_seen[c >> 3] |= mask;
    uint32_t page = c / 128U;
    if (ps_fat_cached != page) {
        if (!g->read(g->fat + page, ps_fat_sector)) return PS_FAT_IO;
        if (g->copies == 2) {
            if (!g->read(g->fat + g->fat_sectors + page, ps_fat_mirror)) return PS_FAT_IO;
            if (memcmp(ps_fat_sector, ps_fat_mirror, 512)) return PS_FAT_MIRROR;
        }
        ps_fat_cached = page;
    }
    *next = PsFat_U32(ps_fat_sector + 4U*(c%128U)) & 0x0fffffffU;
    if (*next >= 0x0ffffff8U) *next = 0;
    else if (*next < 2 || *next >= g->entries) return PS_FAT_LINK;
    return PS_FAT_OK;
}

static PsFatCheck PsFat_Check(const PsFatGeometry *g) {
    uint32_t count = 1;
    ps_fat_cached = UINT32_MAX;
    ps_fat_fault = 0;
    if (g->entries < 3 || g->entries > PS_FAT_MAX_ENTRIES ||
        g->fat_sectors < (g->entries + 127U)/128U ||
        !g->sectors_per_cluster || g->sectors_per_cluster > 128 ||
        !g->copies || g->copies > 2 || g->root < 2 || g->root >= g->entries ||
        (uint64_t)g->fat + (uint64_t)g->fat_sectors*g->copies > g->data ||
        (uint64_t)g->data + (uint64_t)(g->entries-2)*g->sectors_per_cluster > UINT32_MAX)
        return PS_FAT_LIMIT;
    memset(ps_fat_seen, 0, (g->entries + 7U)/8U);
    ps_fat_dirs[0] = g->root;
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t dir = ps_fat_dirs[i];
        int end = 0;
        while (dir) {
            uint32_t base = g->data + (dir-2U)*g->sectors_per_cluster;
            PsFatCheck rc = PsFat_Claim(g, dir, &dir);
            if (rc) return rc;
            for (uint32_t j = 0; !end && j < g->sectors_per_cluster; ++j) {
                if (!g->read(base+j, ps_fat_dir)) return PS_FAT_IO;
                for (unsigned off=0; off<512; off+=32) {
                    const uint8_t *r = ps_fat_dir+off;
                    if (!r[0]) { end = 1; break; }
                    if (r[0]==0xe5 || r[0]=='.' || (r[11]&8U)) continue;
                    uint32_t c = (PsFat_U16(r+20)<<16) | PsFat_U16(r+26);
                    if (r[11]&16U) {
                        if (count==PS_FAT_MAX_DIRS) return PS_FAT_LIMIT;
                        if (c<2 || c>=g->entries) return PS_FAT_LINK;
                        ps_fat_dirs[count++] = c;
                    } else {
                        uint32_t bytes = PsFat_U32(r+28);
                        uint32_t needed = bytes ? 1+(bytes-1)/(512U*g->sectors_per_cluster) : 0;
                        while (c) {
                            rc = PsFat_Claim(g, c, &c);
                            if (rc) return rc;
                            if (!needed) return PS_FAT_LENGTH;
                            --needed;
                        }
                        if (needed) return PS_FAT_LENGTH;
                    }
                }
            }
        }
    }
    return PS_FAT_OK;
}
#endif
