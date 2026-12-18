"""Exercise the production save path, expander and first-write gate with fake FatFs."""
import pathlib
import subprocess
import tempfile
import unittest

SRC = pathlib.Path(__file__).resolve().parents[2]/"src/ps/app/src/Save/Src/ps_app_save.c"
STUBS = r"""
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint8_t u8;
typedef uint32_t u32;
typedef uintptr_t UINTPTR;
typedef int XStatus;
#define XST_SUCCESS 0
#define XST_FAILURE 1
#define XST_INVALID_PARAM 2
#define FR_NO_FILE 4
#define PS_APP_ROM_PATH_MAX_CHARS 896
#define PS_APP_SAVE_SD_DIR "0:/saves"
#define PS_APP_GBA_SAVE_SRAM_BYTES 65536
#define PS_APP_GBA_SAVE_FLASH_BYTES 131072
#define PS_APP_GBA_SAVE_EEPROM_BYTES 8192
#define PS_APP_GBA_SAVE_EXPAND_STRIDE 4
#define PS_APP_GBA_SAVE_SRAM_WINDOW_BYTES 262144
#define PS_APP_GBA_SAVE_FLASH_WINDOW_BYTES 524288
#define PS_APP_GBA_SAVE_EEPROM_WINDOW_BYTES 32768
static u8 window[524288],s_ps_app_save_snapshot[524288];
#define PS_APP_GBA_SAVE_REGION_BASE_ADDR ((uintptr_t)window)
typedef enum {PS_APP_SAVE_KIND_NONE,PS_APP_SAVE_KIND_SRAM,PS_APP_SAVE_KIND_FLASH,
              PS_APP_SAVE_KIND_EEPROM} PsAppSaveKind;
typedef struct {u32 bytes_loaded,fs_result;} PsFatFsStorageReadResult;
typedef struct {u32 bytes_written;} PsFatFsStorageWriteResult;
typedef struct {u8 loaded_from_sd,active_kind,protected_mask,flash_backing;u32 last_bytes,last_checksum;char path[896];} State;
typedef struct {u8 sig_flash1m,sig_sram,sig_eeprom,sig_flash;char path[896];} Rom;
typedef struct {State *state;Rom *rom;} PsAppSaveContext;
#define PsLog_Printf printf
#define PsLog_Event(module, level, ...) printf(__VA_ARGS__)
#define Xil_DCacheFlushRange(a,b) ((void)0)
#define PsFatFsStorage_StrError(e) "mock"
#define PsFatFsStorage_EnsureDirectory(path) 0
static int mode,backups,fail_write;
static int PsFatFsStorage_ReadFileToMemory(const char* p,UINTPTR dst,u32 cap,PsFatFsStorageReadResult* r){
    const char *ext=strrchr(p,'.');
    if(mode==1 && !strcmp(ext,".fla")){r->fs_result=2;return 1;}
    if(mode==3 || ((mode==4)?strcmp(ext,".sav"):strcmp(ext,".fla"))){
        if(mode==0 && !strcmp(ext,".eep")){memset((void*)dst,0x77,8192);r->bytes_loaded=8192;return 0;}
        r->fs_result=FR_NO_FILE;return 1;
    }
    assert(cap>=131072);
    r->bytes_loaded=(mode==2)?32768:131072;
    memset((void*)dst,mode==5?0xa3:0x55,r->bytes_loaded);
    return 0;
}
static int PsFatFsStorage_WriteMemoryToFile(const char* p,UINTPTR src,u32 n,PsFatFsStorageWriteResult* out){
    assert(!strcmp(p,"0:/saves/previous/精灵宝可梦-白金光.fla"));
    assert(n==131072 && ((u8*)src)[32768]==0x55);
    if(fail_write)return 1;
    ++backups;out->bytes_written=n;return 0;
}
"""
MAIN = r"""
int main(void){
    Rom rom={1,0,0,0,"0:/games/精灵宝可梦-白金光.gba"};
    State state;
    PsAppSaveContext ctx={&state,&rom};
    const char *p="0:/saves/精灵宝可梦-白金光.fla";
    char second[896];
    PsAppSave_BuildPath("0:/games/精灵宝可梦 绿宝石_中文典藏版_漫游&TGB联合汉化.gba",
                         PS_APP_SAVE_KIND_FLASH,second,sizeof second);
    assert(!strcmp(second,"0:/saves/精灵宝可梦 绿宝石_中文典藏版_漫游&TGB联合汉化.fla"));
    assert(!PsAppSave_PrepareForRomImpl(&ctx,rom.path));
    assert(!strcmp(p,state.path) && state.loaded_from_sd);
    for(unsigned i=0;i<sizeof window;i++)assert(window[i]==0x55);
    mode=5;assert(PsAppSave_ProtectFirstWrite(&ctx,p,1));
    mode=0;fail_write=1;assert(PsAppSave_ProtectFirstWrite(&ctx,p,1));
    fail_write=0;assert(!PsAppSave_ProtectFirstWrite(&ctx,p,1));
    assert(state.flash_backing && !state.protected_mask);
    state.protected_mask |= 2; /* Simulate a full file commit. */
    assert(!PsAppSave_ProtectFirstWrite(&ctx,p,1) && backups==1);
    mode=1;assert(PsAppSave_PrepareForRomImpl(&ctx,rom.path));
    mode=2;assert(PsAppSave_PrepareForRomImpl(&ctx,rom.path));
    mode=3;assert(!PsAppSave_PrepareForRomImpl(&ctx,rom.path) && !state.loaded_from_sd);
    mode=0;assert(PsAppSave_ProtectFirstWrite(&ctx,p,1));
    mode=4;assert(!PsAppSave_PrepareForRomImpl(&ctx,rom.path));
    assert(state.last_bytes==131072 && state.active_kind==PS_APP_SAVE_KIND_FLASH);
    mode=0;rom.sig_flash1m=0;rom.sig_eeprom=1;
    assert(!PsAppSave_PrepareForRomImpl(&ctx,rom.path));
    assert(state.active_kind==PS_APP_SAVE_KIND_EEPROM && window[131072]==0x77);
    return 0;
}
"""

class Preload(unittest.TestCase):
    def test_save_preload(self):
        source = SRC.read_text(encoding="utf-8")
        a = source.index("static UINTPTR PsAppSave_BaseAddr")
        b = source.index("static u32 PsAppSave_KindIndex", a)
        c = source.index("static void PsAppSave_ResetImpl", b)
        e = source.index("static void PsAppSave_ServiceImpl", c)
        with tempfile.TemporaryDirectory() as tmp:
            f = pathlib.Path(tmp)/"preload.c"
            f.write_text(STUBS+source[a:b]+source[c:e]+MAIN, encoding="utf-8")
            exe = f.with_suffix(".exe")
            subprocess.run(["gcc", "-std=c11", "-Wall", "-Werror", str(f), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True, stdout=subprocess.PIPE)
