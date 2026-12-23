"""Compile the production PS slot routines with separate cache and DDR images."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
SRC = ROOT / "src/ps/app/src"
PRELUDE = r"""
#include <stdint.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "App/Inc/ps_state_image.h"
typedef uint32_t u32;
typedef uintptr_t INTPTR;
typedef uintptr_t UINTPTR;
typedef int XStatus;
enum {XST_SUCCESS, XST_FAILURE, XST_INVALID_PARAM};
enum {GBA_FEATURE_ACTION_SAVE_TRIG=1, GBA_FEATURE_ACTION_LOAD_TRIG=2,
      GBA_FEATURE_STATUS_LOAD_DONE_LATCHED=2};
typedef struct {u32 rom_crc32, state_io_fault, rewind_active;} Feature;
typedef struct {u32 size_bytes, loaded; const char *profile_id;} Rom;
#include "App/Inc/ps_play_control.h"
#define PROFILE "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-00002000-P1"
#define PS_SAVE_COPY_FAILED 0x5043
#define PsMedia_Fault() 0
#define PsMedia_Epoch() 12
static int protected_status __attribute__((unused));
#define PsAppSave_ProtectBeforeRestore(x) protected_status
typedef struct {PlayControl play;} Input;
typedef struct {u32 *regs; Feature *feature; Rom *rom; Input *input_ctx;} PsAppRuntimeContext;
typedef struct {u32 bytes_written;} PsFatFsStorageWriteResult;
typedef struct {u32 bytes_loaded;} PsFatFsStorageReadResult;
#define PS_APP_GBA_SAVESTATE_SLOT_BYTES PS_PL_DDR_SLOT_SIZE
#define PsLog_Event(...) ((void)0)
enum {OK, FAST, TORN, MEMORY_ERROR, NO_HEADER, FAILED_POISON, STUCK_LOAD, NO_LOAD, SHORT_IO};
static u32 cache[PS_PL_DDR_SLOT_SIZE/4], ddr[PS_PL_DDR_SLOT_SIZE/4];
static unsigned mode, step, ticks, trig, writes, sampled, done, saw_payload;
static INTPTR PsAppRuntimeFeature_SlotAddr(u32 slot) {assert(slot==2);return (INTPTR)cache;}
static void Xil_DCacheFlushRange(INTPTR addr, u32 n) {
    assert(addr==(INTPTR)cache);
    if (mode!=FAILED_POISON) memcpy(ddr,cache,n);
}
static void Xil_DCacheInvalidateRange(INTPTR addr, u32 n) {
    assert(addr==(INTPTR)cache);
    assert(n==32 || n==sizeof cache);
    memcpy(cache,ddr,n);
}
static u32 PsGbaRegs_Read(u32 *r,u32 offset) {
    (void)r;
    return (trig && mode==MEMORY_ERROR && offset==GBA_REG_MEM_STATUS) ? GBA_MEM_STATUS_FAULTED : 0;
}
static void PsGbaRegs_SetSavestateSlot(u32 *r,u32 slot){(void)r;assert(slot==2);}
static u32 PsGbaRegs_ReadFeatureStatus(u32 *r){(void)r;return sampled | done;}
static void PsGbaRegs_ClearFeatureStatus(u32 *r,u32 m){(void)r;assert(m==1);if(mode!=STUCK_LOAD)done=0;}
static void complete(void) {
    ddr[2]=0x08000100;
    ddr[PS_STATE_WORDS-1]=0x12345678;
    saw_payload=1;
    if (mode!=NO_HEADER) ddr[1]=(mode==TORN)?7:PS_STATE_WORDS;
}
static void PsGbaRegs_TriggerFeatureAction(u32 *r,u32 m) {
    (void)r; ++trig;
    if (m==1) {
        assert(ddr[1]==0);
        if (mode==FAST) complete();
    } else {
        assert(!done && PsState_Valid(ddr,PS_STATE_FILE_BYTES,0x1234,8192,PROFILE));
        if (mode!=NO_LOAD)done=2;
    }
}
static u32 PsAppRuntimeFeature_NowMs(void){return ticks;}
static void PsAppRuntimeFeature_DelayMs(u32 ms){
    ticks+=ms; ++step;
    if (step==3)complete();
}
static XStatus PsFatFsStorage_WriteMemoryToFile(const char *p,INTPTR a,u32 bytes,
                                                 PsFatFsStorageWriteResult *out) {
    (void)p;
    assert(a==(INTPTR)cache && saw_payload && bytes==PS_STATE_FILE_BYTES);
    assert(ddr[2]==0x08000100 && ddr[PS_STATE_WORDS-1]==0x12345678);
    assert(PsState_Valid(ddr,bytes,0x1234,8192,PROFILE));
    assert(!memcmp(ddr,cache,bytes));
    ++writes;
    out->bytes_written=bytes-(mode==SHORT_IO);return XST_SUCCESS;
}
static XStatus PsFatFsStorage_ReadFileToMemory(const char *p,INTPTR a,u32 bytes,
                                                PsFatFsStorageReadResult *out) {
    (void)p;
    assert(a==(INTPTR)cache && bytes==sizeof cache);
    out->bytes_loaded=PS_STATE_FILE_BYTES-(mode==SHORT_IO);return XST_SUCCESS;
}
"""
DRIVER = r"""
int main(void) {
    u32 regs=0;
    Feature f={0x1234,0,0};
    Rom rom={8192,1,PROFILE};
    PsAppRuntimeContext c={&regs,&f,&rom,NULL};
    for (mode=0;mode<=SHORT_IO;mode++) {
        f.state_io_fault=0;
        step=trig=writes=saw_payload=0;
        ticks=UINT32_MAX-1;
        sampled=(mode==OK); /* stuck high or missed entirely */
        ddr[1]=cache[1]=PS_STATE_WORDS; /* valid but stale */
        int rc=PsAppRuntimeFeature_SaveSlotToPath(&c,2,"test");
        assert((rc==XST_SUCCESS)==(mode==OK || mode==FAST || mode==STUCK_LOAD || mode==NO_LOAD));
        assert(writes==(rc==XST_SUCCESS || mode==SHORT_IO));
        if (mode==FAILED_POISON)assert(!trig);
        if (mode==TORN || mode==MEMORY_ERROR || mode==NO_HEADER) {
            assert(f.state_io_fault);
            complete();
            assert(PsAppRuntimeFeature_SaveSlotToPath(&c,2,"test")==XST_FAILURE);
            assert(trig==1 && !writes);
        }
    }
    for (mode=0;mode<=SHORT_IO;mode++) {
        trig=step=0; done=2; f.state_io_fault=0;
        cache[1]=PS_STATE_WORDS;
        assert(PsState_Seal(cache,0x1234,8192,PROFILE));
        if(mode==TORN)cache[88]^=1U;
        int rc=PsAppRuntimeFeature_LoadSlotFromPath(&c,2,"test");
        if(mode==STUCK_LOAD || mode==TORN || mode==SHORT_IO)assert(!trig && rc==XST_FAILURE);
        else if(mode==NO_LOAD || mode==MEMORY_ERROR)assert(f.state_io_fault && rc==XST_FAILURE);
        else assert(trig==1 && rc==XST_SUCCESS && !done);
    }
    mode=OK; f.state_io_fault=0; trig=0;
    Input input={0}; c.input_ctx=&input;
    protected_status=PS_SAVE_COPY_FAILED;
    assert(PsAppRuntimeFeature_LoadSlotFromPath(&c,2,"test")==XST_FAILURE && !trig);
    assert(input.play.reasons==PLAY_COPY && input.play.copy_epoch==12);
    protected_status=XST_FAILURE;
    assert(PsAppRuntimeFeature_ApplySlot(&c,2,1)==XST_FAILURE && !trig);
    f.rewind_active=1; trig=0;
    assert(PsAppRuntimeFeature_SaveSlotToPath(&c,2,"test")==XST_FAILURE && !trig);
    puts("STATE_COMMIT_PASS");
}
"""


class StateCommit(unittest.TestCase):
    def test_checkpoint_index(self) -> None:
        source = (SRC / "App/Src/ps_app_runtime_feature.c").read_text(encoding="utf-8")
        end = source.index("} PsAppCheckpointMeta;")
        layout = source[source.rindex("typedef struct {", 0, end):source.index("\n", end)]
        magic = next(line for line in source.splitlines() if line.startswith("#define PS_APP_FEATURE_CKPT_MAGIC"))
        body = source[source.index("static XStatus PsAppRuntimeFeature_SaveCheckpointMeta("):
                      source.index("static void ExitPath(")]
        prelude = PRELUDE.split("enum {OK, FAST")[0].replace(
            "state_io_fault, rewind_active;", "state_io_fault, rewind_active, checkpoint_head, checkpoint_count;")
        stubs = r"""
