#ifndef PS_LIBRARY_META_H
#define PS_LIBRARY_META_H
#include <stdint.h>
#include <string.h>
#include <ctype.h>
#define LIB_STAR 1u
#define LIB_RECENT 2u

static inline int LibContains(const char *name,const char *text) {
    if (!*text) return 1;
    for (;*name;name++) {
        unsigned i=0;
        while (text[i] && tolower((unsigned char)text[i])==tolower((unsigned char)name[i])) ++i;
        if (!text[i]) return 1;
    }
    return 0;
}

static inline uint32_t LibPathHash(const char *name) {
    uint32_t h=2166136261u;
    for (;*name;name++) h=(h^(unsigned char)*name)*16777619u;
    return h;
}

/* The UI reads names after the walk has published. Strings remain valid
 * until the next scan. Favorites and history never select a save profile. */
void PsLibrary_MetaLoad(void);
void PsLibrary_MetaService(void);
const char *PsLibrary_Alias(const char *path);
int PsLibrary_Mark(const char *path,unsigned kind);
unsigned PsLibrary_Rank(const char *path,unsigned kind);
#endif
