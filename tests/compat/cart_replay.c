/* Optional host diagnostic. Build against the libmgba 0.9.3 internal ABI.
 * ROM bytes arrive on stdin and are never written to disk. */
#include <mgba/flags.h>
#include <mgba/core/log.h>
#include <mgba/core/core.h>
#include <mgba/gba/core.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/arm/arm.h>
#include <mgba-util/vfs.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ps_cart_compat.h"
#include "ps_cart_detect.h"

static void quiet(struct mLogger *l, int cat, enum mLogLevel level, const char *fmt, va_list args) {
    (void)l; (void)cat; (void)level; (void)fmt; (void)args;
}
static struct mLogger logger = {quiet, NULL};
static uint8_t rom[33554432], ports[6], bios[16384];
static color_t pixels[240*160];
static struct ARMMemory original;
static struct GBA *gba;
static unsigned size, frame, gpio, wait_cycles, overrides, past_end, erases;
static int match;
static const char *stimulus;
static uint32_t mapped(uint32_t a, uint32_t value, unsigned width) {
    if (!match) return value;
    uint32_t p = a & 0x1ffffff;
    /* Data bus only. Leave the EEPROM aperture to the emulator. */
    if (a >= 0x08000000 && a < 0x0d000000 && (p & ~3U) >= ((size+3) & ~3U)) {
        ++past_end;
        uint32_t low = (a >> 1) & 0xfffe;
        uint32_t word = low | ((low+1)<<16);
        unsigned shift = (a & 3)*8;
        return ((word >> shift) | (word << ((32-shift)&31))) &
               (width==4 ? UINT32_MAX : width==2 ? 65535 : 255);
    }
    if (a >= 0x080000c4 && a <= 0x080000c9 &&
        (!gpio || gba->memory.hw.readWrite == GPIO_WRITE_ONLY)) {
        for (unsigned i=0; i<width && p+i<0xca; ++i)
            value = (value & ~(255U<<(8*i))) | ((uint32_t)ports[p+i-0xc4] << (8*i));
    }
    return value;
}
#define LOAD(bits) static uint32_t read##bits(struct ARMCore *cpu, uint32_t a, int *cc) { \
    return mapped(a, original.load##bits(cpu,a,cc), bits/8); \
}
LOAD(8)
LOAD(16)
LOAD(32)

/* libmgba 0.9.3 maps GPIO over the actual ROM buffer. When the game
 * disables reads, restore the underlying bytes for instruction fetch too. */
static void write16(struct ARMCore *cpu, uint32_t a, int16_t v, int *cc) {
    original.store16(cpu,a,v,cc);
    if (a==0x080000c8 && gba->memory.hw.readWrite==GPIO_WRITE_ONLY)
        memcpy((uint8_t *)gba->memory.rom+0xc4,ports,sizeof ports);
}

