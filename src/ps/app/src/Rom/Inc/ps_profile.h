#ifndef PS_PROFILE_H
#define PS_PROFILE_H
#include <stdint.h>
#include <string.h>
#include "Rom/Inc/ps_cart_compat.h"
enum { PS_PROFILE_COUNT=4, PS_CONTENT_CAP=74, PS_PROFILE_CAP=80 };
typedef struct {
    uint32_t magic, digest[8], length, generation, profile, crc;
} PsProfileRecord;

static inline void PsProfile_Content(char out[PS_CONTENT_CAP],const uint32_t digest[8],uint32_t length) {
    const char hex[]="0123456789abcdef";
    for (unsigned i=0;i<9;i++) {
        uint32_t x=i==8 ? length : digest[i];
        if (i==8) *out++='-';
        for (int shift=28;shift>=0;shift-=4) *out++=hex[(x>>shift)&15u];
    }
    *out=0;
}

static inline int PsProfile_Valid(const PsProfileRecord *r,const uint32_t digest[8],
                                  uint32_t length,uint32_t crc) {
    return r->magic==0x32504647u && !memcmp(r->digest,digest,32) && r->length==length &&
           r->generation && r->profile<PS_PROFILE_COUNT && r->crc==crc;
}

static inline int PsProfile_Newer(uint32_t a,uint32_t b) {
    return a!=b && a-b<0x80000000u;
}
#endif
