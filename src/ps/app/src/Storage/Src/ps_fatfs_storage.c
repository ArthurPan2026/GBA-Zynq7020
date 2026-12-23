#include "Storage/Inc/ps_fatfs_storage.h"

#include <string.h>

#include "FreeRTOS.h"
#include "semphr.h"
#include "task.h"
#include "xil_cache.h"
#include "xiltimer.h"
#include "xil_io.h"
#include "xsdps_hw.h"
#include "xsdps.h"
#include "Rom/Inc/ps_profile.h"
#include "ps_log.h"
#include "diskio.h"

#include "Common/Inc/ps_project_config.h"
#include "Common/Inc/ps_settings.h"
#include "Storage/Inc/ps_library_meta.h"
#include "Common/Inc/ps_app_time.h"
#include "Storage/Inc/ps_fatfs_txn.h"
#include "Storage/Inc/ps_exfat_guard.h"

#define PS_FATFS_STORAGE_DRIVE_PATH       "0:/"
#define PS_FATFS_STORAGE_READ_CHUNK_BYTES  (128U * 1024U)
#define PS_FATFS_STORAGE_WRITE_CHUNK_BYTES (8U * 1024U)
/* 不允许无限期等待存储锁：
 * ROM 切换、RTC 持久化、save 周期落盘会并发触发 FatFs 访问。
 * 若某条路径异常卡住，有限超时可以避免整个 PS 运行时被“连坐”死锁。 */
#define PS_FATFS_STORAGE_PATH_COPY_MAX     PS_APP_ROM_PATH_MAX_CHARS
#define PS_FATFS_STORAGE_SAVEWR_VERBOSE    0U

#if PS_FATFS_STORAGE_SAVEWR_VERBOSE
#define PS_SAVEWR_LOG(...) PsLog_Event("storage", PS_LOG_DEBUG, __VA_ARGS__)
#else
#define PS_SAVEWR_LOG(...) do { } while (0)
#endif

/* One task owns the FatFs instance. Requests use a fixed pool and a bounded
 * queue; a caller retains its buffers until the accepted request completes. */
#define PS_FATFS_STORAGE_SLOT_COUNT PS_APP_STORAGE_QUEUE_DEPTH
/* Matches the UI list bound and caps work/results for one list command. */
#define PS_FATFS_STORAGE_LIST_MAX_ENTRIES 128U

typedef enum {
    PS_FATFS_STORAGE_OP_READ_EX = 1U,
    PS_FATFS_STORAGE_OP_READ_PREFIX = 2U,
    PS_FATFS_STORAGE_OP_WRITE = 3U,
    PS_FATFS_STORAGE_OP_DELETE = 4U,
    PS_FATFS_STORAGE_OP_ENSURE_DIR = 5U,
    PS_FATFS_STORAGE_OP_LIST_EX = 6U
} PsFatFsStorageOp;

typedef struct {
    char full_path[PS_APP_ROM_PATH_MAX_CHARS];
    u32 size_bytes;
    u8 is_dir;
} PsFatFsStorageCapturedEntry;

typedef struct PsFatFsStorageRequest {
    PsFatFsStorageOp op;
    char path[PS_FATFS_STORAGE_PATH_COPY_MAX];
    UINTPTR address;
    u32 byte_count;
    PsFatFsStorageReadChunkCallback read_callback;
    void *callback_ctx;
    PsFatFsStorageListEntryCallback list_callback;
    void *list_ctx;
    u8 deleted;
    PsFatFsStorageReadResult read_result;
    PsFatFsStorageWriteResult write_result;
    PsFatFsStorageListResult list_result;
    XStatus status;
    u32 epoch,serial;
    u8 in_use;
    SemaphoreHandle_t completed;
} PsFatFsStorageRequest;

static FATFS s_ps_fatfs_storage_fs;
static u8 s_ps_volume_checked;
static u8 s_ps_volume_unsafe;
static QueueHandle_t s_ps_fatfs_storage_queue;
static SemaphoreHandle_t s_ps_fatfs_storage_slots_lock;
static PsFatFsStorageRequest s_ps_fatfs_storage_requests[PS_FATFS_STORAGE_SLOT_COUNT];
static PsFatFsStorageCapturedEntry s_ps_fatfs_storage_list_entries[PS_FATFS_STORAGE_LIST_MAX_ENTRIES];
static u32 s_ps_fatfs_storage_list_count;
static SemaphoreHandle_t s_ps_fatfs_storage_list_lock;
static TaskHandle_t s_ps_fatfs_storage_owner;
static u8 s_ps_fatfs_list_cfg_logged;

static XStatus PsFatFsStorage_ReadFileToMemoryExImpl(const char *path,
                                                      UINTPTR dst_addr,
                                                      u32 capacity_bytes,
                                                      PsFatFsStorageReadResult *result_out,
                                                      PsFatFsStorageReadChunkCallback chunk_callback,
                                                      void *user_ctx);
static XStatus PsFatFsStorage_ReadFilePrefixImpl(const char *path,
                                                  UINTPTR dst_addr,
                                                  u32 max_bytes,
                                                  PsFatFsStorageReadResult *result_out);
static void PsFatFsStorage_YieldAfterWriteChunk(void);
static FRESULT PsFatFsStorage_Mount(void);
static FRESULT PsFatFsStorage_GetPathPresence(const char *path, u8 *exists_out);
static FRESULT PsFatFsStorage_UnlinkIfPresent(const char *path);
/* Only the storage owner touches FatFs. Keep timing local to the transaction,
 * and never print inside a filesystem operation. */
typedef struct {
    XTime last;
    u32 us[13];
} RtcWriteTrace;

static void RtcMark(RtcWriteTrace *trace, unsigned step) {
    if (!trace) return;
    XTime now;
    XTime_GetTime(&now);
    trace->us[step] = (u32)((now - trace->last) * 1000000ULL / (u64)(COUNTS_PER_SECOND));
    trace->last = now;
}

static FRESULT PsFatFsStorage_WriteReadyMarker(const char *path, u32 bytes, u32 crc32,
                                               RtcWriteTrace *trace);
static FRESULT PsFatFsStorage_RecoverPath(const char *path);
static FRESULT PsFatFsStorage_RecoverChecked(const char *path, u8 *already_clean);
static XStatus PsFatFsStorage_WriteMemoryToFileImpl(const char *path,
                                                     UINTPTR src_addr,
                                                     u32 bytes_to_write,
                                                     PsFatFsStorageWriteResult *result_out) {
    char temporary_path[PS_APP_ROM_PATH_MAX_CHARS];
    char backup_path[PS_APP_ROM_PATH_MAX_CHARS];
    char ready_path[PS_APP_ROM_PATH_MAX_CHARS];
    FIL file;
    FRESULT fs_result;
    FRESULT close_result;
    UINT bytes_written;
    const u8 *src_ptr;
    u32 offset;
    u32 chunk_index;
    u32 crc32;
    u8 primary_exists;
    XStatus status;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->src_addr = src_addr;
        result_out->fs_result = FR_INVALID_PARAMETER;
    }
    if ((path == NULL) || (*path == '\0') || (bytes_to_write == 0U)) {
        return XST_INVALID_PARAM;
    }
    if (bytes_to_write > PS_APP_GBA_ROM_REGION_MAX_BYTES) {
        return XST_INVALID_PARAM;
    }
    if (PsFatFsTxn_BuildSidecarPaths(path,
                                    temporary_path,
                                    sizeof(temporary_path),
                                    backup_path,
                                    sizeof(backup_path),
                                    ready_path,
                                    sizeof(ready_path)) == 0) {
        if (result_out != NULL) result_out->fs_result = FR_INVALID_NAME;
        return XST_INVALID_PARAM;
    }

    status = XST_FAILURE;
    src_ptr = (const u8 *)src_addr;
    offset = 0U;
    chunk_index = 0U;
    memset(&file, 0, sizeof(file));
    PS_SAVEWR_LOG("[SAVEWR] transaction begin path=%s bytes=%u\r\n",
                  path,
                  (unsigned int)bytes_to_write);

    RtcWriteTrace timing = {0};
    RtcWriteTrace *trace = strncmp(path, PS_APP_RTC_SD_DIR "/", sizeof(PS_APP_RTC_SD_DIR)) == 0 ?
                           &timing : NULL;
    if (trace) XTime_GetTime(&trace->last);
    fs_result = PsFatFsStorage_Mount();
    RtcMark(trace, 0);
    if (fs_result != FR_OK) goto finish;
    u8 already_clean = 0U;
    fs_result = PsFatFsStorage_RecoverChecked(path, trace ? &already_clean : NULL);
    RtcMark(trace, 1);
    if (fs_result != FR_OK) goto finish;
    /* The same storage owner just checked all three names. Retain the
     * original cleanup after any recovery or for non-RTC writes. */
    if (!already_clean) {
        fs_result = PsFatFsStorage_UnlinkIfPresent(temporary_path);
        if (fs_result != FR_OK) goto finish;
        fs_result = PsFatFsStorage_UnlinkIfPresent(backup_path);
        if (fs_result != FR_OK) goto finish;
        fs_result = PsFatFsStorage_UnlinkIfPresent(ready_path);
    }
    RtcMark(trace, 2);
    if (fs_result != FR_OK) goto finish;

    fs_result = f_open(&file, temporary_path, FA_CREATE_ALWAYS | FA_WRITE);
    RtcMark(trace, 3);
    if (fs_result != FR_OK) goto finish;
    Xil_DCacheFlushRange((INTPTR)src_addr, bytes_to_write);
    while (offset < bytes_to_write) {
        u32 chunk_bytes = bytes_to_write - offset;
        if (chunk_bytes > PS_FATFS_STORAGE_WRITE_CHUNK_BYTES) {
            chunk_bytes = PS_FATFS_STORAGE_WRITE_CHUNK_BYTES;
        }
        bytes_written = 0U;
        fs_result = f_write(&file, &src_ptr[offset], chunk_bytes, &bytes_written);
        if ((fs_result != FR_OK) || (bytes_written != chunk_bytes)) {
            if (fs_result == FR_OK) fs_result = FR_DISK_ERR;
            break;
        }
        offset += bytes_written;
        chunk_index++;
        PsFatFsStorage_YieldAfterWriteChunk();
    }
    RtcMark(trace, 4);
    if (fs_result == FR_OK) {
        fs_result = f_sync(&file);
    }
    RtcMark(trace, 5);
    close_result = f_close(&file);
    RtcMark(trace, 6);
    if ((fs_result == FR_OK) && (close_result != FR_OK)) {
        fs_result = close_result;
    }
    if (fs_result != FR_OK) goto finish;

    crc32 = PsFatFsTxn_Crc32(src_ptr, bytes_to_write);
    fs_result = PsFatFsStorage_WriteReadyMarker(ready_path, bytes_to_write, crc32, trace);
    if (fs_result != FR_OK) goto finish;

    fs_result = PsFatFsStorage_GetPathPresence(path, &primary_exists);
    if (fs_result != FR_OK) goto finish;
    if (primary_exists != 0U) {
        fs_result = f_rename(path, backup_path);
        if (fs_result != FR_OK) goto finish;
    }

    RtcMark(trace, 9);
    fs_result = f_rename(temporary_path, path);
    RtcMark(trace, 10);
    /* A failed rename may already have published a second directory entry.
     * Recheck allocation before any further rename or unlink. */
    if (fs_result != FR_OK) goto finish;

    /* The primary path now contains the complete raw file. Sidecar cleanup is
     * recoverable: a later read removes leftovers while keeping the primary. */
    FRESULT cleanup = PsFatFsStorage_UnlinkIfPresent(ready_path);
    RtcMark(trace, 11);
    if (cleanup != FR_OK || PsFatFsStorage_UnlinkIfPresent(backup_path) != FR_OK)
        s_ps_volume_checked = 0U;
    RtcMark(trace, 12);
    if (trace) {
        const u32 *t = trace->us;
        u32 total = 0;
        for (unsigned k = 0; k < 13; ++k) total += t[k];
        if (total >= 120000U) PsLog_Event("storage", PS_LOG_WARN,
            "[RTCIO] us mount=%u recover=%u clean=%u open=%u data=%u sync=%u close=%u mark=%u msync=%u backup=%u publish=%u rmmark=%u rmbak=%u\r\n",
            t[0],t[1],t[2],t[3],t[4],t[5],t[6],t[7],t[8],t[9],t[10],t[11],t[12]);
    }
    if (result_out != NULL) {
        result_out->bytes_written = bytes_to_write;
        result_out->fs_result = FR_OK;
    }
    status = XST_SUCCESS;
    return status;

