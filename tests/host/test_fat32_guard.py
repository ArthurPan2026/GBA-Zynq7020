"""Compile the actual read-only FAT32 admission check against in-memory sectors."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
PROGRAM = r"""
#include <assert.h>
#include "Storage/Inc/ps_fat32_guard.h"
static uint8_t sectors[10][512];
static int fail;
static int read_sector(uint32_t i,uint8_t *b){
    if(i>=10 || fail)return 0;
    memcpy(b,sectors[i],512);
    return 1;
}
static void put(uint8_t *d,uint32_t value){
    for(int i=0;i<4;i++) d[i]=(uint8_t)(value>>(8*i));
}
static void link_cluster(unsigned i,uint32_t next){
    put(sectors[1]+4*i,next);
    put(sectors[2]+4*i,next);
}
int main(void){
    PsFatGeometry g={1,1,3,2,9,1,2,read_sector};
    uint8_t *root=sectors[3];
    memcpy(root,"GAME    FLA",11);
    root[26]=3;
    put(root+28,2048);
    memcpy(root+32,"RTC        ",11);
    root[32+11]=16;
    root[32+26]=7;
    uint8_t *rtc=sectors[8];
    memcpy(rtc,"CLOCK   RTC",11);
    rtc[26]=8;
    put(rtc+28,40);
    for(unsigned c=2;c<=8;c++)link_cluster(c,c>=3&&c<6?c+1:0xfffffff);
    assert(PsFat_Check(&g)==PS_FAT_OK);
    root[26]=8; /* one-cluster RTC misidentified as 4-cluster save */
    assert(PsFat_Check(&g)==PS_FAT_LENGTH);
    put(root+28,512);
    assert(PsFat_Check(&g)==PS_FAT_SHARED);
    root[26]=3;
    put(root+28,2048);
    link_cluster(5,3);
    assert(PsFat_Check(&g)==PS_FAT_SHARED);
    link_cluster(5,0);
    assert(PsFat_Check(&g)==PS_FAT_LINK);
    link_cluster(5,6);
    sectors[2][12]=0;
    assert(PsFat_Check(&g)==PS_FAT_MIRROR);
    fail=1;
    assert(PsFat_Check(&g)==PS_FAT_IO);
    return 0;
}
"""

class FatGuard(unittest.TestCase):
    def test_admission(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = pathlib.Path(tmp)/"guard.c"
            src.write_text(PROGRAM, encoding="utf-8")
            exe = src.with_suffix(".exe")
            subprocess.run(["gcc", "-std=c11", "-Wall", "-Werror",
                            "-I", str(ROOT/"src/ps/app/src"), str(src), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True)
