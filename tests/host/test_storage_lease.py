"""Drive the production storage submission and completion race deterministically."""
from pathlib import Path
import subprocess
import tempfile
import unittest

storage=Path(__file__).resolve().parents[2]/"src/ps/app/src/Storage"
source=(storage/"Src/ps_fatfs_storage.c").read_text()
header=(storage/"Inc/ps_fatfs_storage.h").read_text()

class LeaseTest(unittest.TestCase):
    def test_late_completion(self):
        code=r"""
#include <stdint.h>
#include <string.h>
#include <assert.h>
typedef uint32_t u32;
typedef uint8_t u8;
typedef uint64_t u64,XTime;
typedef uintptr_t UINTPTR,INTPTR;
typedef int XStatus,SemaphoreHandle_t,FRESULT;
enum {XST_SUCCESS=0,XST_FAILURE=1,XST_INVALID_PARAM=2,FR_TIMEOUT=15,pdTRUE=1};
#define PS_FATFS_STORAGE_SLOT_COUNT 4
#define PS_APP_ROM_PATH_MAX_CHARS 896
#define PS_FATFS_STORAGE_PATH_COPY_MAX 896
#define PS_APP_GBA_ROM_REGION_MAX_BYTES (32U<<20)
#define PS_FATFS_STORAGE_READ_CHUNK_BYTES 128
#define PS_APP_STORAGE_QUEUE_WAIT_MS 1000
#define PsAppTime_MsToTicksCeil(x) (x)
#define taskENTER_CRITICAL()
#define taskEXIT_CRITICAL()
#define Xil_DCacheFlushRange(a,b)
#define XTime_GetTime(p) (*(p)=0)
"""
        code+=header[header.index("typedef struct {"):header.index("/* Single UI producer")]
        code+=source[source.index("typedef enum {"):source.index("static FATFS")]
        code+=r"""
static u8 large_io[PS_APP_GBA_ROM_REGION_MAX_BYTES];
static int s_ps_fatfs_storage_queue=1,game_epoch=1,media_fault;
static int mode,signals,executions,calls;
static PsFatFsStorageRequest *queued;
static void StorageDispatch(PsFatFsStorageRequest *);
static int xQueueSend(int q,PsFatFsStorageRequest **p,int wait){
    assert(q && wait && !(*p)->callback_ctx && !(*p)->read_callback);
    queued=*p;
    if(mode==1)return 0;
    if(mode!=2) StorageDispatch(queued);
    return 1;
}
static int xSemaphoreTake(int id,int wait){
    assert(id==1);
    if(mode==3 && wait)return 0;
    if(signals){signals--;return 1;}
    return 0;
}
static void xSemaphoreGive(int id){assert(id==1);signals++;}
"""
        code+=source[source.index("/* A queue entry owns"):source.index("static u8 PsFatFsStorage_CaptureListEntry")]
        code+=r"""
static XStatus PsFatFsStorage_Execute(PsFatFsStorageRequest *j){
    executions++;
    memset((void*)j->address,42,j->byte_count);
    j->read_result.bytes_loaded=j->byte_count;
    return j->status=0;
}
static void cb(const u8 *p,u32 off,u32 n,u32 total,void *arg){
    assert(p==(u8*)arg+off && n<=128 && total==260 && *p==42);
    calls++;
}
int main(void){
    assert(reserve_recovery() && !reserve_recovery());
    end_recovery();
    u8 dst[260]={0};
    PsFatFsStorageRequest r={.op=PS_FATFS_STORAGE_OP_READ_EX,.completed=1,.epoch=1,
       .address=(UINTPTR)dst,.byte_count=260,.read_callback=cb,.callback_ctx=dst};
    mode=1;assert(PsFatFsStorage_Submit(&r) && !leases[0].busy);
    mode=2;assert(PsFatFsStorage_Submit(&r) && media_fault && leases[0].busy);
    PsFatFsStorageRequest *late=queued;
    assert(late->address!=(UINTPTR)dst && !*dst && !calls);
    mode=3;assert(!PsFatFsStorage_Submit(&r) && calls==3 && *dst==42 && !signals);
    *dst=11;
    StorageDispatch(late);
    assert(!leases[0].busy && executions==1 && !signals && *dst==11);
    mode=0;assert(!PsFatFsStorage_Submit(&r) && calls==6 && !signals);
    return 0;
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            exe=Path(tmp)/"lease"
            subprocess.run(["gcc","-std=c11","-Wall","-Werror","-x","c","-","-o",exe],
                           input=code,text=True,check=True)
            subprocess.run([exe],check=True,timeout=5)