finish:
    if (result_out != NULL) result_out->fs_result = fs_result;
    PS_SAVEWR_LOG("[SAVEWR] transaction failed path=%s fs=%s bytes=%u chunks=%u\r\n",
                  path,
                  PsFatFsStorage_StrError(fs_result),
                  (unsigned int)offset,
                  (unsigned int)chunk_index);
    return status;
}

static XStatus PsFatFsStorage_DeleteFileIfExistsImpl(const char *path, u8 *deleted_out);
static XStatus PsFatFsStorage_EnsureDirectoryImpl(const char *path);
static XStatus PsFatFsStorage_ListDirectoryExImpl(const char *path,
                                                   PsFatFsStorageListEntryCallback callback,
                                                   void *user_ctx,
                                                   PsFatFsStorageListResult *result_out);

static void PsFatFsStorage_YieldAfterWriteChunk(void) {
    if (xTaskGetSchedulerState() == taskSCHEDULER_RUNNING) {
        taskYIELD();
    }
}

static int PsFatFsStorage_ReadSector(uint32_t sector, uint8_t *dst) {
    return disk_read(s_ps_fatfs_storage_fs.pdrv, dst, sector, 1) == RES_OK;
}

/* Sample the host present-state register before disk_status() can enter
 * its card-insertion delay loop. Only the storage worker advances epochs. */
static volatile u32 media_epoch=1;
static volatile u32 game_epoch;
static volatile u8 media_present, media_fault;
static u8 detected;
static u32 detect_ms;

static int MediaObserve(void);
/* Capture the controller's CID at the BSP boundary without relying on
 * private diskio.c symbols. Only the storage owner initializes the card. */
static u32 card_id[4], session_id[4], session_volume;
static volatile u32 game_serial, sealed_serial;
static u32 checked_serial, tried_epoch;
static char session_path[PS_APP_ROM_PATH_MAX_CHARS],session_profile[PS_PROFILE_CAP];
static int checking_card;
extern s32 __real_XSdPs_CardInitialize(XSdPs *);
s32 __wrap_XSdPs_CardInitialize(XSdPs *sd) {
    s32 status=__real_XSdPs_CardInitialize(sd);
    memset(card_id,0,sizeof card_id);
    if (status==XST_SUCCESS) memcpy(card_id,sd->CardID,sizeof card_id);
    return status;
}

void PsMedia_SealGame(const char *path,const char *profile) {
    if (!path || !profile || strlen(path)>=sizeof session_path || strlen(profile)!=76) return;
    strcpy(session_path,path);
    strcpy(session_profile,profile);
    taskENTER_CRITICAL();
    sealed_serial=game_serial;
    taskEXIT_CRITICAL();
}

typedef struct {
    char path[192];
    u32 digest[8],bytes;
} MediaRecord;
static MediaRecord records[16];
static unsigned tracked;
static int incomplete;
static u8 large_io[PS_APP_GBA_ROM_REGION_MAX_BYTES] __attribute__((aligned(64)));
#define verify_data large_io
static int reserve_recovery(void);
static void end_recovery(void);

static void TrackGameFile(PsFatFsStorageRequest *r) {
    if (!game_epoch || game_epoch!=media_epoch || r->serial!=game_serial) return;
    if (checked_serial!=game_serial) {
        tracked=0;
        incomplete=0;
        checked_serial=game_serial;
        tried_epoch=media_epoch;
    }
    if (r->op==PS_FATFS_STORAGE_OP_READ_EX && r->byte_count==sizeof verify_data &&
        r->status==XST_SUCCESS && !sealed_serial) {
        memcpy(session_id,card_id,sizeof session_id);
        session_volume=s_ps_fatfs_storage_fs.volbase;
        if (!(session_id[0]|session_id[1]|session_id[2]|session_id[3])) incomplete=1;
        return;
    }
    const char *path=r->path;
    if (strncmp(path,"0:/GBA/profiles/",16) && strncmp(path,"0:/GBA/cartridges/",18) &&
        strncmp(path,"0:/GBA/rtc/",11)) return;
    if (strstr(path,"/previous/") || strstr(path,"/protected/")) return;
    u32 n=0;
    if (r->op==PS_FATFS_STORAGE_OP_READ_EX) {
        if (r->status==XST_SUCCESS) n=r->read_result.bytes_loaded;
        else if (r->read_result.fs_result!=FR_NO_FILE && r->read_result.fs_result!=FR_NO_PATH) return;
    } else if (r->op==PS_FATFS_STORAGE_OP_WRITE && r->status==XST_SUCCESS)
        n=r->write_result.bytes_written;
    else if (r->op!=PS_FATFS_STORAGE_OP_DELETE || r->status!=XST_SUCCESS) return;
    unsigned i=0;
    while (i<tracked && strcmp(path,records[i].path)) ++i;
    if (i>=16 || strlen(path)>=sizeof records[0].path || n>r->byte_count) { incomplete=1; return; }
    if (i==tracked) tracked++;
    MediaRecord *record=&records[i];
    strcpy(record->path,path);
    record->bytes=n;
    if (n) PsCart_Hash((const u8*)r->address,n,record->digest);
}

/* This is deliberately read-only. Never replay transaction sidecars or
 * commit buffered data to a card just because its drive number matches. */
static int CheckGameFile(const char *path,const MediaRecord *record) {
    FIL file={0};
    FRESULT rc=f_open(&file,path,FA_READ);
    if (rc!=FR_OK) return record && !record->bytes && (rc==FR_NO_FILE || rc==FR_NO_PATH);
    FSIZE_t length=f_size(&file);
    int ok=length && length<=sizeof verify_data && (!record || record->bytes==length);
    for (u32 offset=0;ok && offset<length;) {
        UINT bytes=0,n=length-offset;
        if (n>PS_FATFS_STORAGE_READ_CHUNK_BYTES) n=PS_FATFS_STORAGE_READ_CHUNK_BYTES;
        ok=MediaObserve() && media_epoch==tried_epoch &&
            f_read(&file,verify_data+offset,n,&bytes)==FR_OK && bytes==n;
        offset+=bytes;
    }
    if (f_close(&file)!=FR_OK || !ok) return 0;
    u32 digest[8];
    PsCart_Hash(verify_data,(u32)length,digest);
    if (record) return !memcmp(record->digest,digest,sizeof digest);
    char key[PS_CONTENT_CAP];
    PsProfile_Content(key,digest,(u32)length);
    return !strncmp(key,session_profile,PS_CONTENT_CAP-1);
}

static void RecoverGameCard(void) {
    u32 serial=game_serial;
    if (!game_epoch || game_epoch==media_epoch || !media_present || tried_epoch==media_epoch ||
        !sealed_serial || serial!=sealed_serial || serial!=checked_serial || incomplete || !tracked) return;
    if (!reserve_recovery()) return;
    tried_epoch=media_epoch;
    checking_card=1;
    int ok=!(disk_initialize(0)&(STA_NOINIT|STA_NODISK)) && PsFatFsStorage_Mount()==FR_OK && session_volume==s_ps_fatfs_storage_fs.volbase &&
        !memcmp(card_id,session_id,sizeof card_id);
    for (unsigned i=0;ok && i<tracked;i++) ok=CheckGameFile(records[i].path,&records[i]);
    if (ok) ok=CheckGameFile(session_path,NULL);
    checking_card=0;
    end_recovery();
    if (ok && MediaObserve() && tried_epoch==media_epoch && game_serial==serial) {
        taskENTER_CRITICAL();
        game_epoch=media_epoch;
        media_fault=0;
        taskEXIT_CRITICAL();
        PsLog_Printf("[SD] original card, profile and save generations verified\r\n");
    } else PsLog_Printf("[SD] recovery refused, writes remain blocked\r\n");
}

u32 PsMedia_Epoch(void) { return media_epoch; }
int PsMedia_Present(void) { return media_present; }
int PsMedia_Fault(void) { return media_fault || (game_epoch && game_epoch!=media_epoch); }
void PsMedia_BindGame(u32 epoch) {
    taskENTER_CRITICAL();
    sealed_serial=0;
    if (!++game_serial) ++game_serial;
    game_epoch=epoch;
    media_fault=0;
    taskEXIT_CRITICAL();
}

static int MediaObserve(void) {
    const u32 flags=Xil_In32(XPAR_XSDPS_0_BASEADDR+XSDPS_PRES_STATE_OFFSET);
    const u32 mask=XSDPS_PSR_CARD_INSRT_MASK|XSDPS_PSR_CARD_STABLE_MASK;
    const int inserted=(flags&mask)==mask;
    u32 now=PsAppTime_GetNowMs();
    if (inserted!=detected) {
        detected=inserted;
        detect_ms=now;
    }
    if (inserted && !media_present && now-detect_ms<60u) return 0;
    if (inserted!=media_present) {
        s_ps_volume_checked=0;
        s_ps_volume_unsafe=0;
        if (!++media_epoch) media_epoch=1;
        media_present=inserted;
        if (!inserted) (void)f_mount(NULL,PS_FATFS_STORAGE_DRIVE_PATH,0);
    }
    return inserted;
}

