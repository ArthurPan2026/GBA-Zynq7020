"""Compile the production directory walker against Xilinx FatFs on a RAM disk."""
from pathlib import Path
import subprocess
import sys
import tempfile

root=Path(__file__).resolve().parents[3]
app=root/"src/ps/app/src"
storage=(app/"Storage/Src/ps_fatfs_storage.c").read_text()
ui=(app/"Ui/Src/ps_app_ui.c").read_text()
vendor=Path(sys.argv[1]).resolve()
def section(s,start,end):
    at=s.index(start)
    return s[at:s.index(end,at)]

code=r"""
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>
#include "ff.h"
#include "diskio.h"
#include "Ui/Inc/ps_ui_library.h"
#define taskENTER_CRITICAL()
#define taskEXIT_CRITICAL()
#define PS_APP_GAMES_SD_DIR "0:/games"
#define PS_APP_ROM_PATH_MAX_CHARS 896U
#define PS_APP_UI_GAME_NAME_MAX_CHARS 768U
#define PS_APP_UI_MAX_GAMES 10000U
#define PS_APP_GBA_ROM_REGION_MAX_BYTES (32U*1024U*1024U)
typedef uintptr_t UINTPTR;
typedef uint64_t u64;
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
#define SECTORS 131072U
static BYTE disk[SECTORS][512];
static FATFS fs;
static int fail;
static unsigned media_epoch=1;
static int MediaObserve(void){return !fail;}
DSTATUS disk_initialize(BYTE p){return 0;}
DSTATUS disk_status(BYTE p){return 0;}
DWORD get_fattime(void){return 0x58210000;}
DRESULT disk_read(BYTE p,BYTE *buf,LBA_t off,UINT n){
    if(fail||off>=SECTORS||n>SECTORS-off) return RES_ERROR;
    memcpy(buf,disk[off],512*n);return RES_OK;
}
DRESULT disk_write(BYTE p,const BYTE *buf,LBA_t off,UINT n){
    if(off>=SECTORS||n>SECTORS-off) return RES_ERROR;
    memcpy(disk[off],buf,512*n);return RES_OK;
}
DRESULT disk_ioctl(BYTE p,BYTE cmd,void *buf){
    if(cmd==GET_SECTOR_COUNT) *(LBA_t*)buf=SECTORS;
    else if(cmd==GET_BLOCK_SIZE) *(DWORD*)buf=1;
    else if(cmd==GET_SECTOR_SIZE) *(WORD*)buf=512;
    else if(cmd!=CTRL_SYNC) return RES_PARERR;
    return RES_OK;
}
static FRESULT PsFatFsStorage_Mount(void){return f_mount(&fs,"0:",1);}
static void PsSettings_Init(void){}
"""
header=(app/"Storage/Inc/ps_fatfs_storage.h").read_text()
code+=section(header,"typedef struct {\n    u32 bytes_loaded;","/* Single UI producer")
code+=section((app/"App/Inc/ps_state_image.h").read_text(),"static inline uint32_t PsState_Crc32","static inline uint32_t PsState_Checksum")
code+=r"""
#include "Storage/Inc/ps_library_meta.h"
#define PsMedia_Epoch() media_epoch
#define XST_SUCCESS 0
#define PsLog_Event(...)

static int PsFatFsStorage_EnsureDirectory(const char *p){
    FRESULT r=f_mkdir(p);return r!=FR_OK && r!=FR_EXIST;
}
static int PsFatFsStorage_ReadFileToMemory(const char *p,UINTPTR a,unsigned n,PsFatFsStorageReadResult *r){
    FIL f;
    r->fs_result=f_open(&f,p,FA_READ);
    if(r->fs_result)return 1;
    r->fs_result=f_read(&f,(void*)a,n,&r->bytes_loaded);
    return f_close(&f)||r->fs_result;
}
static int PsFatFsStorage_WriteMemoryToFile(const char *p,UINTPTR a,unsigned n,PsFatFsStorageWriteResult *r){
    FIL f;
    if(f_open(&f,p,FA_CREATE_ALWAYS|FA_WRITE))return 1;
    r->fs_result=f_write(&f,(void*)a,n,&r->bytes_written);
    return f_close(&f)||r->fs_result;
}
"""
meta=(app/"Storage/Src/ps_library_meta.c").read_text()
code+=meta[meta.index("#define META_DIR"):]
code+=r"""
#include "Rom/Inc/ps_profile.h"
#define PS_APP_STORAGE_QUEUE_DEPTH 4
#define PS_FATFS_STORAGE_PATH_COPY_MAX 896
#define PS_FATFS_STORAGE_READ_CHUNK_BYTES (128U*1024)
#define PsLog_Printf(...)
typedef int XStatus,SemaphoreHandle_t,s32;
typedef struct {u32 CardID[4];} XSdPs;
static int __real_XSdPs_CardInitialize(XSdPs *sd){return 0;}
static int reserve_recovery(void){return 1;}
static void end_recovery(void){}
static FATFS s_ps_fatfs_storage_fs;
static u32 game_epoch=1,media_present=1,media_fault=0;
"""
code+=section(storage,"typedef enum {","static FATFS")
code+=section(storage,"/* Capture the controller","u32 PsMedia_Epoch(void)")
code+=section(storage,"/* UI supplies a static","/* No UI pointer")
code+=section(storage,"int PsLibrary_Start(","void PsFatFsStorage_Task(")
code+=section(ui,"typedef struct {\n    u16 basename_offset, stem_bytes;","typedef enum")
code+=section(ui,"typedef struct {\n    PsAppUiGameEntry *games;","} PsAppUiScanContext;")+"} PsAppUiScanContext;\n"
def function(name):
    at=ui.index(name+"(")
    return ui[ui.rindex("static ",0,at):ui.index("\n}",at)+2]+"\n"