static void write8(struct ARMCore *cpu, uint32_t a, int8_t v, int *cc) {
    original.store8(cpu,a,v,cc);
    struct GBASavedata *s = &gba->memory.savedata;
    if ((a >> 24) != 14 || !s->timing || !mTimingIsScheduled(s->timing,&s->dust)) return;
    int remaining = mTimingUntil(s->timing,&s->dust);
    if (remaining == 30000) ++erases;
    /* B collapses the CPU-visible busy window. C changes only the first erase. */
    if (wait_cycles == 0 || (wait_cycles > 1 && remaining == 30000 && erases == 1)) {
        unsigned delay = wait_cycles ? wait_cycles : 1;
        if (overrides++ == 0) printf("busy frame=%u old=%d new=%u vector=%08x\n",
                                    frame,remaining,delay,gba->memory.iwram[8191]);
        mTimingDeschedule(s->timing,&s->dust);
        mTimingSchedule(s->timing,&s->dust,delay);
    }
}
static unsigned keys(unsigned t) {
    if (!strcmp(stimulus,"select") && t-162<10) return 4;
    if (!strcmp(stimulus,"reader")) {
        static const unsigned key[][2] = {
            {360,8},{540,8},{720,1},{900,16},{1080,1},{1260,16},
            {1500,16},{1740,32},{1980,16},{2160,128},{2280,1},{2520,16},{2760,16}
        };
        for (size_t i=0;i<sizeof key/sizeof *key;i++) if (t-key[i][0]<10) return key[i][1];
        return 0;
    }
    const unsigned start[]={280,540,965,1460,1980,2470,2900};
    const unsigned a[]={800,1110,1270,1620,1790,2150,2310,2640,2800,3040,3190};
    const unsigned down[]={660,1350,1870,2550,3310};
    for (size_t i=0;i<sizeof start/sizeof *start;i++) if (t-start[i]<10) return 8;
    for (size_t i=0;i<sizeof a/sizeof *a;i++) if (t-a[i]<10) return 1;
    for (size_t i=0;i<sizeof down/sizeof *down;i++) {
        if (t-down[i]<10) return 128;
        if (t-down[i]-60<10) return 64;
    }
    return 0;
}
static int member(const char *codes) {
    for (; *codes; codes+=3) if (!memcmp(rom+0xac,codes,3)) return 1;
    return 0;
}
static void configure(int media) {
    if (media) GBASavedataForceType(&gba->memory.savedata,media);
    gba->memory.hw.devices=0;
    if (gpio) GBAHardwareInitRTC(&gba->memory.hw);
    if (member("U3IU32U33")) GBAHardwareInitLight(&gba->memory.hw);
    if (member("RZW")) GBAHardwareInitGyro(&gba->memory.hw);
    if (member("V49")) GBAHardwareInitRumble(&gba->memory.hw);
    if (member("KHPKYG")) GBAHardwareInitTilt(&gba->memory.hw);
    gba->cpu->memory.load8=read8;
    gba->cpu->memory.load16=read16;
    gba->cpu->memory.load32=read32;
    gba->cpu->memory.store8=write8;
    gba->cpu->memory.store16=write16;
}
static void play(struct mCore *c, unsigned frames) {
    uint32_t last=0,changes=0,diff=0;
    for (frame=0;frame<frames;frame++) {
        c->setKeys(c,keys(frame));
        c->runFrame(c);
        if (frame%30!=29 && frame+1!=frames) continue;
        uint32_t hash=0;
        diff=0;
        for (int j=0;j<240*160;j++) {
            hash=hash*31+(pixels[j]&0xffffff);
            diff+=pixels[j]!=pixels[0];
        }
        changes+=hash!=last;
        last=hash;
        if (frame%300==299 || frame+1==frames)
            printf("sample frame=%u pc=%08x irq=%08x ie=%04x if=%04x ime=%04x disp=%04x diff=%u hash=%08x\n",
                   frame,gba->cpu->gprs[15],gba->memory.iwram[8191],gba->memory.io[256],
                   gba->memory.io[257],gba->memory.io[260],gba->memory.io[0],diff,hash);
    }
    printf("result changes=%u diff=%u hash=%08x erases=%u overrides=%u past_end=%u media=%d\n",
           changes,diff,last,erases,overrides,past_end,gba->memory.savedata.type);
}
int main(int argc,char **argv) {
    if (argc!=7) return 1;
    stimulus=argv[6];
    match=strcmp(argv[1],"generic")!=0;
    unsigned frames=atoi(argv[2]);
    wait_cycles=atoi(argv[3]);
    int media=atoi(argv[4]), restart=atoi(argv[5]);
    size=fread(rom,1,sizeof rom,stdin);
    if (size<0xca || fgetc(stdin)!=EOF || ferror(stdin) || !frames || frames>36000) return 2;
    mLogSetDefaultLogger(&logger);
    int fix=match ? PsCart_ApplyStartupFix(rom,size) : 0;
    gpio=match && (member("BPEAXVAXPRZWBKABR4V492GBU3IU32U33") ||
                   (media==SAVEDATA_FLASH1M && PsCart_HasRtc(rom,size)));
    memcpy(ports,rom+0xc4,sizeof ports);
    struct mCore *c=GBACoreCreate();
    if (!c || !c->init(c)) return 3;
    mCoreInitConfig(c,NULL);
    c->setVideoBuffer(c,pixels,240);
    if (!c->loadROM(c,VFileFromMemory(rom,size))) return 4;
    if (match) {
        FILE *f=fopen("src/rtl/gba-core/rtl/gba_bios.mem","r");
        if (!f) return 5;
        for (unsigned i=0;i<sizeof bios;i+=4) {
            unsigned v;
            if (fscanf(f,"%x",&v)!=1) return 6;
            for (unsigned k=0;k<4;k++) bios[i+k]=v>>(8*k);
        }
        fclose(f);
        if (!c->loadBIOS(c,VFileFromMemory(bios,sizeof bios),0)) return 7;
    }
    c->reset(c);
    gba=c->board;
    original=gba->cpu->memory;
    if (match) configure(media);
    printf("config profile=%s bytes=%u gpio=%u fix=%d devices=%x\n",
           argv[1],size,gpio,fix,gba->memory.hw.devices);
    play(c,frames);
    if (restart) {
        struct GBASavedata *s=&gba->memory.savedata;
        if (s->type!=SAVEDATA_FLASH512 || !s->data) return 8;
        uint8_t saved[65536];
        memcpy(saved,s->data,sizeof saved);
        unsigned used=0;
        for (unsigned i=0;i<sizeof saved;i++) used+=saved[i]!=255;
        if (!used) return 9;
        c->reset(c);
        if (!s->data || memcmp(saved,s->data,sizeof saved)) return 10;
        configure(0);
        printf("restart programmed=%u retained=65536\n",used);
        wait_cycles=1;
        erases=overrides=past_end=0;
        play(c,frames);
    }
    c->deinit(c);
    return 0;
}