static FRESULT PsFatFsStorage_Mount(void) {
    if (!MediaObserve() || (!checking_card && game_epoch && game_epoch!=media_epoch)) return FR_NOT_READY;
    FATFS *fs = &s_ps_fatfs_storage_fs;
    if (s_ps_volume_unsafe) return FR_INT_ERR;
    if (s_ps_volume_checked && fs->fs_type && !(disk_status(fs->pdrv) & (STA_NOINIT|STA_NODISK)))
        return FR_OK;
    s_ps_volume_checked = 0U;
    FRESULT result = f_mount(fs, PS_FATFS_STORAGE_DRIVE_PATH, 1);
    if (result != FR_OK) return result;
    if (fs->fs_type != FS_FAT32 && fs->fs_type != FS_EXFAT) return FR_NO_FILESYSTEM;
    if (fs->fs_type == FS_FAT32) {
#if FF_MAX_SS != FF_MIN_SS
        if (fs->ssize != 512) return FR_INVALID_PARAMETER;
#elif FF_MAX_SS != 512
        return FR_INVALID_PARAMETER;
#endif
        PsFatGeometry geometry = {fs->fatbase, fs->fsize, fs->database, fs->dirbase,
                                  fs->n_fatent, fs->csize, fs->n_fats, PsFatFsStorage_ReadSector};
        PsFatCheck rc = PsFat_Check(&geometry);
        if (rc != PS_FAT_OK) {
            PsLog_Event("storage", PS_LOG_ERROR, "[FATFS] unsafe FAT32 reason=%u cluster=%u; storage blocked\r\n",
                       (unsigned int)rc, (unsigned int)ps_fat_fault);
            if (rc == PS_FAT_IO) return FR_DISK_ERR;
            s_ps_volume_unsafe = 1U;
            return FR_INT_ERR;
        }
    }
    else {
        DWORD sectors=0;
        if (disk_ioctl(fs->pdrv,GET_SECTOR_COUNT,&sectors)!=RES_OK) return FR_DISK_ERR;
        PsFatGeometry g={fs->fatbase,fs->fsize,fs->database,fs->dirbase,
                         fs->n_fatent,fs->csize,fs->n_fats,PsFatFsStorage_ReadSector};
        PsFatCheck rc=PsExFat_Check(&g,fs->volbase,sectors);
        if (rc==PS_FAT_IO) return FR_DISK_ERR;
        if (rc) {
            s_ps_volume_unsafe=1;
            PsLog_Event("storage",PS_LOG_ERROR,"[FATFS] unsafe exFAT reason=%u cluster=%u\r\n",
                (unsigned)rc,(unsigned)ps_fat_fault);
            return FR_INT_ERR;
        }
    }
    s_ps_volume_checked = 1U;
    return FR_OK;
}

static FRESULT PsFatFsStorage_CloseFile(FIL *file, FRESULT prior_result) {
    FRESULT close_result;

    if (file == NULL) {
        return (prior_result == FR_OK) ? FR_INVALID_PARAMETER : prior_result;
    }
    close_result = f_close(file);
    return (prior_result == FR_OK) ? close_result : prior_result;
}

#define PS_FATFS_TXN_VERIFY_CHUNK_BYTES (8U * 1024U)
static u8 s_ps_fatfs_txn_verify_buffer[PS_FATFS_TXN_VERIFY_CHUNK_BYTES];

static FRESULT PsFatFsStorage_GetPathPresence(const char *path, u8 *exists_out) {
    FILINFO info;
    FRESULT fs_result;

    if ((path == NULL) || (exists_out == NULL)) {
        return FR_INVALID_PARAMETER;
    }
    *exists_out = 0U;
    memset(&info, 0, sizeof(info));
    fs_result = f_stat(path, &info);
    if (fs_result == FR_OK) {
        *exists_out = 1U;
        return FR_OK;
    }
    if ((fs_result == FR_NO_FILE) || (fs_result == FR_NO_PATH)) {
        return FR_OK;
    }
    return fs_result;
}

static FRESULT PsFatFsStorage_UnlinkIfPresent(const char *path) {
    FRESULT fs_result;

    fs_result = f_unlink(path);
    if ((fs_result == FR_NO_FILE) || (fs_result == FR_NO_PATH)) {
        return FR_OK;
    }
    return fs_result;
}

static FRESULT PsFatFsStorage_WriteReadyMarker(const char *path,
                                              u32 bytes,
                                              u32 crc32, RtcWriteTrace *trace) {
    FIL marker_file;
    u8 marker[PS_FATFS_TXN_READY_MARKER_BYTES];
    UINT bytes_written;
    FRESULT fs_result;
    FRESULT close_result;

    PsFatFsTxn_MakeReadyMarker(bytes, crc32, marker);
    memset(&marker_file, 0, sizeof(marker_file));
    fs_result = f_open(&marker_file, path, FA_CREATE_ALWAYS | FA_WRITE);
    if (fs_result != FR_OK) {
        return fs_result;
    }
    bytes_written = 0U;
    fs_result = f_write(&marker_file, marker, sizeof(marker), &bytes_written);
    if ((fs_result == FR_OK) && (bytes_written != sizeof(marker))) {
        fs_result = FR_DISK_ERR;
    }
    RtcMark(trace, 7);
    if (fs_result == FR_OK) {
        fs_result = f_sync(&marker_file);
    }
    close_result = f_close(&marker_file);
    RtcMark(trace, 8);
    if ((fs_result == FR_OK) && (close_result != FR_OK)) {
        fs_result = close_result;
    }
    return fs_result;
}

static FRESULT PsFatFsStorage_ValidateReadyMarker(const char *temporary_path,
                                                  const char *ready_path,
                                                  u8 *valid_out) {
    FIL marker_file;
    FIL temporary_file;
    FILINFO marker_info;
    FILINFO temporary_info;
    u8 marker[PS_FATFS_TXN_READY_MARKER_BYTES];
    UINT bytes_read;
    FRESULT fs_result;
    FRESULT close_result;
    u32 expected_bytes;
    u32 expected_crc;
    u32 remaining;
    u32 crc_state;

    if ((temporary_path == NULL) || (ready_path == NULL) || (valid_out == NULL)) {
        return FR_INVALID_PARAMETER;
    }
    *valid_out = 0U;
    memset(&marker_info, 0, sizeof(marker_info));
    fs_result = f_stat(ready_path, &marker_info);
    if ((fs_result == FR_NO_FILE) || (fs_result == FR_NO_PATH)) return FR_OK;
    if (fs_result != FR_OK) return fs_result;
    if (marker_info.fsize != (FSIZE_t)PS_FATFS_TXN_READY_MARKER_BYTES) return FR_OK;

    memset(&marker_file, 0, sizeof(marker_file));
    fs_result = f_open(&marker_file, ready_path, FA_READ);
    if (fs_result != FR_OK) {
        return (fs_result == FR_NO_FILE) || (fs_result == FR_NO_PATH) ? FR_OK : fs_result;
    }
    bytes_read = 0U;
    fs_result = f_read(&marker_file, marker, sizeof(marker), &bytes_read);
    if ((fs_result == FR_OK) && (bytes_read != sizeof(marker))) {
        *valid_out = 0U;
    }
    close_result = f_close(&marker_file);
    if ((fs_result == FR_OK) && (close_result != FR_OK)) {
        fs_result = close_result;
    }
    if (fs_result != FR_OK) {
        return fs_result;
    }
    if ((bytes_read != sizeof(marker)) ||
        (PsFatFsTxn_CheckReadyMarker(marker, &expected_bytes, &expected_crc) == 0)) {
        return FR_OK;
    }

    memset(&temporary_info, 0, sizeof(temporary_info));
    fs_result = f_stat(temporary_path, &temporary_info);
    if ((fs_result == FR_NO_FILE) || (fs_result == FR_NO_PATH)) {
        return FR_OK;
    }
    if (fs_result != FR_OK) {
        return fs_result;
    }
    if (temporary_info.fsize != (FSIZE_t)expected_bytes) {
        return FR_OK;
    }

    memset(&temporary_file, 0, sizeof(temporary_file));
    fs_result = f_open(&temporary_file, temporary_path, FA_READ);
    if (fs_result != FR_OK) {
        return fs_result;
    }
    remaining = expected_bytes;
    crc_state = PsFatFsTxn_Crc32Begin();
    while (remaining > 0U) {
        u32 chunk_bytes = (remaining > sizeof(s_ps_fatfs_txn_verify_buffer)) ?
                          (u32)sizeof(s_ps_fatfs_txn_verify_buffer) : remaining;
        bytes_read = 0U;
        fs_result = f_read(&temporary_file,
                           s_ps_fatfs_txn_verify_buffer,
                           chunk_bytes,
                           &bytes_read);
        if ((fs_result != FR_OK) || (bytes_read != chunk_bytes)) {
            if (fs_result == FR_OK) {
                fs_result = FR_DISK_ERR;
            }
            break;
        }
        crc_state = PsFatFsTxn_Crc32Update(crc_state,
                                           s_ps_fatfs_txn_verify_buffer,
                                           bytes_read);
        remaining -= bytes_read;
    }
    close_result = f_close(&temporary_file);
    if ((fs_result == FR_OK) && (close_result != FR_OK)) {
        fs_result = close_result;
    }
    if (fs_result != FR_OK) {
        return fs_result;
    }
    if (PsFatFsTxn_Crc32Finish(crc_state) == expected_crc) {
        *valid_out = 1U;
    }
    return FR_OK;
}

static FRESULT PsFatFsStorage_RecoverPath(const char *path) {
    return PsFatFsStorage_RecoverChecked(path, NULL);
}

