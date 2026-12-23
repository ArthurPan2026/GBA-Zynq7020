#ifndef PS_EXFAT_GUARD_H
#define PS_EXFAT_GUARD_H
#include "Storage/Inc/ps_fat32_guard.h"

/* Single owner. Same fixed RAM limits as the FAT32 checker. Only accept
 * the single-FAT, contiguous allocation bitmap supported by this BSP. */
typedef struct { uint32_t start, count, contiguous; } ExRange;
static ExRange ex_dirs[PS_FAT_MAX_DIRS];
static uint32_t ex_bitmap;
static uint64_t ExSize(const uint8_t *p) {
    return PsFat_U32(p) | ((uint64_t)PsFat_U32(p+4)<<32);
}

static PsFatCheck ExClaim(const PsFatGeometry *g,uint32_t *cluster,int contiguous) {
    uint32_t c=*cluster;
    ps_fat_fault=c;
    if (c<2 || c>=g->entries) return PS_FAT_LINK;
    uint32_t bit=c-2;
    uint8_t mask=1u<<(bit&7);
    if (ps_fat_seen[bit>>3]&mask) return PS_FAT_SHARED;
    ps_fat_seen[bit>>3]|=mask;
    if (contiguous) { *cluster=c+1; return PS_FAT_OK; }
    if (ps_fat_cached!=c/128) {
        if (!g->read(g->fat+c/128,ps_fat_sector)) return PS_FAT_IO;
        ps_fat_cached=c/128;
    }
    uint32_t next=PsFat_U32(ps_fat_sector+4*(c%128));
    if (next==UINT32_MAX) next=0;
    else if (next<2 || next>=g->entries) return PS_FAT_LINK;
    *cluster=next;
    return PS_FAT_OK;
}

static PsFatCheck ExAdd(const PsFatGeometry *g,const uint8_t *r,int directory,
                         int contiguous,uint32_t *dirs) {
    uint64_t bytes=ExSize(r+24), width=(uint64_t)g->sectors_per_cluster*512;
    uint32_t c=PsFat_U32(r+20);
    if (!bytes) return (directory || c || contiguous) ? PS_FAT_LENGTH : PS_FAT_OK;
    if (bytes>width*(g->entries-2) || (directory && bytes%width)) return PS_FAT_LENGTH;
    uint32_t n=1+(bytes-1)/width;
    if (directory) {
        if (*dirs>=PS_FAT_MAX_DIRS) return PS_FAT_LIMIT;
        ex_dirs[(*dirs)++]=(ExRange){c,n,contiguous};
        return PS_FAT_OK;
    }
    if (r[0]==0x81) {
        if (ex_bitmap || r[1] || bytes<((g->entries-2u)+7u)/8u || c<2 || c>=g->entries)
            return PS_FAT_LENGTH;
        ex_bitmap=g->data+(c-2)*g->sectors_per_cluster;
    }
    while (n--) {
        uint32_t prev=c;
        PsFatCheck rc=ExClaim(g,&c,contiguous);
        if (rc) return rc;
        if (r[0]==0x81 && n && c!=prev+1) return PS_FAT_LINK;
    }
    return (!contiguous && c) ? PS_FAT_LENGTH : PS_FAT_OK;
}

