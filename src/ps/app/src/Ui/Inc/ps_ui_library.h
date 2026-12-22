#ifndef PS_UI_LIBRARY_H
#define PS_UI_LIBRARY_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <ctype.h>

/* Only a corroborated trailing dump label is presentation metadata.
 * Never interpret a title, translation credit, revision or ROM header as a path. */
static inline size_t PsUi_TitleBytes(const char *stem, uint32_t bytes) {
    static const char *const sizes[] = {
        "(1Mb)", "(2Mb)", "(4Mb)", "(8Mb)", "(16Mb)", "(32Mb)",
        "(40Mb)", "(64Mb)", "(128Mb)", "(256Mb)"
    };
    static const unsigned megabits[] = {1,2,4,8,16,32,40,64,128,256};
    static const char *const regions[] = {"(US)", "(JP)", "(EU)", "(UE)", "(CN)", "(KR)"};
    static const char *const languages[] = {"(简)", "(繁)", "(日)", "(英)"};
    size_t len = strlen(stem), end = len;
    for (size_t i = 0; i < sizeof sizes / sizeof sizes[0]; ++i) {
        size_t n = strlen(sizes[i]);
        if (bytes == megabits[i] * 131072U && end > n &&
            !memcmp(stem + end - n, sizes[i], n)) {
            end -= n;
            break;
        }
    }
    if (end == len) return len;
    size_t region_end = end;
    for (size_t i = 0; i < sizeof regions / sizeof regions[0]; ++i) {
        size_t n = strlen(regions[i]);
        if (end >= n && !memcmp(stem + end - n, regions[i], n)) {
            end -= n;
            break;
        }
    }
    if (end == region_end) return len;
    for (size_t i = 0; i < sizeof languages / sizeof languages[0]; ++i) {
        size_t n = strlen(languages[i]);
        if (end >= n && !memcmp(stem + end - n, languages[i], n)) {
            end -= n;
            break;
        }
    }
    while (end && stem[end - 1] == ' ') --end;
    return end ? end : len;
}

static inline int PsUi_SameTitle(const char *a, size_t na, const char *b, size_t nb) {
    if (na != nb) return 0;
    for (size_t i = 0; i < na; ++i) {
        if (tolower((unsigned char)a[i]) != tolower((unsigned char)b[i])) return 0;
    }
    return 1;
}

static inline int PsUi_TitleConflict(const char *a, size_t na, const char *b, size_t nb) {
    return PsUi_SameTitle(a, na, b, nb) ||
           PsUi_SameTitle(a, na, b, strlen(b)) ||
           PsUi_SameTitle(a, strlen(a), b, nb);
}

typedef struct {
    int rows, row_height, gap, pad_top;
} PsUiListLayout;

/* Native pixels, including the optical offset of the Fusion Pixel baseline. */
static inline PsUiListLayout PsUi_ListLayout(unsigned height) {
    if (height >= 1080) return (PsUiListLayout){8, 49, 6, 2};
    if (height >= 720) return (PsUiListLayout){7, 38, 4, 3};
    return (PsUiListLayout){6, 28, 5, 2};
}

#endif