static FRESULT PsFatFsStorage_RecoverChecked(const char *path, u8 *already_clean) {
    char temporary_path[PS_APP_ROM_PATH_MAX_CHARS];
    char backup_path[PS_APP_ROM_PATH_MAX_CHARS];
    char ready_path[PS_APP_ROM_PATH_MAX_CHARS];
    u8 primary_exists;
    u8 temporary_exists;
    u8 backup_exists;
    u8 ready_exists;
    u8 ready_valid;
    FRESULT fs_result;
    PsFatFsTxnRecoveryAction action;

    if (PsFatFsTxn_BuildSidecarPaths(path,
                                    temporary_path,
                                    sizeof(temporary_path),
                                    backup_path,
                                    sizeof(backup_path),
                                    ready_path,
                                    sizeof(ready_path)) == 0) {
        return FR_INVALID_NAME;
    }
    fs_result = PsFatFsStorage_GetPathPresence(path, &primary_exists);
    if (fs_result != FR_OK) return fs_result;
    fs_result = PsFatFsStorage_GetPathPresence(temporary_path, &temporary_exists);
    if (fs_result != FR_OK) return fs_result;
    fs_result = PsFatFsStorage_GetPathPresence(backup_path, &backup_exists);
    if (fs_result != FR_OK) return fs_result;
    fs_result = PsFatFsStorage_GetPathPresence(ready_path, &ready_exists);
    if (fs_result != FR_OK) return fs_result;
    if (already_clean != NULL)
        *already_clean = (u8)(!temporary_exists && !backup_exists && !ready_exists);

    ready_valid = 0U;
    if ((ready_exists != 0U) && (temporary_exists != 0U)) {
        fs_result = PsFatFsStorage_ValidateReadyMarker(temporary_path,
                                                       ready_path,
                                                       &ready_valid);
        if (fs_result != FR_OK) return fs_result;
    }
    action = PsFatFsTxn_SelectRecoveryAction(primary_exists,
                                             temporary_exists,
                                             backup_exists,
                                             (ready_exists == 0U) ? 0 :
                                             ((ready_valid != 0U) ? 1 : 2));
    switch (action) {
        case PS_FATFS_TXN_RECOVER_CLEAN_SIDECARS:
            fs_result = PsFatFsStorage_UnlinkIfPresent(temporary_path);
            if (fs_result == FR_OK) fs_result = PsFatFsStorage_UnlinkIfPresent(backup_path);
            if (fs_result == FR_OK) fs_result = PsFatFsStorage_UnlinkIfPresent(ready_path);
            return fs_result;
        case PS_FATFS_TXN_RECOVER_RESTORE_BACKUP:
            fs_result = f_rename(backup_path, path);
            if (fs_result != FR_OK) return fs_result;
            fs_result = PsFatFsStorage_UnlinkIfPresent(temporary_path);
            if (fs_result == FR_OK) fs_result = PsFatFsStorage_UnlinkIfPresent(ready_path);
            return fs_result;
        case PS_FATFS_TXN_RECOVER_PROMOTE_TEMP:
            fs_result = f_rename(temporary_path, path);
            if (fs_result != FR_OK) return fs_result;
            return PsFatFsStorage_UnlinkIfPresent(ready_path);
        case PS_FATFS_TXN_RECOVER_DISCARD_TEMP:
            fs_result = PsFatFsStorage_UnlinkIfPresent(temporary_path);
            if (fs_result == FR_OK) fs_result = PsFatFsStorage_UnlinkIfPresent(ready_path);
            return fs_result;
        case PS_FATFS_TXN_RECOVER_NONE:
        default:
            return FR_OK;
    }
}

static XStatus PsFatFsStorage_CopyPath(char *dst, size_t dst_size, const char *src) {
    size_t length;

    if ((dst == NULL) || (dst_size == 0U) || (src == NULL) || (*src == '\0')) {
        return XST_INVALID_PARAM;
    }
    length = strlen(src);
    if (length >= dst_size) {
        return XST_INVALID_PARAM;
    }
    memcpy(dst, src, length + 1U);
    return XST_SUCCESS;
}

static PsFatFsStorageRequest *PsFatFsStorage_AcquireRequest(void) {
    TickType_t wait_ticks;
    u32 idx;
    PsFatFsStorageRequest *request;

    if ((s_ps_fatfs_storage_queue == NULL) ||
        (s_ps_fatfs_storage_slots_lock == NULL)) {
        return NULL;
    }
    wait_ticks = PsAppTime_MsToTicksCeil(PS_APP_STORAGE_QUEUE_WAIT_MS);
    if (xSemaphoreTake(s_ps_fatfs_storage_slots_lock, wait_ticks) != pdTRUE) {
        return NULL;
    }
    request = NULL;
    for (idx = 0U; idx < PS_FATFS_STORAGE_SLOT_COUNT; ++idx) {
        if (s_ps_fatfs_storage_requests[idx].in_use == 0U) {
            request = &s_ps_fatfs_storage_requests[idx];
            request->epoch=media_epoch;
            request->serial=game_serial;
            request->in_use = 1U;
            break;
        }
    }
    (void)xSemaphoreGive(s_ps_fatfs_storage_slots_lock);
    if (request != NULL) {
        (void)xSemaphoreTake(request->completed, 0U);
        memset(&request->read_result, 0, sizeof(request->read_result));
        memset(&request->write_result, 0, sizeof(request->write_result));
        memset(&request->list_result, 0, sizeof(request->list_result));
        request->status = XST_FAILURE;
    }
    return request;
}

static void PsFatFsStorage_ReleaseRequest(PsFatFsStorageRequest *request) {
    if ((request == NULL) || (s_ps_fatfs_storage_slots_lock == NULL)) {
        return;
    }
    if (xSemaphoreTake(s_ps_fatfs_storage_slots_lock, portMAX_DELAY) == pdTRUE) {
        request->in_use = 0U;
        (void)xSemaphoreGive(s_ps_fatfs_storage_slots_lock);
    }
}

/* A queue entry owns its DMA target and never references a caller's stack.
 * A timed-out entry is reclaimed exclusively by the worker after I/O stops.
 * One large transfer at a time, plus small settings/state transactions. */
#define SMALL_IO (1024U*1024U)
typedef struct {
    PsFatFsStorageRequest io;
    u8 busy, detached, done;
} StorageLease;
static StorageLease leases[PS_FATFS_STORAGE_SLOT_COUNT+1];
static u8 small_io[PS_FATFS_STORAGE_SLOT_COUNT][SMALL_IO] __attribute__((aligned(64)));
static int reserve_recovery(void) {
    taskENTER_CRITICAL();
    int ok=!leases[PS_FATFS_STORAGE_SLOT_COUNT].busy;
    if (ok) leases[PS_FATFS_STORAGE_SLOT_COUNT].busy=1;
    taskEXIT_CRITICAL();
    return ok;
}
static void end_recovery(void) {
    taskENTER_CRITICAL();
    leases[PS_FATFS_STORAGE_SLOT_COUNT].busy=0;
    taskEXIT_CRITICAL();
}

static XStatus PsFatFsStorage_Submit(PsFatFsStorageRequest *request) {
    if (!request || !s_ps_fatfs_storage_queue) return XST_FAILURE;
    int read=request->op==PS_FATFS_STORAGE_OP_READ_EX || request->op==PS_FATFS_STORAGE_OP_READ_PREFIX;
    int write=request->op==PS_FATFS_STORAGE_OP_WRITE;
    u32 bytes=(read||write)?request->byte_count:0;
    if ((bytes && !request->address) || bytes>sizeof large_io) return XST_INVALID_PARAM;
    unsigned i=bytes>SMALL_IO ? PS_FATFS_STORAGE_SLOT_COUNT : 0;
    taskENTER_CRITICAL();
    unsigned end=bytes>SMALL_IO ? i+1 : PS_FATFS_STORAGE_SLOT_COUNT;
    while (i<end && leases[i].busy) i++;
    StorageLease *lease=i<end ? &leases[i] : NULL;
    if (lease) lease->busy=1;
    taskEXIT_CRITICAL();
    if (!lease) goto timeout;
    lease->detached=lease->done=0;
    PsFatFsStorageRequest *job=&lease->io;
    *job=*request;
    job->callback_ctx=job->list_ctx=NULL;
    job->read_callback=NULL;
    job->list_callback=NULL;
    job->address=(UINTPTR)(bytes>SMALL_IO ? large_io : small_io[i]);
    if (write && bytes) memcpy((void*)job->address,(const void*)request->address,bytes);
    if (xQueueSend(s_ps_fatfs_storage_queue,&job,PsAppTime_MsToTicksCeil(PS_APP_STORAGE_QUEUE_WAIT_MS))!=pdTRUE) {
        taskENTER_CRITICAL();
        lease->busy=0;
        taskEXIT_CRITICAL();
        goto timeout;
    }
    if (xSemaphoreTake(request->completed,PsAppTime_MsToTicksCeil(bytes>SMALL_IO?15000U:3000U))!=pdTRUE) {
        taskENTER_CRITICAL();
        int done=lease->done;
        if (!done) {
            lease->detached=1;
            if (game_epoch && game_epoch==request->epoch) media_fault=1;
        }
        taskEXIT_CRITICAL();
        if (!done) goto timeout;
        (void)xSemaphoreTake(request->completed,0);
    }
    request->status=job->status;
    request->deleted=job->deleted;
    request->list_result=job->list_result;
    request->read_result=job->read_result;
    request->read_result.dst_addr=request->address;
    request->write_result=job->write_result;
    request->write_result.src_addr=request->address;
    if (read && request->status==XST_SUCCESS) {
        u32 n=job->read_result.bytes_loaded;
        if (n>bytes) request->status=XST_FAILURE;
        else {
            u8 *dst=(u8*)request->address;
            XTime start,mid,finish;
            XTime_GetTime(&start);
            memcpy(dst,(void*)job->address,n);
            Xil_DCacheFlushRange((INTPTR)dst,n);
            XTime_GetTime(&mid);
            if (request->op==PS_FATFS_STORAGE_OP_READ_EX && request->read_callback) {
                for (u32 off=0;off<n;off+=PS_FATFS_STORAGE_READ_CHUNK_BYTES) {
                    u32 len=n-off;
                    if (len>PS_FATFS_STORAGE_READ_CHUNK_BYTES) len=PS_FATFS_STORAGE_READ_CHUNK_BYTES;
                    request->read_callback(dst+off,off,len,n,request->callback_ctx);
                }
            }
            XTime_GetTime(&finish);
            request->read_result.cache_ticks+=mid-start;
            request->read_result.callback_ticks+=finish-mid;
        }
    }
    taskENTER_CRITICAL();
    lease->busy=0;
    taskEXIT_CRITICAL();
    return request->status;
timeout:
    request->read_result.fs_result=request->write_result.fs_result=request->list_result.fs_result=FR_TIMEOUT;
    request->list_result.entries_visited=0;
    request->deleted=0;
    return XST_FAILURE;
}

static XStatus PsFatFsStorage_Execute(PsFatFsStorageRequest *request);
static void StorageDispatch(PsFatFsStorageRequest *job) {
    StorageLease *lease=(StorageLease*)job; /* first member */
    taskENTER_CRITICAL();
    int cancelled=lease->detached;
    taskEXIT_CRITICAL();
    if (!cancelled) (void)PsFatFsStorage_Execute(job);
    taskENTER_CRITICAL();
    if (lease->detached) lease->busy=0;
    else {
        lease->done=1;
        (void)xSemaphoreGive(job->completed);
    }
    taskEXIT_CRITICAL();
}