static PsFatCheck PsExFat_Check(const PsFatGeometry *g,uint32_t boot,uint32_t sectors) {
    uint32_t sum=0,dirs=1;
    uint8_t *b=ps_fat_dir;
    if (boot>=sectors || sectors-boot<24 || g->entries<3 || g->entries>PS_FAT_MAX_ENTRIES ||
        g->copies!=1 || g->fat_sectors<(g->entries+127)/128 ||
        g->fat<boot+24 || (uint64_t)g->fat+g->fat_sectors>g->data) return PS_FAT_LIMIT;
    for (unsigned i=0;i<12;i++) {
        if (!g->read(boot+i,b)) return PS_FAT_IO;
        if (!i && (memcmp(b+3,"EXFAT   ",8) || b[108]!=9 || b[109]>16 ||
            g->sectors_per_cluster!=(1u<<b[109]) || b[110]!=1 || (b[106]&7) ||
            PsFat_U32(b+80)!=g->fat-boot || PsFat_U32(b+84)!=g->fat_sectors ||
            PsFat_U32(b+88)!=g->data-boot || PsFat_U32(b+92)!=g->entries-2 ||
            PsFat_U32(b+96)!=g->root || ExSize(b+72)>sectors-boot ||
            (uint64_t)(g->data-boot)+(uint64_t)(g->entries-2)*g->sectors_per_cluster>ExSize(b+72)))
            return PS_FAT_LIMIT;
        if (i==11) {
            for (unsigned j=0;j<512;j+=4) if (PsFat_U32(b+j)!=sum) return PS_FAT_MIRROR;
        } else for (unsigned j=0;j<512;j++) {
            if (!i && (j==106 || j==107 || j==112)) continue;
            sum=((sum>>1)|(sum<<31))+b[j];
        }
    }
    memset(ps_fat_seen,0,(g->entries+7)/8);
    ps_fat_cached=UINT32_MAX;
    ex_bitmap=0;
    ex_dirs[0]=(ExRange){g->root,0,0};
    for (uint32_t i=0;i<dirs;i++) {
        ExRange range=ex_dirs[i];
        uint32_t c=range.start;
        unsigned ended=0,left=0,dir=0,stream=0;
        uint16_t crc=0,expected=0;
        do {
            uint32_t prev=c;
            PsFatCheck rc=ExClaim(g,&c,range.contiguous);
            if (rc) return rc;
            uint32_t base=g->data+(prev-2)*g->sectors_per_cluster;
            for (unsigned j=0;!ended && j<g->sectors_per_cluster;j++) {
                if (!g->read(base+j,b)) return PS_FAT_IO;
                for (uint8_t *r=b;r<b+512;r+=32) {
                    if (left) {
                        if (stream) {
                            if (*r!=0xc0 || !(r[1]&1) || !r[3] || (r[3]+14u)/15u!=left-1 ||
                                ExSize(r+8)>ExSize(r+24)) return PS_FAT_LENGTH;
                            rc=ExAdd(g,r,dir,r[1]&2,&dirs);
                            if (rc) return rc;
                            stream=0;
                        } else if (*r!=0xc1) return PS_FAT_LINK;
                        for (unsigned k=0;k<32;k++) crc=((crc>>1)|(crc<<15))+r[k];
                        if (!--left && crc!=expected) return PS_FAT_MIRROR;
                    } else if (!*r) { ended=1; break; }
                    else if (!(*r&128) || *r==0x83) continue;
                    else if (!i && (*r==0x81 || *r==0x82)) {
                        rc=ExAdd(g,r,0,0,&dirs);
                        if (rc) return rc;
                    } else if (*r==0x85) {
                        left=r[1];
                        if (left<2 || left>18) return PS_FAT_LENGTH;
                        dir=r[4]&16;
                        stream=1;
                        expected=PsFat_U16(r+2);
                        crc=0;
                        for (unsigned k=0;k<32;k++) if (k!=2 && k!=3)
                            crc=((crc>>1)|(crc<<15))+r[k];
                    } else return PS_FAT_LINK;
                }
            }
        } while (i ? --range.count!=0 : c!=0);
        if (left || (i && !range.contiguous && c)) return PS_FAT_LENGTH;
    }
    if (!ex_bitmap) return PS_FAT_LINK;
    uint32_t len=(g->entries-2+7)/8;
    for (uint32_t i=0;i<len;i++) {
        if (!(i%512) && !g->read(ex_bitmap+i/512,b)) return PS_FAT_IO;
        if (ps_fat_seen[i]&~b[i%512]) return PS_FAT_LINK;
    }
    return PS_FAT_OK;
}
#endif