#define PS_APP_REWIND_CKPT_COUNT 120U
#define PS_APP_FEATURE_REWIND_SLOT 7U
#define PS_APP_ROM_PATH_MAX_CHARS 80U
static u32 index_len, attempts, last_slot, good_slot=999U, bad_write, bad_data;
static PsAppCheckpointMeta disk;
static void PsAppRuntimeFeature_BuildCheckpointMetaPath(const PsAppRuntimeContext *ctx, char *path, u32 size) {
    assert(ctx && size>5); strcpy(path,"meta");
}
static void PsAppRuntimeFeature_BuildCheckpointPath(const PsAppRuntimeContext *ctx, u32 idx, char *path, u32 size) {
    assert(ctx && size>5 && idx<120); last_slot=idx; strcpy(path,"slot");
}
static int PsFatFsStorage_WriteMemoryToFile(const char *path, UINTPTR addr, u32 size, PsFatFsStorageWriteResult *out) {
    assert(!strcmp(path,"meta") && size==32);
    out->bytes_written=size-(bad_write==1);
    if (bad_write==0) {memcpy(&disk,(void *)addr,size);index_len=size;}
    return bad_write==2?XST_FAILURE:XST_SUCCESS;
}
static int PsFatFsStorage_ReadFileToMemory(const char *path, UINTPTR addr, u32 size, PsFatFsStorageReadResult *out) {
    assert(!strcmp(path,"meta") && size==32);
    memcpy((void *)addr,&disk,index_len); out->bytes_loaded=index_len; return XST_SUCCESS;
}
static int PsAppRuntimeFeature_SaveSlotToPath(PsAppRuntimeContext *ctx, u32 idx, const char *path) {
    assert(ctx && idx==7 && !strcmp(path,"slot")); return bad_data ? XST_FAILURE : XST_SUCCESS;
}
static int PsAppRuntimeFeature_StageSlot(PsAppRuntimeContext *ctx, u32 idx, const char *path) {
    assert(ctx && idx==7 && !strcmp(path,"slot")); ++attempts; return last_slot==good_slot?XST_SUCCESS:XST_FAILURE;
}
"""
        driver = r"""