static u8 PsFatFsStorage_CaptureListEntry(const char *name,
                                            const char *full_path,
                                            u8 is_dir,
                                            u32 size_bytes,
                                            void *user_ctx) {
    PsFatFsStorageCapturedEntry *entry;
    size_t path_len;

    (void)name;
    (void)user_ctx;
    if ((full_path == NULL) ||
        (s_ps_fatfs_storage_list_count >= PS_FATFS_STORAGE_LIST_MAX_ENTRIES)) {
        return 0U;
    }
    path_len = strlen(full_path);
    if (path_len >= sizeof(s_ps_fatfs_storage_list_entries[0].full_path)) {
        return 1U;
    }
    entry = &s_ps_fatfs_storage_list_entries[s_ps_fatfs_storage_list_count++];
    memcpy(entry->full_path, full_path, path_len + 1U);
    entry->is_dir = is_dir;
    entry->size_bytes = size_bytes;
    return (s_ps_fatfs_storage_list_count < PS_FATFS_STORAGE_LIST_MAX_ENTRIES) ? 1U : 0U;
}

static XStatus PsFatFsStorage_Execute(PsFatFsStorageRequest *request) {
    if (request == NULL) {
        return XST_INVALID_PARAM;
    }
    const int mutation=request->op==PS_FATFS_STORAGE_OP_WRITE ||
        request->op==PS_FATFS_STORAGE_OP_DELETE || request->op==PS_FATFS_STORAGE_OP_ENSURE_DIR;
    if (!MediaObserve() || request->serial!=game_serial || request->epoch!=media_epoch || (game_epoch && game_epoch!=media_epoch) ||
        (mutation && game_epoch && media_fault)) {
        request->status=XST_FAILURE;
        request->read_result.fs_result=FR_NOT_READY;
        request->write_result.fs_result=FR_NOT_READY;
        request->list_result.fs_result=FR_NOT_READY;
        return XST_FAILURE;
    }
    switch (request->op) {
        case PS_FATFS_STORAGE_OP_READ_EX:
            request->status = PsFatFsStorage_ReadFileToMemoryExImpl(request->path,
                                                                     request->address,
                                                                     request->byte_count,
                                                                     &request->read_result,
                                                                     request->read_callback,
                                                                     request->callback_ctx);
            break;
        case PS_FATFS_STORAGE_OP_READ_PREFIX:
            request->status = PsFatFsStorage_ReadFilePrefixImpl(request->path,
                                                                 request->address,
                                                                 request->byte_count,
                                                                 &request->read_result);
            break;
        case PS_FATFS_STORAGE_OP_WRITE:
            request->status = PsFatFsStorage_WriteMemoryToFileImpl(request->path,
                                                                    request->address,
                                                                    request->byte_count,
                                                                    &request->write_result);
            break;
        case PS_FATFS_STORAGE_OP_DELETE:
            request->deleted = 0U;
            request->status = PsFatFsStorage_DeleteFileIfExistsImpl(request->path, &request->deleted);
            break;
        case PS_FATFS_STORAGE_OP_ENSURE_DIR:
            request->status = PsFatFsStorage_EnsureDirectoryImpl(request->path);
            break;
        case PS_FATFS_STORAGE_OP_LIST_EX:
            s_ps_fatfs_storage_list_count = 0U;
            request->status = PsFatFsStorage_ListDirectoryExImpl(request->path,
                                                                  PsFatFsStorage_CaptureListEntry,
                                                                  NULL,
                                                                  &request->list_result);
            break;
        default:
            request->status = XST_INVALID_PARAM;
            break;
    }
    if (request->status != XST_SUCCESS &&
        !((request->op == PS_FATFS_STORAGE_OP_READ_EX ||
           request->op == PS_FATFS_STORAGE_OP_READ_PREFIX) &&
          (request->read_result.fs_result == FR_NO_FILE ||
           request->read_result.fs_result == FR_NO_PATH))) {
        s_ps_volume_checked = 0U;
    }
    if (!MediaObserve() || request->epoch!=media_epoch) request->status=XST_FAILURE;
    if (game_epoch && request->op==PS_FATFS_STORAGE_OP_WRITE && request->status!=XST_SUCCESS &&
        (request->write_result.fs_result==FR_DISK_ERR ||
         request->write_result.fs_result==FR_NOT_READY ||
         (strncmp(request->path,PS_APP_SAVE_SD_DIR "/protected/",sizeof(PS_APP_SAVE_SD_DIR "/protected/")-1) &&
          strncmp(request->path,"0:/GBA/library/",sizeof("0:/GBA/library/")-1))))
        media_fault=1;
    TrackGameFile(request);
    XStatus completed_status = request->status;
    return completed_status;
}

static void PsFatFsStorage_CleanupInit(void) {
    u32 idx;
    for (idx = 0U; idx < PS_FATFS_STORAGE_SLOT_COUNT; ++idx) {
        if (s_ps_fatfs_storage_requests[idx].completed != NULL) {
            (void)vSemaphoreDelete(s_ps_fatfs_storage_requests[idx].completed);
            s_ps_fatfs_storage_requests[idx].completed = NULL;
        }
    }
    if (s_ps_fatfs_storage_list_lock != NULL) {
        (void)vSemaphoreDelete(s_ps_fatfs_storage_list_lock);
        s_ps_fatfs_storage_list_lock = NULL;
    }
    if (s_ps_fatfs_storage_slots_lock != NULL) {
        (void)vSemaphoreDelete(s_ps_fatfs_storage_slots_lock);
        s_ps_fatfs_storage_slots_lock = NULL;
    }
    if (s_ps_fatfs_storage_queue != NULL) {
        vQueueDelete(s_ps_fatfs_storage_queue);
        s_ps_fatfs_storage_queue = NULL;
    }
    s_ps_fatfs_storage_owner = NULL;
}

XStatus PsFatFsStorage_Init(void) {
    BaseType_t task_status;
    u32 idx;

    if (s_ps_fatfs_storage_queue != NULL) {
        return XST_SUCCESS;
    }
    if (xTaskGetSchedulerState() == taskSCHEDULER_RUNNING) {
        return XST_FAILURE;
    }

    s_ps_fatfs_storage_queue = xQueueCreate(PS_APP_STORAGE_QUEUE_DEPTH,
                                             sizeof(PsFatFsStorageRequest *));
    s_ps_fatfs_storage_slots_lock = xSemaphoreCreateMutex();
    s_ps_fatfs_storage_list_lock = xSemaphoreCreateMutex();
    if ((s_ps_fatfs_storage_queue == NULL) ||
        (s_ps_fatfs_storage_slots_lock == NULL) ||
        (s_ps_fatfs_storage_list_lock == NULL)) {
        PsFatFsStorage_CleanupInit();
        return XST_FAILURE;
    }
    for (idx = 0U; idx < PS_FATFS_STORAGE_SLOT_COUNT; ++idx) {
        s_ps_fatfs_storage_requests[idx].completed = xSemaphoreCreateBinary();
        if (s_ps_fatfs_storage_requests[idx].completed == NULL) {
            PsFatFsStorage_CleanupInit();
            return XST_FAILURE;
        }
        s_ps_fatfs_storage_requests[idx].in_use = 0U;
    }

    task_status = xTaskCreate(PsFatFsStorage_Task,
                              "store",
                              PS_APP_STORAGE_TASK_STACK_WORDS,
                              NULL,
                              PS_APP_STORAGE_TASK_PRIORITY,
                              &s_ps_fatfs_storage_owner);
    if (task_status != pdPASS) {
        PsFatFsStorage_CleanupInit();
        return XST_FAILURE;
    }
    return XST_SUCCESS;
}

/* UI supplies a static staging array, never a caller stack address. One owner
 * walks up to 32 entries per slice. Foreground saves preempt between slices. */
typedef struct {
    DIR dir[17];
    char path[PS_APP_ROM_PATH_MAX_CHARS];
    unsigned end[17], depth, opened, epoch;
    PsFatFsStorageListEntryCallback accept;
    void *data;
    PsFatFsStorageListResult result;
    unsigned state;
} LibraryWalk;
static LibraryWalk walk;

/* No UI pointer survives a request. Discard stale results after a selection
 * change or rescan, even when the new medium uses the same filename. */
static struct {
    char path[PS_APP_ROM_PATH_MAX_CHARS];
    u8 bytes[192];
    unsigned phase, valid, discard;
} preview;

void PsLibrary_InvalidatePreview(void) {
    taskENTER_CRITICAL();
    if (preview.phase==2) preview.discard=1;
    else preview.phase=0;
    taskEXIT_CRITICAL();
}

int PsLibrary_PreviewReady(void) {
    taskENTER_CRITICAL();
    int ready=preview.phase==3;
    taskEXIT_CRITICAL();
    return ready;
}

int PsLibrary_Preview(const char *path,u8 *header,u32 length) {
    if (!path || !header || length!=sizeof preview.bytes || strlen(path)>=sizeof preview.path) return -1;
    int rc=0;
    taskENTER_CRITICAL();
    if (preview.phase==3) {
        preview.phase=0;
        if (!strcmp(preview.path,path)) {
            if (preview.valid) memcpy(header,preview.bytes,length);
            rc=preview.valid ? 1 : -1;
        }
    }
    if (!rc && preview.phase!=2) {
        strcpy(preview.path,path);
        preview.phase=1;
    }
    taskEXIT_CRITICAL();
    return rc;
}

static void PreviewStep(void) {
    taskENTER_CRITICAL();
    int run=preview.phase==1;
    if (run) { preview.phase=2; preview.discard=0; }
    taskEXIT_CRITICAL();
    if (!run) return;
    PsFatFsStorageReadResult out={0};
    int ok=PsFatFsStorage_ReadFilePrefixImpl(preview.path,(UINTPTR)preview.bytes,
                sizeof preview.bytes,&out)==XST_SUCCESS && out.bytes_loaded>=0xb2;
    taskENTER_CRITICAL();
    preview.valid=ok;
    preview.phase=preview.discard ? 0 : 3;
    taskEXIT_CRITICAL();
}

int PsLibrary_Start(PsFatFsStorageListEntryCallback cb, void *data) {
    int ok=0;
    taskENTER_CRITICAL();
    if (!walk.state && cb && data) {
        walk.accept=cb;
        walk.data=data;
        walk.state=1;
        ok=1;
    }
    taskEXIT_CRITICAL();
    return ok;
}

int PsLibrary_Poll(PsFatFsStorageListResult *out) {
    int done=0;
    taskENTER_CRITICAL();
    if (walk.state==3) {
        *out=walk.result;
        walk.state=0;
        done=1;
    }
    taskEXIT_CRITICAL();
    return done;
}

static void LibraryFinish(FRESULT rc) {
    while (walk.opened) {
        FRESULT close_rc=f_closedir(&walk.dir[--walk.opened]);
        if (rc==FR_OK) rc=close_rc;
    }
    walk.result.fs_result=rc;
    taskENTER_CRITICAL();
    walk.state=3;
    taskEXIT_CRITICAL();
}

