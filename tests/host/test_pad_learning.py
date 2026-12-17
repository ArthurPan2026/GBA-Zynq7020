"""Replay the actual mapping state machine with a fake block store."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src/ps/app/src"
PROGRAM = r"""
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "Gamepad/pad_profile.h"
#include "Gamepad/pad_service.h"
#include "Gamepad/pad_hid.h"
#include "Input/Inc/ps_xinput_xbox360.h"
#include "xstatus.h"
typedef struct {u32 bytes_loaded;} PsFatFsStorageReadResult;
typedef struct {u32 bytes_written;} PsFatFsStorageWriteResult;
static unsigned char slots[5][16386];
static size_t length[5];
static int slot(const char *path) {
    if(strstr(path,"/export/")) return strstr(path,"_diag")?4:3;
    return strstr(path,"_1.toml") ? 1 : strstr(path,"_0.toml") ? 0:2;
}
static int PsFatFsStorage_EnsureDirectory(const char *d) {return XST_SUCCESS;}
static int PsFatFsStorage_ReadFileToMemory(const char *path,UINTPTR addr,u32 cap,PsFatFsStorageReadResult *r) {
    int n=slot(path);
    if(!length[n] || cap<length[n]) return XST_FAILURE;
    memcpy((void*)addr,slots[n],length[n]);
    r->bytes_loaded=length[n];
    return XST_SUCCESS;
}
static int PsFatFsStorage_WriteMemoryToFile(const char *path,UINTPTR addr,u32 size,PsFatFsStorageWriteResult *r) {
    int n=slot(path);
    assert(n!=2 && size<sizeof slots[n]-1);
    slots[n][size]=0;
    memcpy(slots[n],(void*)addr,size);
    r->bytes_written=length[n]=size;
    return XST_SUCCESS;
}
#include "profile.inc"
static PadJob result;
static int pending;
int PadStorage_Post(const PadJob *j) {
    assert(!pending);
    result=*j;process(&result);pending=1;
    return 1;
}
void PadStorage_Start(void) {}
int PadStorage_Result(PadJob *j) {
    if(!pending) return 0;
    *j=result;pending=0;return 1;
}