code+=function("PsAppUi_Utf8CharLen")
code+=section(ui,"static u8 PsAppUi_IsUtf8Continuation","static const char *PsAppUi_StorageFailureText")
for name in ["StringFits","BaseName","StrCaseCmp","HasGbaExtension","FormatDisplayName","GameEntryCompare","PrepareTitles","ListDirectoryCallback"]:
    code+=function("PsAppUi_"+name)
code+=r"""
#include "Storage/Inc/ps_exfat_guard.h"
static int sector(uint32_t s,uint8_t *p) { return disk_read(0,p,s,1)==RES_OK; }
static PsAppUiGameEntry games[10000];
static void create(const char *path){
    FIL f; UINT n;
    assert(f_open(&f,path,FA_CREATE_ALWAYS|FA_WRITE)==FR_OK);
    assert(f_write(&f,"test",4,&n)==FR_OK && n==4);
    assert(f_close(&f)==FR_OK);
}
static void run(unsigned format,int tree){
    BYTE work[8192];
    MKFS_PARM opt={.fmt=format|FM_SFD,.au_size=512};
    assert(f_mount(NULL,"0:",0)==FR_OK);
    memset(disk,0,sizeof disk);
    assert(f_mkfs("0:",&opt,work,sizeof work)==FR_OK);
    assert(PsFatFsStorage_Mount()==FR_OK);
    assert(fs.fs_type==(format==FM_FAT32 ? FS_FAT32:FS_EXFAT));
    assert(f_mkdir("0:/games")==FR_OK);
    FIL empty;
    assert(f_open(&empty,"0:/games/empty.gba",FA_CREATE_ALWAYS|FA_WRITE)==FR_OK);
    assert(f_close(&empty)==FR_OK);
    char path[120];
    for(int j=0;j<170;j++){
        snprintf(path,sizeof path,"0:/games/%d.zip",j);create(path);
    }
    for(int j=0;j<10000;j++){
        if(tree){
            if(!(j%100)){
                snprintf(path,sizeof path,"0:/games/目录%d",j/100);
                assert(f_mkdir(path)==FR_OK);
            }
            snprintf(path,sizeof path,"0:/games/目录%d/游戏%04d.GbA",j/100,j);
        }else snprintf(path,sizeof path,"0:/games/G%04d.GBA",j);
        create(path);
    }
    PsFatGeometry geom={fs.fatbase,fs.fsize,fs.database,fs.dirbase,fs.n_fatent,fs.csize,fs.n_fats,sector};
    if (format==FM_EXFAT) {
        int rc=PsExFat_Check(&geom,fs.volbase,SECTORS);
        if (rc) fprintf(stderr,"guard rc=%d cluster=%u bitmap=%u\\n",rc,ps_fat_fault,ex_bitmap);
        assert(!rc);
        disk[ex_bitmap][0]^=1;
        assert(PsExFat_Check(&geom,fs.volbase,SECTORS)==PS_FAT_LINK);
        disk[ex_bitmap][0]^=1;
        disk[11][0]^=1;
        assert(PsExFat_Check(&geom,fs.volbase,SECTORS)==PS_FAT_MIRROR);
        disk[11][0]^=1;
        assert(PsExFat_Check(&geom,fs.volbase,SECTORS-1)==PS_FAT_LIMIT);
    } else assert(PsFat_Check(&geom)==PS_FAT_OK);
    game_epoch=media_epoch;
    game_serial++;
    sealed_serial=0;
    XSdPs original={{1,2,3,4}},other={{4,3,2,1}};
    __wrap_XSdPs_CardInitialize(&original);
    PsFatFsStorageRequest rom={.serial=game_serial,.op=PS_FATFS_STORAGE_OP_READ_EX,
        .byte_count=sizeof verify_data,.status=XST_SUCCESS};
    TrackGameFile(&rom);
    strcpy(rom.path,"0:/GBA/profiles/test.0");
    rom.byte_count=52;
    rom.status=1;
    rom.read_result.fs_result=FR_NO_FILE;
    TrackGameFile(&rom);
    u32 digest[8];
    char key[80];
    PsCart_Hash((const u8*)"test",4,digest);
    PsProfile_Content(key,digest,4);
    strcat(key,"-P1");
    PsMedia_SealGame(path,key);
    media_epoch+=2;
    __wrap_XSdPs_CardInitialize(&other);
    RecoverGameCard();
    assert(game_epoch!=media_epoch);
    media_epoch+=2;
    __wrap_XSdPs_CardInitialize(&original);
    records[0].bytes=4;
    RecoverGameCard();
    assert(game_epoch!=media_epoch);
    records[0].bytes=0;
    media_epoch+=2;
    RecoverGameCard();
    assert(game_epoch==media_epoch);
    PsAppUiScanContext ctx={.games=games};
    PsFatFsStorageListResult r;
    assert(PsLibrary_Start(PsAppUi_ListDirectoryCallback,&ctx));
    assert(!PsLibrary_Start(PsAppUi_ListDirectoryCallback,&ctx));
    unsigned steps=0;
    while(LibraryStep()) assert(++steps<500);
    assert(PsLibrary_Poll(&r) && !PsLibrary_Poll(&r));
    assert(r.fs_result==FR_OK && ctx.count==10000 && !ctx.overflow);
    assert(PsLibrary_Mark(path,LIB_STAR)==1);
    assert(PsLibrary_Mark(path,LIB_RECENT)==1);
    PsLibrary_MetaService();
    const char title[]="0:/games/foo.gba\t我的游戏\r\n";
    PsFatFsStorageWriteResult out={0};
    assert(!PsFatFsStorage_WriteMemoryToFile(META_DIR "/titles.tsv",(UINTPTR)title,sizeof title-1,&out));
    media_epoch++;
    assert(PsLibrary_Mark(path,LIB_STAR)==-1);
    PsLibrary_MetaLoad();
    assert(!strcmp(PsLibrary_Alias("0:/games/foo.gba"),"我的游戏"));
    assert(PsLibrary_Rank(path,LIB_STAR) && PsLibrary_Rank(path,LIB_RECENT)==1);
    assert(!PsLibrary_Mark(path,LIB_STAR));
    qsort(games,ctx.count,sizeof games[0],PsAppUi_GameEntryCompare);
    PsAppUi_PrepareTitles(games,ctx.count);
    for(unsigned i=0;i<ctx.count;i++){
        snprintf(path,sizeof path,tree?"游戏%04u":"G%04u",i);
        char stem[768];
        PsAppUi_FormatDisplayName(stem,sizeof stem,games[i].path);
        assert(!strcmp(stem,path) && !games[i].distinguish && games[i].stem_bytes==strlen(path));
    }
    const unsigned probes[]={0,126,127,128,254,255,4999,9998,9999};
    for (unsigned i=0;i<sizeof probes/sizeof probes[0];i++) {
        unsigned index=probes[i];
        assert(f_stat(games[index].path,NULL)==FR_OK);
        snprintf(path,sizeof path,"%04u",index);
        assert(LibContains(games[index].path,path));
        PsAppUiScanContext probe={.games=games,.count=index};
        assert(PsAppUi_ListDirectoryCallback("dup.gba","0:/games/dup.gba",0,8,&probe));
        assert(probe.count==index+1 && !probe.overflow);
    }
    assert(!PsAppUi_ListDirectoryCallback("overflow.gba","0:/games/overflow.gba",0,4,&ctx));
    assert(ctx.count==10000 && ctx.overflow);
    char too_long[910];
    memset(too_long,'a',sizeof too_long-1);
    too_long[sizeof too_long-1]=0;
    ctx=(PsAppUiScanContext){.games=games};
    assert(PsAppUi_ListDirectoryCallback("a.gba",too_long,0,4,&ctx));
    assert(!ctx.count && ctx.skipped_long_path);
    assert(PsAppUi_ListDirectoryCallback("同名.gba","0:/games/甲/同名.gba",0,4,&ctx));
    assert(PsAppUi_ListDirectoryCallback("同名.gba","0:/games/乙/同名.gba",0,4,&ctx));
    PsAppUi_PrepareTitles(games,ctx.count);
    assert(games[0].distinguish && games[1].distinguish);
    ctx.count=0;
    assert(PsLibrary_Start(PsAppUi_ListDirectoryCallback,&ctx));
    assert(LibraryStep());
    media_epoch++;
    assert(!LibraryStep() && PsLibrary_Poll(&r) && r.fs_result==FR_NOT_READY);
    ctx.count=10000;
    fail=1;
    assert(PsLibrary_Start(PsAppUi_ListDirectoryCallback,&ctx));
    assert(!LibraryStep() && PsLibrary_Poll(&r) && r.fs_result!=FR_OK);
    fail=0;
    printf("PASS FS=%u tree=%d count=%u steps=%u index=%zu\n",format,tree,ctx.count,steps,sizeof games);
    fflush(stdout);
}
int main(void){
    run(FM_FAT32,1);run(FM_EXFAT,1);run(FM_FAT32,0);run(FM_EXFAT,0);
}
"""
with tempfile.TemporaryDirectory(dir=root/"build") as temp:
    t=Path(temp)
    for h in ["xil_util","xil_io","xil_types","xparameters","xstatus","xil_cache","xil_printf"]:
        (t/(h+".h")).touch()
    (t/"xil_types.h").write_text("#define INLINE inline\ntypedef unsigned int u32;\n#define XIL_BUILD_VERSION(a,b) 0\n")
    (t/"xilffs_config.h").write_text("""#define FILE_SYSTEM_USE_LFN 2
#define FILE_SYSTEM_FS_EXFAT 1
#define FILE_SYSTEM_NUM_LOGIC_VOL 1
#define FILE_SYSTEM_USE_MKFS 1
#define Xil_DCacheFlushRange(a,b) ((void)0)
""")
    subprocess.run(["gcc","-DFILE_SYSTEM_INTERFACE_SD","-DSDT","-O2","-std=c11","-I",t,"-I",app,"-I",vendor/"include",
                    vendor/"ff.c",vendor/"ffunicode.c","-x","c","-","-o",t/"images"],
                   input=code,text=True,check=True)
    subprocess.run([t/"images"],check=True,timeout=120)