static int LibraryStep(void) {
    taskENTER_CRITICAL();
    unsigned phase=walk.state;
    if (phase==1) walk.state=2;
    taskEXIT_CRITICAL();
    if (phase!=1 && phase!=2) return 0;
    if (phase==1) {
        walk.result=(PsFatFsStorageListResult){0};
        walk.depth=0;
        walk.epoch=media_epoch;
        strcpy(walk.path,PS_APP_GAMES_SD_DIR);
        walk.end[0]=strlen(walk.path);
        FRESULT rc=PsFatFsStorage_Mount();
        if (rc==FR_OK) {
            (void)PsSettings_Init();
            PsLibrary_MetaLoad();
            rc=f_opendir(&walk.dir[0],walk.path);
        }
        if (rc!=FR_OK) { LibraryFinish(rc); return 0; }
        walk.epoch=media_epoch;
        walk.opened=1;
    }
    for (unsigned i=0;i<32;i++) {
        if (!MediaObserve() || walk.epoch!=media_epoch) { LibraryFinish(FR_NOT_READY); return 0; }
        FILINFO fi;
        unsigned d=walk.depth;
        FRESULT rc=f_readdir(&walk.dir[d],&fi);
        if (rc!=FR_OK) { LibraryFinish(rc); return 0; }
        if (!fi.fname[0]) {
            rc=f_closedir(&walk.dir[d]);
            walk.opened--;
            if (!d || rc!=FR_OK) { LibraryFinish(rc); return 0; }
            walk.depth--;
            continue;
        }
        if (++walk.result.entries_visited>262144u) { LibraryFinish(FR_INT_ERR); return 0; }
        if (!strcmp(fi.fname,".") || !strcmp(fi.fname,"..")) continue;
        unsigned n=walk.end[d];
        size_t len=strlen(fi.fname);
        if (n+len+2>sizeof walk.path) { walk.result.entries_skipped_long++; continue; }
        walk.path[n]='/';
        memcpy(walk.path+n+1,fi.fname,len+1);
        if (fi.fattrib&AM_DIR) {
            if (d==16) { walk.result.entries_skipped_long++; continue; }
            rc=f_opendir(&walk.dir[d+1],walk.path);
            if (rc!=FR_OK) { LibraryFinish(rc); return 0; }
            walk.opened++;
            for (unsigned j=0;j<=d;j++) {
                if (walk.dir[j].obj.sclust==walk.dir[d+1].obj.sclust) {
                    LibraryFinish(FR_INT_ERR);
                    return 0;
                }
            }
            walk.end[++walk.depth]=n+1+len;
        } else if (fi.fsize && fi.fsize<=PS_APP_GBA_ROM_REGION_MAX_BYTES &&
                   !walk.accept(fi.fname,walk.path,0,(u32)fi.fsize,walk.data)) {
            LibraryFinish(FR_OK);
            return 0;
        }
    }
    return 1;
}

void PsFatFsStorage_Task(void *arg) {
    PsFatFsStorageRequest *request;

    (void)arg;
    s_ps_fatfs_storage_owner = xTaskGetCurrentTaskHandle();
    for (;;) {
        (void)MediaObserve();
        RecoverGameCard();
        if (xQueueReceive(s_ps_fatfs_storage_queue,
                          &request,
                          PsAppTime_MsToTicksCeil(20U)) == pdTRUE) {
            StorageDispatch(request);
        } else {
            PreviewStep();
            PsLibrary_MetaService();
            while (LibraryStep() && !uxQueueMessagesWaiting(s_ps_fatfs_storage_queue))
                vTaskDelay(1);
        }
    }
}

static XStatus PsFatFsStorage_RunOrSubmit(PsFatFsStorageRequest *request) {
    if (xTaskGetSchedulerState() != taskSCHEDULER_RUNNING) {
        return PsFatFsStorage_Execute(request);
    }
    if (xTaskGetCurrentTaskHandle() == s_ps_fatfs_storage_owner) {
        return PsFatFsStorage_Execute(request);
    }
    return PsFatFsStorage_Submit(request);
}

XStatus PsFatFsStorage_ReadFileToMemoryEx(const char *path,
                                         UINTPTR dst_addr,
                                         u32 capacity_bytes,
                                         PsFatFsStorageReadResult *result_out,
                                         PsFatFsStorageReadChunkCallback chunk_callback,
                                         void *user_ctx) {
    PsFatFsStorageRequest *request;
    XStatus status;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->dst_addr = dst_addr;
    }
    if ((capacity_bytes == 0U) ||
        (capacity_bytes > PS_APP_GBA_ROM_REGION_MAX_BYTES) ||
        (path == NULL) || (*path == '\0') ||
        (strlen(path) >= PS_APP_ROM_PATH_MAX_CHARS)) {
        if (result_out != NULL) result_out->fs_result = FR_INVALID_PARAMETER;
        return XST_INVALID_PARAM;
    }
    request = PsFatFsStorage_AcquireRequest();
    if (request == NULL) {
        if (result_out != NULL) {
            result_out->fs_result = FR_TIMEOUT;
        }
        return XST_FAILURE;
    }
    request->op = PS_FATFS_STORAGE_OP_READ_EX;
    status = PsFatFsStorage_CopyPath(request->path, sizeof(request->path), path);
    request->address = dst_addr;
    request->byte_count = capacity_bytes;
    request->read_callback = chunk_callback;
    request->callback_ctx = user_ctx;
    if (status == XST_SUCCESS) {
        status = PsFatFsStorage_RunOrSubmit(request);
    }
    if (result_out != NULL) {
        *result_out = request->read_result;
    }
    PsFatFsStorage_ReleaseRequest(request);
    return status;
}

XStatus PsFatFsStorage_ReadFileToMemory(const char *path,
                                       UINTPTR dst_addr,
                                       u32 capacity_bytes,
                                       PsFatFsStorageReadResult *result_out) {
    return PsFatFsStorage_ReadFileToMemoryEx(path,
                                             dst_addr,
                                             capacity_bytes,
                                             result_out,
                                             NULL,
                                             NULL);
}

XStatus PsFatFsStorage_ReadFilePrefix(const char *path,
                                      UINTPTR dst_addr,
                                      u32 max_bytes,
                                      PsFatFsStorageReadResult *result_out) {
    PsFatFsStorageRequest *request;
    XStatus status;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->dst_addr = dst_addr;
    }
    if ((max_bytes == 0U) ||
        (max_bytes > PS_APP_GBA_ROM_REGION_MAX_BYTES) ||
        (path == NULL) || (*path == '\0')) {
        return XST_INVALID_PARAM;
    }
    request = PsFatFsStorage_AcquireRequest();
    if (request == NULL) {
        if (result_out != NULL) result_out->fs_result = FR_TIMEOUT;
        return XST_FAILURE;
    }
    request->op = PS_FATFS_STORAGE_OP_READ_PREFIX;
    status = PsFatFsStorage_CopyPath(request->path, sizeof(request->path), path);
    request->address = dst_addr;
    request->byte_count = max_bytes;
    if (status == XST_SUCCESS) status = PsFatFsStorage_RunOrSubmit(request);
    if (result_out != NULL) *result_out = request->read_result;
    PsFatFsStorage_ReleaseRequest(request);
    return status;
}

XStatus PsFatFsStorage_WriteMemoryToFile(const char *path,
                                        UINTPTR src_addr,
                                        u32 bytes_to_write,
                                        PsFatFsStorageWriteResult *result_out) {
    PsFatFsStorageRequest *request;
    XStatus status;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->src_addr = src_addr;
    }
    if ((bytes_to_write == 0U) || (path == NULL) || (*path == '\0')) {
        return XST_INVALID_PARAM;
    }
    request = PsFatFsStorage_AcquireRequest();
    if (request == NULL) {
        if (result_out != NULL) result_out->fs_result = FR_TIMEOUT;
        return XST_FAILURE;
    }
    request->op = PS_FATFS_STORAGE_OP_WRITE;
    status = PsFatFsStorage_CopyPath(request->path, sizeof(request->path), path);
    request->address = src_addr;
    request->byte_count = bytes_to_write;
    if (status == XST_SUCCESS) status = PsFatFsStorage_RunOrSubmit(request);
    if (result_out != NULL) *result_out = request->write_result;
    PsFatFsStorage_ReleaseRequest(request);
    return status;
}

XStatus PsFatFsStorage_DeleteFileIfExists(const char *path, u8 *deleted_out) {
    PsFatFsStorageRequest *request;
    XStatus status;

    if (deleted_out != NULL) *deleted_out = 0U;
    if ((path == NULL) || (*path == '\0')) return XST_INVALID_PARAM;
    request = PsFatFsStorage_AcquireRequest();
    if (request == NULL) return XST_FAILURE;
    request->op = PS_FATFS_STORAGE_OP_DELETE;
    status = PsFatFsStorage_CopyPath(request->path, sizeof(request->path), path);
    if (status == XST_SUCCESS) status = PsFatFsStorage_RunOrSubmit(request);
    if (deleted_out != NULL) *deleted_out = request->deleted;
    PsFatFsStorage_ReleaseRequest(request);
    return status;
}

XStatus PsFatFsStorage_EnsureDirectory(const char *path) {
    PsFatFsStorageRequest *request;
    XStatus status;

    if ((path == NULL) || (*path == '\0')) return XST_INVALID_PARAM;
    request = PsFatFsStorage_AcquireRequest();
    if (request == NULL) return XST_FAILURE;
    request->op = PS_FATFS_STORAGE_OP_ENSURE_DIR;
    status = PsFatFsStorage_CopyPath(request->path, sizeof(request->path), path);
    if (status == XST_SUCCESS) status = PsFatFsStorage_RunOrSubmit(request);
    PsFatFsStorage_ReleaseRequest(request);
    return status;
}