static PsAppInputUsbDeviceInfo device={
    .vendor_id=0xabcd,.product_id=0x0123,.interface_number=2,.interface_class=3,
    .ep_in_addr=0x83,.ep_in_mps=8,.device_generation=1
};
static PadView view(void) {
    PadView v;PadService_Get(&v);return v;
}
static void sync_profile(void) {PadService_Poll();PadService_Poll();}
static const uint8_t desc[]={
    5,1,9,5,0xa1,1, 5,9,0x19,1,0x29,16,0x15,0,0x25,1,0x75,1,0x95,16,0x81,2,
    5,1,9,0x30,9,0x31,0x15,0,0x26,255,0,0x75,8,0x95,2,0x81,2,0xc0
};
static PsAppInputPadState axes(uint8_t x,uint8_t y) {
    uint8_t bytes[]={0,0,x,y};
    PsAppInputPadState p;
    assert(PadService_Decode(&device,bytes,4,&p)==1);
    PadService_Report(bytes,4,1);
    PadService_Apply(&p);
    return p;
}
static unsigned send(unsigned keys) {
    uint8_t bytes[]={(uint8_t)keys,(uint8_t)(keys>>8),128,128};
    PsAppInputPadState pad;
    assert(PadService_Decode(&device,bytes,4,&pad)==1);
    PadService_Apply(&pad);
    return pad.buttons;
}
int main(void) {
    device.ep_in_mps=2;
    assert(!PadService_Probe(&device,desc,sizeof desc));
    device.ep_in_mps=8;
    assert(PadService_Probe(&device,desc,sizeof desc));
    PsAppInputUsbDeviceInfo old=device;
    assert(PadService_Probe(&device,desc,sizeof desc));
    assert(!PadService_Attach(&old,"test",0));
    assert(PadService_Attach(&device,"test",0));sync_profile();
    assert(view().needs_setup && !view().saved && view().layout==0);
    send(0);
    assert(PadService_Command(PAD_LEARN,0));
    assert(!PadService_Command(PAD_CONFIRM,0));
    send(3);send(0);assert(!view().step);
    for(int i=0;i<10;i++) {
        assert(send(1u<<i)==0 && send(1u<<i)==0);
        assert(view().step==i+1);send(0);
        if(i==1){send(1);send(0);assert(view().step==2);}
    }
    assert(!send(256));send(0);sync_profile();
    assert(view().saved && !view().dirty && view().layout==2);
    unsigned expected[]={1,2,4,8,4096,8192,256,512,16,32};
    for(int i=0;i<10;i++) {assert(send(1u<<i)==expected[i]);assert(!send(0));}
    assert(PadService_Command(PAD_DEADZONE,15));sync_profile();
    assert(length[0] && length[1]);
    PadService_Detach();device.device_generation++;
    assert(PadService_Attach(&device,"test",0));sync_profile();
    assert(view().deadzone==15 && view().saved && send(16)==4096);
    PadService_Detach();device.device_generation++;
    slots[0][12]^=1;
    assert(PadService_Attach(&device,"test",0));sync_profile();
    assert(view().deadzone==37 && view().has_custom && send(32)==8192);
    assert(PadService_Command(PAD_LEARN,0));
    send(0);send(8);send(0);
    assert(PadService_Command(PAD_CANCEL,0));send(0);
    assert(send(32)==8192);
    assert(!PadService_Command(PAD_DEADZONE,-2) && !PadService_Command(PAD_LAYOUT,5));
    length[0]=length[1]=0;
    length[2]=snprintf((char*)slots[2],512,"%s = [1,27,1,0,0,0,0,0,0,0,0,0,0,0,0]\n",result.id);
    PadService_Detach();device.device_generation++;
    assert(PadService_Attach(&device,"test",0));sync_profile();
    assert(view().layout==1 && view().deadzone==27 && !view().needs_setup);
    assert(view().source==2);
    axes(250,120);
    assert(!PadService_Command(PAD_CENTER,0));
    axes(138,120);
    assert(PadService_Command(PAD_CENTER,0));
    assert(!PadService_Command(PAD_RANGE_SAVE,0));
    assert(axes(20,25).lx==0 && axes(233,240).ly==0);
    assert(view().range_mask==15 && !PadService_Command(PAD_RANGE_SAVE,0));
    axes(138,120);
    assert(PadService_Command(PAD_RANGE_SAVE,0));
    assert(!PadService_Command(PAD_EXPORT_PROFILE,0));
    sync_profile();
    assert(view().calibrated && view().saved && view().source==1);
    assert(PadService_Detach());
    device.device_generation++;
    assert(PadService_Attach(&device,"test",0));sync_profile();
    assert(view().calibrated && axes(138,120).lx==0);
    assert(axes(20,25).lx==-32768 && axes(233,240).ly== -32767);
    assert(PadService_Command(PAD_EXPORT_PROFILE,0));sync_profile();
    assert(view().export_state==2 && !strcmp((char*)slots[2],(char*)slots[3]));
    for(int i=0;i<12;i++) axes(100+i,120);
    assert(PadService_Command(PAD_EXPORT_DIAG,0));
    assert(!PadService_Command(PAD_EXPORT_DIAG,0));
    sync_profile();
    assert(view().export_state==2 && strstr((char*)slots[4],"descriptor = \"05010905"));
    assert(strstr((char*)slots[4],"samples = [\"00006878\""));
    assert(PadService_Command(PAD_CENTER,0));
    assert(PadService_Command(PAD_CAL_CANCEL,0) && view().calibrated);
    assert(PadService_Command(PAD_CLEAR_CAL,0));sync_profile();
    assert(!view().calibrated);
    PadService_Detach();
    length[0]=length[1]=length[2]=0;
    device=(PsAppInputUsbDeviceInfo){.vendor_id=0x2dc8,.product_id=0x310b,.device_version=0x114,.device_generation=7};
    assert(PadService_Attach(&device,"test",1));sync_profile();
    assert(view().source==3 && view().layout==1 && !view().saved);
    length[2]=snprintf((char*)slots[2],512,"%s = [0,10,0,0,0,0,0,0,0,0,0,0,0,0,0]\n%s = []\n",result.id,result.id);
    PadService_Detach();
    assert(PadService_Attach(&device,"test",1));sync_profile();
    assert(view().source==3 && view().layout==1);
    puts("PAD_CATALOG_PASS precedence, duplicate rejection, center/range, restore, snapshot, export");
    PadProfile p={0};
    assert(!row("x = [1,42949672960,0]","x",&p));
    assert(!row("x = [2,37,1,0,1,1,1,3,4,5,6,7,8,9,10]","x",&p));
    puts("PAD_LEARN_PASS identity, 10 actions, duplicate, cancel, save, restore, damaged slot, database");
}
"""


class Learning(unittest.TestCase):
    def test_end_to_end(self):
        with tempfile.TemporaryDirectory() as work:
            tmp = Path(work)
            src = (SRC / "Gamepad/pad_profile.c").read_text()
            parts = src[:src.index("#ifndef PAD_HOST_TEST")] + src[src.index("#define PAD_DIR"):src.index("/* A single worker")]
            parts = parts.replace("static QueueHandle_t jobs,results;", "")
            (tmp / "profile.inc").write_text(parts)
            code = tmp / "mapping.c"
            code.write_text(PROGRAM)
            exe = tmp / "mapping"
            subprocess.run(["gcc", "-std=c11", "-fsanitize=address,undefined", "-no-pie", "-DPAD_HOST_TEST",
                            "-I", ROOT/"tests/host/ps/stubs", "-I", SRC, code,
                            *(SRC/"Gamepad"/n for n in ("pad_service.c","pad_hid.c","pad_wire.c")),
                            "-o", exe], check=True)
            subprocess.run([exe], check=True,timeout=10)