int main(void) {
    char candidate[80];
    u32 regs=0;
    Feature f={.rom_crc32=0x1234,.checkpoint_head=58,.checkpoint_count=6};
    Rom rom={8192,1,PROFILE};
    PsAppRuntimeContext c={&regs,&f,&rom,NULL};
    index_len=8; /* a legacy index must not send us probing 120 old files */
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE);
    assert(!attempts && !f.checkpoint_head && !f.checkpoint_count);
    for (bad_write=1;bad_write<=2;++bad_write) {
        assert(PsAppRuntimeFeature_SaveOneCheckpoint(&c)==XST_FAILURE);
        assert(!f.checkpoint_head && !f.checkpoint_count);
    }
    bad_write=0;bad_data=1;
    assert(PsAppRuntimeFeature_SaveOneCheckpoint(&c)==XST_FAILURE && index_len==8);
    bad_data=0;
    assert(PsAppRuntimeFeature_SaveOneCheckpoint(&c)==XST_SUCCESS);
    assert(last_slot==0 && f.checkpoint_head==1 && f.checkpoint_count==1);
    assert(PsAppRuntimeFeature_SaveOneCheckpoint(&c)==XST_SUCCESS);
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE && attempts==2);
    good_slot=0; attempts=0;
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_SUCCESS && attempts==2);
    PsAppCheckpointMeta valid=disk;
    for (unsigned i=0;i<32U;++i) {
        ((unsigned char *)&disk)[i]^=1U;attempts=0;
        assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE);
        assert(!attempts && !f.checkpoint_head && !f.checkpoint_count);
        disk=valid;
    }
    disk.build^=1U;disk.crc=PsState_Crc32(&disk,28);
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE && !attempts);
    disk=valid; ++f.rom_crc32;
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE && !attempts);
    --f.rom_crc32; ++rom.size_bytes;
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE && !attempts);
    --rom.size_bytes;disk.count=1;disk.crc=PsState_Crc32(&disk,28);
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_FAILURE && !attempts);
    disk=valid;
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_SUCCESS);
    for (unsigned i=2;i<121;++i) {
        assert(PsAppRuntimeFeature_SaveOneCheckpoint(&c)==XST_SUCCESS);
        assert(last_slot==i%120);
    }
    assert(f.checkpoint_head==1 && f.checkpoint_count==120);
    good_slot=119;attempts=0;
    assert(PsAppRuntimeFeature_StageLatestCheckpoint(&c,candidate)==XST_SUCCESS && attempts==2);
    puts("CHECKPOINT_INDEX_PASS");
}
"""
        with tempfile.TemporaryDirectory() as temp:
            f = Path(temp) / "index.c"
            f.write_text("\n".join((prelude, layout, magic, stubs, body, driver)), encoding="utf-8")
            binary = f.with_suffix("")
            subprocess.run(["gcc", "-std=c11", "-Werror", "-Wall", "-Wextra", "-O2",
                            "-I", str(SRC), "-I", str(ROOT / "src/generated/ps"),
                            str(f), "-o", str(binary)], check=True)
            result = subprocess.run([str(binary)], text=True, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("CHECKPOINT_INDEX_PASS", result.stdout)

    def test_slot_transactions(self) -> None:
        source = (SRC / "App/Src/ps_app_runtime_feature.c").read_text(encoding="utf-8")
        body = source[source.index("static XStatus PsAppRuntimeFeature_WaitLoadDone("):
                      source.index("XStatus PsAppRuntimeFeature_RunStateCommand(")]
        with tempfile.TemporaryDirectory() as temp:
            f = Path(temp) / "commit.c"
            f.write_text(PRELUDE + body + DRIVER, encoding="utf-8")
            binary = f.with_suffix("")
            subprocess.run(["gcc", "-std=c11", "-Werror", "-Wall", "-Wextra", "-O2",
                            "-I", str(SRC), "-I", str(ROOT / "src/generated/ps"),
                            str(f), "-o", str(binary)], check=True)
            result = subprocess.run([str(binary)], text=True, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("STATE_COMMIT_PASS", result.stdout)