XStatus PsFatFsStorage_ListDirectoryEx(const char *path,
                                     PsFatFsStorageListEntryCallback callback,
                                     void *user_ctx,
                                     PsFatFsStorageListResult *result_out) {
    PsFatFsStorageRequest *request;
    XStatus status;
    TickType_t wait_ticks;
    u32 idx;
    u32 entries_to_deliver;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->fs_result = FR_INVALID_PARAMETER;
    }
    if ((path == NULL) || (*path == '\0')) return XST_INVALID_PARAM;

    if ((xTaskGetSchedulerState() != taskSCHEDULER_RUNNING) ||
        (xTaskGetCurrentTaskHandle() == s_ps_fatfs_storage_owner)) {
        return PsFatFsStorage_ListDirectoryExImpl(path, callback, user_ctx, result_out);
    }
    if (s_ps_fatfs_storage_list_lock == NULL) return XST_FAILURE;
    wait_ticks = PsAppTime_MsToTicksCeil(PS_APP_STORAGE_QUEUE_WAIT_MS);
    if (xSemaphoreTake(s_ps_fatfs_storage_list_lock, wait_ticks) != pdTRUE) {
        if (result_out != NULL) result_out->fs_result = FR_TIMEOUT;
        return XST_FAILURE;
    }

    request = PsFatFsStorage_AcquireRequest();
    if (request == NULL) {
        (void)xSemaphoreGive(s_ps_fatfs_storage_list_lock);
        if (result_out != NULL) result_out->fs_result = FR_TIMEOUT;
        return XST_FAILURE;
    }
    request->op = PS_FATFS_STORAGE_OP_LIST_EX;
    status = PsFatFsStorage_CopyPath(request->path, sizeof(request->path), path);
    request->list_callback = callback;
    request->list_ctx = user_ctx;
    if (status == XST_SUCCESS) status = PsFatFsStorage_Submit(request);
    if (result_out != NULL) *result_out = request->list_result;

    entries_to_deliver = request->list_result.entries_visited;
    if (entries_to_deliver && entries_to_deliver > s_ps_fatfs_storage_list_count) {
        entries_to_deliver = s_ps_fatfs_storage_list_count;
    }
    if (callback != NULL) {
        u32 callbacks_delivered = 0U;
        u8 callback_stopped = 0U;
        for (idx = 0U; idx < entries_to_deliver; ++idx) {
            const PsFatFsStorageCapturedEntry *entry = &s_ps_fatfs_storage_list_entries[idx];
            const char *name = entry->full_path;
            const char *slash = strrchr(entry->full_path, '/');
            const char *backslash = strrchr(entry->full_path, '\\');
            if ((backslash != NULL) && ((slash == NULL) || (backslash > slash))) {
                slash = backslash;
            }
            if (slash != NULL) name = slash + 1;
            callbacks_delivered++;
            if (callback(name,
                         entry->full_path,
                         entry->is_dir,
                         entry->size_bytes,
                         user_ctx) == 0U) {
                callback_stopped = 1U;
                break;
            }
        }
        if ((callback_stopped != 0U) && (result_out != NULL)) {
            result_out->entries_visited = callbacks_delivered;
        }
    }
    PsFatFsStorage_ReleaseRequest(request);
    (void)xSemaphoreGive(s_ps_fatfs_storage_list_lock);
    return status;
}

const char *PsFatFsStorage_StrError(FRESULT result) {
    switch (result) {
        case FR_OK: return "ok";
        case FR_DISK_ERR: return "disk_err";
        case FR_INT_ERR: return "int_err";
        case FR_NOT_READY: return "not_ready";
        case FR_NO_FILE: return "no_file";
        case FR_NO_PATH: return "no_path";
        case FR_INVALID_NAME: return "invalid_name";
        case FR_DENIED: return "denied";
        case FR_EXIST: return "exist";
        case FR_INVALID_OBJECT: return "invalid_object";
        case FR_WRITE_PROTECTED: return "write_protected";
        case FR_INVALID_DRIVE: return "invalid_drive";
        case FR_NOT_ENABLED: return "not_enabled";
        case FR_NO_FILESYSTEM: return "no_filesystem";
        case FR_MKFS_ABORTED: return "mkfs_aborted";
        case FR_TIMEOUT: return "timeout";
        case FR_LOCKED: return "locked";
        case FR_NOT_ENOUGH_CORE: return "no_core";
        case FR_TOO_MANY_OPEN_FILES: return "too_many_open";
        case FR_INVALID_PARAMETER: return "invalid_param";
        default: return "unknown";
    }
}

static XStatus PsFatFsStorage_ReadFileToMemoryExImpl(const char *path,
                                         UINTPTR dst_addr,
                                         u32 capacity_bytes,
                                         PsFatFsStorageReadResult *result_out,
                                         PsFatFsStorageReadChunkCallback chunk_callback,
                                         void *user_ctx) {
    FIL file;
    FRESULT fs_result;
    FSIZE_t file_size;
    UINT bytes_read;
    u8 *dst_ptr;
    u32 offset;
    XStatus status;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->dst_addr = dst_addr;
    }

    if ((path == NULL) || (*path == '\0') || (capacity_bytes == 0U)) {
        return XST_INVALID_PARAM;
    }

    status = XST_FAILURE;
    dst_ptr = (u8 *)dst_addr;
    offset = 0U;
    memset(&file, 0, sizeof(file));

    fs_result = PsFatFsStorage_Mount();
    if (fs_result == FR_OK) {
        fs_result = PsFatFsStorage_RecoverPath(path);
        if (fs_result == FR_NO_FILE) fs_result = FR_INT_ERR;
    }
    if (result_out != NULL) {
        result_out->fs_result = fs_result;
    }
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    fs_result = f_open(&file, path, FA_READ);
    if (result_out != NULL) {
        result_out->fs_result = fs_result;
    }
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    file_size = f_size(&file);
    if ((file_size == 0U) || (file_size > (FSIZE_t)capacity_bytes)) {
        fs_result = PsFatFsStorage_CloseFile(&file, FR_INVALID_PARAMETER);
        if (result_out != NULL) result_out->fs_result = fs_result;
        goto cleanup;
    }

    if ((chunk_callback && dst_addr == PS_APP_GBA_ROM_REGION_BASE_ADDR) || dst_addr==(UINTPTR)large_io) {
        const UINTPTR base = XPAR_XSDPS_0_BASEADDR;
        const u32 hc = Xil_In8(base + XSDPS_HOST_CTRL1_OFFSET);
        const u32 clk = Xil_In16(base + XSDPS_CLK_CTRL_OFFSET);
        const u32 div = (clk >> 8) | ((clk & 0xc0U) << 2);
        PsLog_Event("storage", PS_LOG_INFO,
            "[SDMODE] hc=%x clk=%x bits=%u hs=%u hz=%u cluster_sectors=%u trim=%u\r\n",
            hc, clk, (hc & XSDPS_HC_WIDTH_MASK) ? 4U : 1U,
            !!(hc & XSDPS_HC_SPEED_MASK), XPAR_XSDPS_0_SDIO_CLK_FREQ_HZ / (div ? 2U*div : 1U),
            (unsigned)file.obj.fs->csize, (unsigned)FF_USE_TRIM);
    }
    while (offset < (u32)file_size) {
        u32 chunk_bytes;

        chunk_bytes = (u32)file_size - offset;
        if (chunk_bytes > PS_FATFS_STORAGE_READ_CHUNK_BYTES) {
            chunk_bytes = PS_FATFS_STORAGE_READ_CHUNK_BYTES;
        }

        bytes_read = 0U;
        XTime start, read_end, cache_end, end;
        XTime_GetTime(&start);
        fs_result = f_read(&file, &dst_ptr[offset], chunk_bytes, &bytes_read);
        XTime_GetTime(&read_end);
        if (result_out != NULL) {
            result_out->fs_result = fs_result;
        }
        if ((fs_result != FR_OK) || (bytes_read != chunk_bytes)) {
            if (fs_result == FR_OK) fs_result = FR_DISK_ERR;
            fs_result = PsFatFsStorage_CloseFile(&file, fs_result);
            if (result_out != NULL) result_out->fs_result = fs_result;
            goto cleanup;
        }

        Xil_DCacheFlushRange((INTPTR)&dst_ptr[offset], bytes_read);
        XTime_GetTime(&cache_end);
        if (chunk_callback != NULL) {
            chunk_callback(&dst_ptr[offset],
                           offset,
                           bytes_read,
                           (u32)file_size,
                           user_ctx);
        }
        XTime_GetTime(&end);
        if (result_out != NULL) {
            result_out->read_ticks += read_end - start;
            result_out->cache_ticks += cache_end - read_end;
            result_out->callback_ticks += end - cache_end;
        }
        offset += bytes_read;
    }

    fs_result = PsFatFsStorage_CloseFile(&file, FR_OK);
    if (result_out != NULL) result_out->fs_result = fs_result;
    if (fs_result != FR_OK) goto cleanup;

    if (result_out != NULL) {
        result_out->bytes_loaded = (u32)file_size;
        result_out->fs_result = FR_OK;
    }
    status = XST_SUCCESS;

cleanup:
    return status;
}

static XStatus PsFatFsStorage_ReadFilePrefixImpl(const char *path,
                                      UINTPTR dst_addr,
                                      u32 max_bytes,
                                      PsFatFsStorageReadResult *result_out) {
    FIL file;
    FRESULT fs_result;
    FSIZE_t file_size;
    UINT bytes_read;
    u32 read_bytes;
    XStatus status;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->dst_addr = dst_addr;
    }

    if ((path == NULL) || (*path == '\0') || (max_bytes == 0U)) {
        return XST_INVALID_PARAM;
    }

    status = XST_FAILURE;
    memset(&file, 0, sizeof(file));

    fs_result = PsFatFsStorage_Mount();
    if (fs_result == FR_OK) {
        fs_result = PsFatFsStorage_RecoverPath(path);
        if (fs_result == FR_NO_FILE) fs_result = FR_INT_ERR;
    }
    if (result_out != NULL) {
        result_out->fs_result = fs_result;
    }
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    fs_result = f_open(&file, path, FA_READ);
    if (result_out != NULL) {
        result_out->fs_result = fs_result;
    }
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    file_size = f_size(&file);
    read_bytes = (file_size < (FSIZE_t)max_bytes) ? (u32)file_size : max_bytes;
    if (read_bytes == 0U) {
        fs_result = PsFatFsStorage_CloseFile(&file, FR_INVALID_PARAMETER);
        if (result_out != NULL) result_out->fs_result = fs_result;
        goto cleanup;
    }

    bytes_read = 0U;
    fs_result = f_read(&file, (void *)dst_addr, read_bytes, &bytes_read);
    if ((fs_result == FR_OK) && (bytes_read != read_bytes)) {
        fs_result = FR_DISK_ERR;
    }
    fs_result = PsFatFsStorage_CloseFile(&file, fs_result);
    if (result_out != NULL) result_out->fs_result = fs_result;
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    Xil_DCacheFlushRange((INTPTR)dst_addr, bytes_read);
    if (result_out != NULL) {
        result_out->bytes_loaded = bytes_read;
        result_out->fs_result = FR_OK;
    }
    status = XST_SUCCESS;

cleanup:
    return status;
}


