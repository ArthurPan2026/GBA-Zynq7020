#include "Storage/Inc/ps_library_meta.h"
#include "Storage/Inc/ps_fatfs_storage.h"
#include "Common/Inc/ps_project_config.h"
#include "App/Inc/ps_state_image.h"
#include "FreeRTOS.h"
#include "task.h"
#include "ps_log.h"

#define META_DIR "0:/GBA/library"
#define META_FILE META_DIR "/activity.bin"
#define META_MAGIC 0x324c4247u
enum { STARS=128, RECENT=32, NAMES=16384 };
typedef struct {
    uint32_t magic;
    char paths[STARS+RECENT][PS_APP_ROM_PATH_MAX_CHARS];
    uint32_t crc;
} Activity;
static Activity current, snapshot;
static uint32_t revision, saved, epoch;
static char titles[1024*1024];
static char *names[NAMES];
static int unavailable;

static void IndexTitles(void) {
    char *line=titles;
    while (*line) {
        char *end=strchr(line,'\n');
        if (end) *end++=0;
        size_t len=strlen(line);
        if (len && line[len-1]=='\r') line[len-1]=0;
        char *alias=strchr(line,'\t');
        if (alias && alias!=line && alias[1] && strlen(alias+1)<PS_APP_UI_GAME_NAME_MAX_CHARS &&
            !strpbrk(alias+1,"\t\r")) {
            *alias=0;
            unsigned h=LibPathHash(line)&(NAMES-1);
            for (unsigned k=0;k<NAMES;k++,h=(h+1)&(NAMES-1)) {
                if (!names[h] || !strcmp(line,names[h])) { names[h]=line; break; }
            }
        }
        if (!end) break;
        line=end;
    }
}

const char *PsLibrary_Alias(const char *path) {
    unsigned h=LibPathHash(path)&(NAMES-1);
    for (unsigned k=0;k<NAMES && names[h];k++,h=(h+1)&(NAMES-1))
        if (!strcmp(path,names[h])) return names[h]+strlen(path)+1;
    return NULL;
}

void PsLibrary_MetaLoad(void) {
    PsFatFsStorageReadResult r={0};
    memset(names,0,sizeof names);
    if (PsFatFsStorage_ReadFileToMemory(META_DIR "/titles.tsv",(UINTPTR)titles,sizeof titles-1,&r)==XST_SUCCESS) {
        titles[r.bytes_loaded]=0;
        IndexTitles();
    }
    if (epoch==PsMedia_Epoch() && revision!=saved) return;
    memset(&current,0,sizeof current);
    epoch=PsMedia_Epoch();
    revision=saved=0;
    unavailable=0;
    r=(PsFatFsStorageReadResult){0};
    if (PsFatFsStorage_ReadFileToMemory(META_FILE,(UINTPTR)&snapshot,sizeof snapshot,&r)==XST_SUCCESS) {
        if (r.bytes_loaded!=sizeof snapshot || snapshot.magic!=META_MAGIC ||
            PsState_Crc32(&snapshot,sizeof snapshot-4)!=snapshot.crc) { unavailable=1; return; }
        for (unsigned i=0;i<STARS+RECENT;i++)
            if (!memchr(snapshot.paths[i],0,sizeof snapshot.paths[i])) { unavailable=1; return; }
        current=snapshot;
    } else if (r.fs_result!=FR_NO_FILE && r.fs_result!=FR_NO_PATH) unavailable=1;
    current.magic=META_MAGIC;
}

unsigned PsLibrary_Rank(const char *path,unsigned kind) {
    unsigned first=kind==LIB_STAR ? 0 : STARS;
    unsigned count=kind==LIB_STAR ? STARS : RECENT;
    for (unsigned n=0;n<count;n++) if (!strcmp(current.paths[first+n],path)) return n+1;
    return 0;
}

/* Menu task only. Publish an even sequence after finishing the mutation. */
int PsLibrary_Mark(const char *path,unsigned kind) {
    if (epoch!=PsMedia_Epoch() || unavailable || !*path || strlen(path)>=PS_APP_ROM_PATH_MAX_CHARS) return -1;
    unsigned rank=PsLibrary_Rank(path,kind);
    unsigned i=0;
    if (kind==LIB_STAR && !rank) {
        while (i<STARS && current.paths[i][0]) i++;
        if (i==STARS) return -1;
    }
    taskENTER_CRITICAL();
    revision++;
    taskEXIT_CRITICAL();
    if (kind==LIB_STAR) {
        if (rank) current.paths[rank-1][0]=0;
        else strcpy(current.paths[i],path);
    } else {
        memmove(current.paths[STARS+1],current.paths[STARS],
            ((rank?rank:RECENT)-1)*sizeof current.paths[0]);
        strcpy(current.paths[STARS],path);
    }
    taskENTER_CRITICAL();
    revision++;
    taskEXIT_CRITICAL();
    return !rank;
}

void PsLibrary_MetaService(void) {
    taskENTER_CRITICAL();
    uint32_t rev=revision;
    taskEXIT_CRITICAL();
    if (unavailable || saved==rev || (rev&1) || epoch!=PsMedia_Epoch()) return;
    snapshot=current;
    taskENTER_CRITICAL();
    int stable=rev==revision;
    taskEXIT_CRITICAL();
    if (!stable) return;
    snapshot.crc=PsState_Crc32(&snapshot,sizeof snapshot-4);
    PsFatFsStorageWriteResult out={0};
    if (PsFatFsStorage_EnsureDirectory("0:/GBA")!=XST_SUCCESS ||
        PsFatFsStorage_EnsureDirectory(META_DIR)!=XST_SUCCESS ||
        PsFatFsStorage_WriteMemoryToFile(META_FILE,(UINTPTR)&snapshot,sizeof snapshot,&out)!=XST_SUCCESS ||
        out.bytes_written!=sizeof snapshot) {
        unavailable=1;
        PsLog_Event("library",PS_LOG_WARN,"[LIB] activity not persisted\r\n");
    } else saved=rev;
}
