"""Exercise the production profile selector with torn records and read failures."""
import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest

APP=Path(__file__).resolve().parents[2]/"src/ps/app/src"

class ProfileTest(unittest.TestCase):
    def test_selection(self):
        s=(APP/"App/Src/ps_app_runtime_feature.c").read_text()
        start=s.index("static u32 PsAppRuntimeFeature_Crc32(const u8 *data, u32 bytes) {")
        end=s.index("static void PsAppRuntimeFeature_BuildSavestateDir",start)
        code=r"""
#include <stdio.h>
#include <assert.h>
#include <stddef.h>
#include "Rom/Inc/ps_profile.h"
typedef uint8_t u8;
typedef uint32_t u32;
typedef uintptr_t UINTPTR;
typedef int XStatus;
enum {XST_SUCCESS, XST_FAILURE, XST_INVALID_PARAM, FR_NO_FILE, FR_NO_PATH};
#define PS_APP_GBA_ROM_REGION_MAX_BYTES 33554432
typedef struct { u32 rom_crc32; char rom_id[80]; } Feature;
typedef struct { char profile_id[80]; } Rom;
typedef struct { Feature *feature; Rom *rom; } PsAppRuntimeContext;
typedef struct {unsigned fs_result,bytes_loaded;} PsFatFsStorageReadResult;
typedef struct {unsigned bytes_written;} PsFatFsStorageWriteResult;
static PsProfileRecord files[2];
static char paths[2][128];
static int fail;
static int PsFatFsStorage_EnsureDirectory(const char *p){return !p;}
static int PsFatFsStorage_ReadFileToMemory(const char *p,UINTPTR to,unsigned n,PsFatFsStorageReadResult *out){
    unsigned i=p[strlen(p)-1]-'0';assert(i<2);
    if(fail==1)return 1;
    if(strcmp(paths[i],p)){out->fs_result=FR_NO_FILE;return 1;}
    memcpy((void *)to,&files[i],n);out->bytes_loaded=n;return 0;
}
static int PsFatFsStorage_WriteMemoryToFile(const char *p,UINTPTR from,unsigned n,PsFatFsStorageWriteResult *out){
    unsigned i=p[strlen(p)-1]-'0';assert(i<2);
    if(fail==2)return 1;
    strcpy(paths[i],p);memcpy(&files[i],(void*)from,n);out->bytes_written=n;return 0;
}
""" + s[start:end] + r"""
int main(void){
    Feature feature={0};Rom rom={0};
    PsAppRuntimeContext c={&feature,&rom};
    u8 a[]="abc",b[]="abd";
    #define BIND(src,n) PsAppRuntimeFeature_BindRomId(&c,7,src,3,n)
    assert(!BIND(a,0));
    puts(rom.profile_id);
    assert(!BIND(a,2) && strstr(rom.profile_id,"-P2"));
    assert(!BIND(a,0) && strstr(rom.profile_id,"-P2"));
    assert(!BIND(b,0) && strstr(rom.profile_id,"-P1"));
    assert(!BIND(a,4) && strstr(rom.profile_id,"-P4"));
    fail=2;assert(BIND(a,3) && !rom.profile_id[0]);
    fail=0;assert(!BIND(a,0) && strstr(rom.profile_id,"-P4"));
    files[0].crc^=1;
    assert(!BIND(a,0) && strstr(rom.profile_id,"-P2"));
    files[1].crc^=1;
    assert(BIND(a,0) && !rom.profile_id[0]);
    fail=1;assert(BIND(b,0) && !rom.profile_id[0]);
    assert(PsProfile_Newer(1,UINT32_MAX) && !PsProfile_Newer(UINT32_MAX,1));
}
"""
        with tempfile.TemporaryDirectory() as td:
            exe=Path(td)/"profile"
            subprocess.run(["gcc","-std=c11","-Wall","-Werror","-I",APP,"-x","c","-","-o",exe],
                           input=code,text=True,check=True)
            self.assertEqual(subprocess.check_output([exe],text=True).strip(),
                             hashlib.sha256(b"abc").hexdigest()+"-00000003-P1")