static XStatus PsFatFsStorage_DeleteFileIfExistsImpl(const char *path, u8 *deleted_out) {
    FRESULT fs_result;
    XStatus status;

    if (deleted_out != NULL) {
        *deleted_out = 0U;
    }
    if ((path == NULL) || (*path == '\0')) {
        return XST_INVALID_PARAM;
    }

    status = XST_FAILURE;
    fs_result = PsFatFsStorage_Mount();
    if (fs_result == FR_OK) {
        fs_result = PsFatFsStorage_RecoverPath(path);
    }
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    /* 刻意不做 f_stat 预检查：
     * 1) f_unlink 本身就能给出“文件不存在/路径不存在”的结果；
     * 2) 少一次 FatFs API 交互，缩短临界区；
     * 3) 历史上在高压并发路径里，f_stat 额外分支更容易放大异常。 */
    fs_result = f_unlink(path);
    if ((fs_result == FR_NO_FILE) || (fs_result == FR_NO_PATH)) {
        status = XST_SUCCESS;
        goto cleanup;
    }
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    if (deleted_out != NULL) {
        *deleted_out = 1U;
    }
    status = XST_SUCCESS;

cleanup:
    return status;
}

static XStatus PsFatFsStorage_EnsureDirectoryImpl(const char *path) {
    DIR dir;
    FRESULT fs_result;
    XStatus status;

    if ((path == NULL) || (*path == '\0')) {
        return XST_INVALID_PARAM;
    }

    status = XST_FAILURE;

    fs_result = PsFatFsStorage_Mount();
    if (fs_result != FR_OK) {
        goto cleanup;
    }

    /* 目录存在性同样不走 f_stat：
     * 直接 f_opendir 检查最简路径，必要时再 mkdir。 */
    memset(&dir, 0, sizeof(dir));
    fs_result = f_opendir(&dir, path);
    if (fs_result == FR_OK) {
        fs_result = f_closedir(&dir);
        status = (fs_result == FR_OK) ? XST_SUCCESS : XST_FAILURE;
        goto cleanup;
    }
    if ((fs_result != FR_NO_FILE) && (fs_result != FR_NO_PATH)) {
        goto cleanup;
    }

    fs_result = f_mkdir(path);
    if ((fs_result == FR_OK) || (fs_result == FR_EXIST)) {
        status = XST_SUCCESS;
        goto cleanup;
    }

cleanup:
    return status;
}

XStatus PsFatFsStorage_ListDirectory(const char *path,
                                     PsFatFsStorageListEntryCallback callback,
                                     void *user_ctx) {
    return PsFatFsStorage_ListDirectoryEx(path, callback, user_ctx, NULL);
}

static XStatus PsFatFsStorage_ListDirectoryExImpl(const char *path,
                                       PsFatFsStorageListEntryCallback callback,
                                       void *user_ctx,
                                       PsFatFsStorageListResult *result_out) {
    DIR dir;
    FILINFO info;
    FRESULT fs_result;
    XStatus status;
    size_t base_len;
    u8 need_separator;
    u32 visited_count;
    u32 skipped_long_count;
    u8 scan_attempt;
    u8 did_retry_after_empty;
    u8 did_media_reinit_after_empty;
    DSTATUS disk_status;
    int if_sd;
    int if_ram;

    if ((path == NULL) || (*path == '\0')) {
        return XST_INVALID_PARAM;
    }

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->fs_result = FR_INVALID_PARAMETER;
    }

    status = XST_FAILURE;
    fs_result = FR_OK;
    visited_count = 0U;
    skipped_long_count = 0U;
    scan_attempt = 0U;
    did_retry_after_empty = 0U;
    did_media_reinit_after_empty = 0U;
    disk_status = 0U;
    if_sd = 0;
    if_ram = 0;

#ifdef FILE_SYSTEM_INTERFACE_SD
    if_sd = 1;
#endif
#ifdef FILE_SYSTEM_INTERFACE_RAM
    if_ram = 1;
#endif

    if (s_ps_fatfs_list_cfg_logged == 0U) {
        s_ps_fatfs_list_cfg_logged = 1U;
        /* 启动后首次扫描打印一次 FatFs 关键配置，便于现场定位：
         * - lfn: 是否启用长文件名
         * - cp:  代码页
         * - unicode: 2 表示路径 API 为 UTF-8，中文 ROM 名可原样传递
         * - if_sd/if_ram: 当前启用的底层介质接口
         * - FILINFO/DIR 大小：可快速判断编译配置是否一致 */
        PsLog_Event("storage", PS_LOG_DEBUG, "[FATFS] list cfg lfn=%d unicode=%d cp=%d if_sd=%d if_ram=%d filinfo=%u dir=%u\r\n",
                   (int)FF_USE_LFN,
                   (int)FF_LFN_UNICODE,
                   (int)FF_CODE_PAGE,
                   if_sd,
                   if_ram,
                   (unsigned int)sizeof(FILINFO),
                   (unsigned int)sizeof(DIR));
    }

    base_len = strlen(path);
    need_separator = (u8)((base_len > 0U) &&
                          (path[base_len - 1U] != '/') &&
                          (path[base_len - 1U] != '\\') ? 1U : 0U);

    for (scan_attempt = 0U; scan_attempt < 3U; ++scan_attempt) {
        visited_count = 0U;
        skipped_long_count = 0U;

        fs_result = PsFatFsStorage_Mount();
        if (result_out != NULL) {
            result_out->fs_result = fs_result;
        }
        if (fs_result != FR_OK) {
            status = XST_FAILURE;
            break;
        }

        memset(&dir, 0, sizeof(dir));
        fs_result = f_opendir(&dir, path);
        if (result_out != NULL) {
            result_out->fs_result = fs_result;
        }
        if (fs_result != FR_OK) {
            status = XST_FAILURE;
            break;
        }

        for (;;) {
            char full_path[PS_APP_ROM_PATH_MAX_CHARS];
            size_t name_len;
            size_t full_len;
            u8 is_dir;

            memset(&info, 0, sizeof(info));
            fs_result = f_readdir(&dir, &info);
            if (result_out != NULL) {
                result_out->fs_result = fs_result;
            }
            if (fs_result != FR_OK) {
                if (visited_count > 0U) {
                    /* 这里最常见的是 FR_INVALID_OBJECT：
                     * 说明目录对象在遍历过程中失效（例如底层状态变化）。
                     * 日志保留“已读取条目数”，方便区分“全失败”还是“中途失败”。 */
                    PsLog_Event("storage", PS_LOG_WARN, "[FATFS] list warn: %s (%u entries kept)\r\n",
                               PsFatFsStorage_StrError(fs_result),
                               (unsigned int)visited_count);
                }
                /* 返回失败让上层感知“扫描不完整”，由 UI 决定显示“部分可用”。 */
                status = XST_FAILURE;
                break;
            }

            if (info.fname[0] == '\0') {
                if (result_out != NULL) {
                    result_out->fs_result = FR_OK;
                }
                status = XST_SUCCESS;
                break;
            }

            /* 跳过伪目录项。 */
            if ((strcmp(info.fname, ".") == 0) || (strcmp(info.fname, "..") == 0)) {
                continue;
            }
            visited_count++;

            name_len = strlen(info.fname);
            full_len = base_len + (size_t)need_separator + name_len;
            /* 超过缓冲上限则跳过该项，避免把 UTF-8 路径截断后交给上层加载。 */
            if (full_len >= sizeof(full_path)) {
                skipped_long_count++;
                continue;
            }

            memcpy(full_path, path, base_len);
            if (need_separator != 0U) {
                full_path[base_len] = '/';
                memcpy(&full_path[base_len + 1U], info.fname, name_len);
                full_path[base_len + 1U + name_len] = '\0';
            } else {
                memcpy(&full_path[base_len], info.fname, name_len);
                full_path[base_len + name_len] = '\0';
            }

            is_dir = (u8)(((info.fattrib & AM_DIR) != 0U) ? 1U : 0U);
            if (callback != NULL) {
                /* 回调返回 0 表示上层主动停止遍历（如达到上限）。 */
                if (callback(info.fname, full_path, is_dir, (u32)info.fsize, user_ctx) == 0U) {
                    status = XST_SUCCESS;
                    break;
                }
            }
        }

        {
            FRESULT close_result = f_closedir(&dir);
            if ((status == XST_SUCCESS) && (close_result != FR_OK)) {
                status = XST_FAILURE;
                if (result_out != NULL) result_out->fs_result = close_result;
            }
        }
        if (status != XST_SUCCESS) {
            break;
        }

        if ((visited_count > 0U) || (scan_attempt > 1U)) {
            break;
        }

        if (scan_attempt == 0U) {
            did_retry_after_empty = 1U;
            PsLog_Event("storage", PS_LOG_WARN, "[FATFS] list retry-after-empty path=%s\r\n", path);
        } else {
            did_media_reinit_after_empty = 1U;
            if (!MediaObserve()) return XST_FAILURE;
            disk_status = disk_initialize(0);
            PsLog_Event("storage", PS_LOG_WARN, "[FATFS] list media-reinit path=%s ds=0x%02X\r\n",
                       path,
                       (unsigned int)disk_status);
            if ((disk_status & STA_NOINIT) != 0U) {
                status = XST_FAILURE;
                if (result_out != NULL) {
                    result_out->fs_result = FR_NOT_READY;
                }
                break;
            }
        }

        (void)f_mount(NULL, PS_FATFS_STORAGE_DRIVE_PATH, 0);
        s_ps_volume_checked = 0U;
        fs_result = PsFatFsStorage_Mount();
        if (result_out != NULL) {
            result_out->fs_result = fs_result;
        }
        if (fs_result != FR_OK) {
            status = XST_FAILURE;
            break;
        }
    }

    if ((did_media_reinit_after_empty != 0U) && (status == XST_SUCCESS) && (visited_count > 0U)) {
        PsLog_Event("storage", PS_LOG_INFO, "[FATFS] list recovered after media-reinit path=%s entries=%u\r\n",
                   path,
                   (unsigned int)visited_count);
    } else if ((did_retry_after_empty != 0U) && (status == XST_SUCCESS) && (visited_count > 0U)) {
        PsLog_Event("storage", PS_LOG_INFO, "[FATFS] list recovered after retry path=%s entries=%u\r\n",
                   path,
                   (unsigned int)visited_count);
    }
    if ((status == XST_SUCCESS) && (visited_count == 0U)) {
        PsLog_Event("storage", PS_LOG_WARN, "[FATFS] list empty path=%s\r\n", path);
    }
    if (skipped_long_count > 0U) {
        PsLog_Event("storage", PS_LOG_WARN, "[FATFS] list skipped %u path(s) over %u bytes\r\n",
                   (unsigned int)skipped_long_count,
                   (unsigned int)PS_APP_ROM_PATH_MAX_CHARS);
    }

    if (result_out != NULL) {
        result_out->entries_visited = visited_count;
        result_out->entries_skipped_long = skipped_long_count;
        if ((status == XST_SUCCESS) && (result_out->fs_result != FR_OK)) {
            result_out->fs_result = FR_OK;
        }
    }
    return status;
}
