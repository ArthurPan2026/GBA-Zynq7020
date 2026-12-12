#include <assert.h>
#include "Gba/Inc/ps_gba_regs.h"

#ifdef __CPROVER
extern u32 nondet_uint(void);
#endif

int main(void) {
    const u32 samples[] = {0, 8181, 16383, 16384, 20000, 32768, 50000, 100000, 1000000};
    for (unsigned i = 0; i < sizeof samples / sizeof *samples; i++) {
        u32 start = 0xffffffffU;
        u32 end = start + samples[i];
        assert(end - start == samples[i]);
        assert(PsGbaPerf_WithinLimit(end - start, 100000000) == (samples[i] < 60000));
    }
    assert(!PsGbaPerf_WithinLimit(0, 0));
    assert(PsGbaPerf_WithinLimit(59999, 100000000));
    assert(!PsGbaPerf_WithinLimit(60000, 100000000));
    assert(!PsGbaPerf_WithinLimit(60001, 100000000));
#ifdef __CPROVER
    u32 target = nondet_uint(), lost = nondet_uint(), base = nondet_uint();
    assert(PsGbaPerf_WithinLimit(base + lost - base, target) ==
           ((unsigned long long)lost * 5000ULL < (unsigned long long)target * 3ULL));
#endif
    return 0;
}
