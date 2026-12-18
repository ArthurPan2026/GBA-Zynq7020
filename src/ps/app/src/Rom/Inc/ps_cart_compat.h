#ifndef PS_CART_COMPAT_H
#define PS_CART_COMPAT_H

#include <stdint.h>
#include <string.h>

#ifndef PS_CART_STARTUP_FIXES
#define PS_CART_STARTUP_FIXES 1
#endif

/* SHA-256 over one bounded cartridge image. There is no persistent state.
 * Word order in the digest matches the printed SHA-256 (most significant first). */
static inline uint32_t PsCart_Ror(uint32_t x, unsigned k) {
    return (x >> k) | (x << (32U-k));
}

static inline void PsCart_Hash(const uint8_t *rom, uint32_t len, uint32_t digest[8]) {
    static const uint32_t init[8] = {
        0x6a09e667U,0xbb67ae85U,0x3c6ef372U,0xa54ff53aU,0x510e527fU,0x9b05688cU,
        0x1f83d9abU,0x5be0cd19U
    };
    static const uint32_t round_k[64] = {
        0x428a2f98U,0x71374491U,0xb5c0fbcfU,0xe9b5dba5U,0x3956c25bU,0x59f111f1U,
        0x923f82a4U,0xab1c5ed5U,0xd807aa98U,0x12835b01U,0x243185beU,0x550c7dc3U,
        0x72be5d74U,0x80deb1feU,0x9bdc06a7U,0xc19bf174U,0xe49b69c1U,0xefbe4786U,
        0x0fc19dc6U,0x240ca1ccU,0x2de92c6fU,0x4a7484aaU,0x5cb0a9dcU,0x76f988daU,
        0x983e5152U,0xa831c66dU,0xb00327c8U,0xbf597fc7U,0xc6e00bf3U,0xd5a79147U,
        0x06ca6351U,0x14292967U,0x27b70a85U,0x2e1b2138U,0x4d2c6dfcU,0x53380d13U,
        0x650a7354U,0x766a0abbU,0x81c2c92eU,0x92722c85U,0xa2bfe8a1U,0xa81a664bU,
        0xc24b8b70U,0xc76c51a3U,0xd192e819U,0xd6990624U,0xf40e3585U,0x106aa070U,
        0x19a4c116U,0x1e376c08U,0x2748774cU,0x34b0bcb5U,0x391c0cb3U,0x4ed8aa4aU,
        0x5b9cca4fU,0x682e6ff3U,0x748f82eeU,0x78a5636fU,0x84c87814U,0x8cc70208U,
        0x90befffaU,0xa4506cebU,0xbef9a3f7U,0xc67178f2U
    };
    uint32_t block, i;
    uint32_t total = (len + 72U) & ~63U;
    memcpy(digest, init, sizeof(init));
    for (block=0; block<total; block+=64U) {
        uint32_t w[64], a=digest[0], b=digest[1], c=digest[2], d=digest[3];
        uint32_t e=digest[4], f=digest[5], g=digest[6], h=digest[7];
        for (i=0; i<16U; ++i) {
            uint32_t j, val=0;
            for (j=0; j<4U; ++j) {
                uint32_t p=block+4*i+j;
                uint32_t byte=p<len ? rom[p] : p==len ? 0x80U : 0U;
                val=(val<<8) | byte;
            }
            w[i]=val;
        }
        if (block+64U==total) w[15]=len*8U;
        for (i=16; i<64U; ++i) {
            uint32_t x=w[i-15], y=w[i-2];
            w[i]=w[i-16]+(PsCart_Ror(x,7)^PsCart_Ror(x,18)^(x>>3))+
                 w[i-7]+(PsCart_Ror(y,17)^PsCart_Ror(y,19)^(y>>10));
        }
        for (i=0; i<64U; ++i) {
            uint32_t t=h+(PsCart_Ror(e,6)^PsCart_Ror(e,11)^PsCart_Ror(e,25))+
                ((e&f)^(~e&g))+round_k[i]+w[i];
            uint32_t u=(PsCart_Ror(a,2)^PsCart_Ror(a,13)^PsCart_Ror(a,22))+
                ((a&b)^(b&c)^(a&c));
            h=g; g=f; f=e; e=d+t; d=c; c=b; b=a; a=t+u;
        }
        digest[0]+=a; digest[1]+=b; digest[2]+=c; digest[3]+=d;
        digest[4]+=e; digest[5]+=f; digest[6]+=g; digest[7]+=h;
    }
}

enum { PS_CART_UNCHANGED, PS_CART_CGP_ENTRY, PS_CART_TGB_ENTRY };
#define PS_CART_TGB_STUB 0x18CU
#define PS_CART_TGB_TARGET 0x1C336CU

static inline int PsCart_ApplyStartupFix(uint8_t *rom, uint32_t len) {
    static const uint32_t cgp[8] = {
        0x4b0d5f95U,0x1fb9b77eU,0x77398ef1U,0xa253df70U,
        0x25bb202bU,0xb54b6cefU,0x98c758a9U,0x8632e7c9U
    };
    uint32_t digest[8];
    if (PS_CART_STARTUP_FIXES && rom && len == 0x1000000U &&
        memcmp(rom+0xAC, "U3IJ", 4)==0 &&
        memcmp(rom+PS_CART_TGB_TARGET, "\xC4\x00\x00\x08", 4)==0) {
        static const uint32_t tgb[][8] = {
            {0xcbb2abdaU,0x79747d95U,0xbc2954d8U,0x86c087b2U,
             0x8fa8fee6U,0x0e103bfcU,0xe75b47a3U,0xe9512466U},
            {0xb49b6262U,0x0ffead06U,0x001bf6caU,0x6c22d66cU,
             0x00d486dfU,0x774a06ffU,0x87203764U,0x7b37178cU}
        };
        PsCart_Hash(rom,len,digest);
        if (memcmp(tgb[0],digest,sizeof digest) && memcmp(tgb[1],digest,sizeof digest))
            return PS_CART_UNCHANGED;
        /* A translated hook enters at C4 even while the sensor owns C4..C9.
         * Use unused aligned padding. Keep the original literal at 174 and
         * the continuation at D0. ARM PC reads as this instruction + 8.
         * LDR r0,[pc,#-32] / SUB lr,pc,#0xC8 / BX r0. */
        memcpy(rom+PS_CART_TGB_STUB,"\x20\x00\x1F\xE5\xC8\xE0\x4F\xE2\x10\xFF\x2F\xE1",12);
        memcpy(rom+PS_CART_TGB_TARGET,"\x8C\x01\x00\x08",4);
        return PS_CART_TGB_ENTRY;
    }
    if (!PS_CART_STARTUP_FIXES || !rom || len != 8716032U ||
        memcmp(rom+0xAC,"A7KJ",4)!=0 || memcmp(rom+0xC0,"\xFE\xD8\x1F\xEA",4)!=0)
        return 0;
    PsCart_Hash(rom,len,digest);
    if (memcmp(cgp,digest,sizeof(cgp))!=0) return 0;
    /* Only this CGP build leaves an instruction in the IWRAM callback slot.
     * Start with MOV r0,#0x12 before the banked-stack setup. DDR only. */
    memcpy(rom+0xC0,"\x12\x00\xA0\xE3",4);
    return PS_CART_CGP_ENTRY;
}
#endif
