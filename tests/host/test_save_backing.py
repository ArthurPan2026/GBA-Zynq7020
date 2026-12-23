"""Exercise the production save owner against an in-memory filesystem and PL."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src/ps/app/src"
PRE = r"""
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>
#include "ps_pl_contract_generated.h"
#include "Save/Inc/ps_app_save_logic.h"
typedef uint8_t u8;
typedef uint32_t u32;
typedef uintptr_t UINTPTR;
typedef int XStatus;
#define XST_SUCCESS 0
#define XST_FAILURE 1
#define XST_INVALID_PARAM 2
#define PS_APP_ROM_PATH_MAX_CHARS 896
#define PS_APP_SAVE_SD_DIR "0:/saves"
#define PS_APP_GBA_SAVE_SRAM_BYTES 65536
#define PS_APP_GBA_SAVE_FLASH_BYTES 131072
#define PS_APP_GBA_SAVE_EEPROM_BYTES 8192
#define PS_APP_GBA_SAVE_EXPAND_STRIDE 4
#define PS_APP_GBA_SAVE_SRAM_WINDOW_BYTES 262144
#define PS_APP_GBA_SAVE_FLASH_WINDOW_BYTES 524288
#define PS_APP_GBA_SAVE_EEPROM_WINDOW_BYTES 32768
#define PS_APP_SAVE_ENABLE_POSTWRITE_CHECKSUM 0
#define PS_APP_MONITOR_INTERVAL_MS 10U
#define PS_APP_SAVE_FLUSH_QUIET_TICKS 10U
#define PS_APP_SAVE_FLUSH_HARD_TICKS 200U
#define PS_APP_SAVE_ACK_TIMEOUT_MS 100U
#define PS_APP_SAVE_SNAPSHOT_TIMEOUT_MS 100U
#define FR_NO_FILE 4
#define PsFatFsStorage_StrError(x) "mock"
#define PsFatFsStorage_EnsureDirectory(p) 0
#define PsLed_SaveBegin() ((void)0)
#define PsLed_SaveEnd(x) ((void)0)
#define Xil_DCacheFlushRange(a,b) ((void)0)
#define PsLog_Event(module,level,...) printf(__VA_ARGS__)
#define PsAppSave_IsPtrInDdr(x) ((x)!=NULL)
static u8 window[524288],s_ps_app_save_snapshot[524288];
#define PS_APP_GBA_SAVE_REGION_BASE_ADDR ((uintptr_t)window)
"""
MOCK = r"""
typedef struct {u32 bytes_loaded,fs_result;} PsFatFsStorageReadResult;
typedef struct {u32 bytes_written,fs_result;} PsFatFsStorageWriteResult;
typedef struct {u32 generation[3], legacy_counters, status;} PsGbaSaveSnapshot;
typedef struct {u8 loaded,is_loading,sig_flash1m,sig_flash,sig_sram,sig_eeprom; char path[896],profile_id[80];} Rom;
typedef struct {u32 *regs; PsAppSaveState *state; Rom *rom;} PsAppSaveContext;
static u32 s_ps_app_save_snapshot_sequence,s_ps_app_save_ack_sequence;
static PsGbaSaveSnapshot hw;
static int race_copy, race_ack, short_write, fail_backup;
static unsigned reads, ack_count, last_ack, writes[3], backups[3];
static u8 files[3][131072], previous[3][131072];
static u32 sizes[3];
static int index_of(const char *p){
    const char *e=strrchr(p,'.');
    assert(e);
    if(!strcmp(e,".fla"))return 1;
    if(!strcmp(e,".sav"))return 0;
    assert(!strcmp(e,".eep")); return 2;
}
static XStatus PsFatFsStorage_ReadFileToMemory(const char *p,UINTPTR ptr,u32 n,PsFatFsStorageReadResult *r){
    int i=index_of(p);
    reads++;
    if(!sizes[i]){r->fs_result=FR_NO_FILE; return 1;}
    assert(sizes[i]<=n);
    memcpy((void*)ptr,files[i],sizes[i]); r->bytes_loaded=sizes[i]; return 0;
}
static XStatus PsFatFsStorage_WriteMemoryToFile(const char *p,UINTPTR ptr,u32 n,PsFatFsStorageWriteResult *r){
    int i=index_of(p);
    assert(n<=sizeof(files[i]));
    if(strstr(p,"/previous/")){
        if(fail_backup)return 1;
        backups[i]++; memcpy(previous[i],(void*)ptr,n);
    }else{
        if(short_write){r->bytes_written=n-1;return 0;}
        writes[i]++; sizes[i]=n; memcpy(files[i],(void*)ptr,n);
    }
    r->bytes_written=n;return 0;
}
static void dirty(int i){hw.generation[i]++;hw.status |= (1u<<i);}
static XStatus PsAppSave_SnapshotWindow(PsAppSaveContext *ctx,UINTPTR p,u32 n,UINTPTR *copy){
    assert(ctx && p+n<=(uintptr_t)(window+sizeof window));
    memcpy(s_ps_app_save_snapshot,(void*)p,n);*copy=(UINTPTR)s_ps_app_save_snapshot;
    if(race_copy)dirty(1);
    return 0;
}
static XStatus PsGbaRegs_ReadSaveSnapshot(u32 *r,u32 seq,u32 t,PsGbaSaveSnapshot *v){
    assert(r && seq && t);*v=hw;return 0;
}
static XStatus PsGbaRegs_AckSaveGeneration(u32 *r,u32 kind,u32 gen,u32 seq,u32 timeout){
    assert(r && kind<=2 && seq && timeout && gen==hw.generation[kind]);
    ack_count++;last_ack=kind;
    if(race_ack)dirty(kind);
    if(gen==hw.generation[kind])hw.status &= ~(1u<<kind);
    return 0;
}
static XStatus PsAppSave_FlushKind(PsAppSaveContext*,PsAppSaveKind,u32);
static u8 PsAppSave_IsKindDirty(const PsGbaSaveSnapshot*,u32);
static u8 PsAppSave_IsKindBusy(const PsGbaSaveSnapshot*,u32);
"""
MAIN = r"""
int main(void){
    u32 regs=0;
    Rom rom={1,0,0,1,0,0,"0:/games/test.gba","test"};
    PsAppSaveState state;
    PsAppSaveContext c={&regs,&state,&rom};
    sizes[0]=65536;sizes[1]=131072;
    memset(files[0],0x1b,sizes[0]);memset(files[1],0x56,sizes[1]);
    assert(!PsAppSave_PrepareForRomImpl(&c,rom.path));
    assert(state.active_kind==2 && window[0]==0x56);
    /* An early wide option store tagged SRAM must never target the sibling. */
    window[4]=0x25; dirty(0);
    assert(PsAppSave_FlushIfDirtyImpl(&c)==XST_SUCCESS);
    assert(last_ack==0 && ack_count==1 && !hw.status && !state.dirty);
    assert(!writes[0] && !backups[0] && files[0][1]==0x1b);
    assert(writes[1]==1 && backups[1]==1 && previous[1][1]==0x56);
    assert(files[1][1]==0x25 && files[1][131071]==0x56 && sizes[1]==131072);
    dirty(1);window[524284]=0x33;assert(!PsAppSave_FlushIfDirtyImpl(&c));
    assert(last_ack==1 && writes[1]==2 && backups[1]==1 && files[1][131071]==0x33);
    /* The reloaded image preserves both the option and the final bank. */
    assert(!PsAppSave_PrepareForRomImpl(&c,rom.path));
    assert(window[4]==0x25 && window[524284]==0x33);
    dirty(0);race_copy=1;
    assert(PsAppSave_FlushTransaction(&c,PS_APP_SAVE_KIND_SRAM,hw.generation[0]));
    assert(writes[1]==2 && !state.protected_mask && ack_count==2);
    race_copy=0;hw.status|=GBA_SAVE_STATUS_BUSY_EEPROM;
    assert(PsAppSave_FlushIfDirtyImpl(&c) && writes[1]==2);
    hw.status&=~GBA_SAVE_STATUS_BUSY_EEPROM;
    assert(!PsAppSave_FlushIfDirtyImpl(&c) && !hw.status && !writes[0]);
    /* A real conflict is deferred. It cannot be acknowledged or overwritten. */
    assert(!PsAppSave_PrepareForRomImpl(&c,rom.path));
    dirty(0);files[1][37]^=8;
    unsigned w=writes[1],a=ack_count;
    for(int i=0;i<10;i++)PsAppSave_ServiceImpl(&c);
    assert(state.retry_wait[1]==200 && state.dirty);
    unsigned io=reads;
    for(int i=0;i<195;i++)PsAppSave_ServiceImpl(&c);
    assert(reads==io && writes[1]==w);
    for(int i=0;i<6;i++)assert(PsAppSave_FlushIfDirtyImpl(&c));
    assert(state.retry_wait[1]==3000 && !state.protected_mask && ack_count==a);
    files[1][37]^=8;fail_backup=1;assert(PsAppSave_FlushIfDirtyImpl(&c));
    fail_backup=0;short_write=1;assert(PsAppSave_FlushIfDirtyImpl(&c));
    assert(!state.protected_mask && ack_count==a && writes[1]==w);
    short_write=0;assert(!PsAppSave_FlushIfDirtyImpl(&c));
    assert(!state.retry_wait[1] && !state.retry_step[1] && !state.dirty);
    /* A channel that changes during the ACK must remain dirty on unload. */
    dirty(0);race_ack=1;assert(PsAppSave_FlushIfDirtyImpl(&c));
    assert(state.dirty);race_ack=0;assert(!PsAppSave_FlushIfDirtyImpl(&c));
    /* Without a loaded image, evidence from PL promotes to Flash only once. */
    memset(sizes,0,sizeof sizes);
    assert(!PsAppSave_PrepareForRomImpl(&c,rom.path));
    dirty(0);assert(!PsAppSave_FlushIfDirtyImpl(&c) && writes[0]==1);
    dirty(1);assert(!PsAppSave_FlushIfDirtyImpl(&c) && state.flash_backing);
    dirty(0);assert(!PsAppSave_FlushIfDirtyImpl(&c) && writes[0]==1 && last_ack==0);
    memset(sizes,0,sizeof sizes);rom.sig_eeprom=1;rom.sig_flash=0;
    sizes[1]=131071;
    assert(PsAppSave_PrepareForRomImpl(&c,rom.path)!=XST_SUCCESS);
    sizes[1]=131072;
    sizes[2]=8192;memset(files[2],0x44,8192);
    assert(!PsAppSave_PrepareForRomImpl(&c,rom.path) && !state.flash_backing);
    dirty(2);window[131072]=0x21;assert(!PsAppSave_FlushIfDirtyImpl(&c));
    assert(last_ack==2 && files[2][0]==0x21 && previous[2][0]==0x44);
    puts("SAVE_BACKING_OK");
    return 0;
}
"""


class SaveBacking(unittest.TestCase):
    def test_shared_window_and_file_ownership(self):
        body = (SRC / "Save/Src/ps_app_save.c").read_text(encoding="utf-8")
        defs = (SRC / "Common/Inc/ps_app_state.h").read_text(encoding="utf-8")
        enum = defs[defs.index("typedef enum {"):defs.index("} PsAppSaveKind;") + len("} PsAppSaveKind;")]
        stop = defs.index("} PsAppSaveState;")
        state = defs[defs.rindex("typedef struct {", 0, stop):stop + len("} PsAppSaveState;")]
        owner = body[body.index("static UINTPTR PsAppSave_BaseAddr"):
                     body.index("static PsAppSaveRequest *PsAppSave_AcquireRequest")]
        with tempfile.TemporaryDirectory() as temp:
            f = Path(temp) / "save.c"
            f.write_text("\n".join([PRE, enum, state, MOCK, owner, MAIN]), encoding="utf-8")
            exe = f.with_suffix(".exe")
            subprocess.run(["gcc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", str(SRC),
                            "-I", str(ROOT / "src/generated/ps"), str(f),
                            str(SRC / "Save/Src/ps_app_save_logic.c"), "-o", str(exe)], check=True)
            result = subprocess.run([str(exe)], cwd=temp, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout[-300:])
            self.assertIn("SAVE_BACKING_OK", result.stdout)
