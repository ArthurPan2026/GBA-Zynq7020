#include "Rom/Inc/ps_rom_loader.h"

#include <string.h>

#include "Storage/Inc/ps_fatfs_storage.h"
#include "xil_cache.h"

#include "Rom/Inc/ps_rom_scan.h"

typedef struct {
    const u8 *rom;
    PsRomScan scan;
    PsRomLoaderProgressCallback progress_callback;
    void *progress_user_ctx;
} PsRomLoaderScanContext;


static void PsRomLoader_ScanChunk(const u8 *chunk_ptr,
                                  u32 chunk_offset,
                                  u32 chunk_bytes,
                                  u32 total_bytes,
                                  void *user_ctx) {
    PsRomLoaderScanContext *ctx = (PsRomLoaderScanContext *)user_ctx;
    if (ctx == NULL || chunk_ptr == NULL || chunk_bytes == 0U) return;
    PsRomScan_Append(&ctx->scan, ctx->rom, chunk_offset, chunk_bytes);
    if (ctx->progress_callback != NULL) {
        ctx->progress_callback(chunk_offset + chunk_bytes,
                               total_bytes,
                               ctx->progress_user_ctx);
    }
}

const char *PsRomLoader_StrError(FRESULT result) {
    return PsFatFsStorage_StrError(result);
}

XStatus PsRomLoader_LoadSdFile(const char *path,
                               UINTPTR ddr_base_addr,
                               u32 ddr_capacity_bytes,
                               u32 generation,
                               PsRomLoadResult *result_out,
                               PsRomLoaderProgressCallback progress_callback,
                               void *progress_user_ctx) {
    PsFatFsStorageReadResult storage_result;
    PsRomLoaderScanContext scan_ctx;
    u32 bytes_aligned;

    if (result_out != NULL) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->ddr_base_addr = ddr_base_addr;
        result_out->generation = generation;
        result_out->flash1m_offset = 0xFFFFFFFFU;
        result_out->flash_offset = 0xFFFFFFFFU;
        result_out->sram_offset = 0xFFFFFFFFU;
        result_out->eeprom_offset = 0xFFFFFFFFU;
    }

    if ((path == NULL) || (*path == '\0') || (ddr_capacity_bytes == 0U)) {
        return XST_INVALID_PARAM;
    }

    memset(&storage_result, 0, sizeof(storage_result));
    memset(&scan_ctx, 0, sizeof(scan_ctx));
    scan_ctx.rom = (const u8 *)ddr_base_addr;
    PsRomScan_Init(&scan_ctx.scan);
    scan_ctx.progress_callback = progress_callback;
    scan_ctx.progress_user_ctx = progress_user_ctx;
    if (PsFatFsStorage_ReadFileToMemoryEx(path,
                                          ddr_base_addr,
                                          ddr_capacity_bytes,
                                          &storage_result,
                                          PsRomLoader_ScanChunk,
                                          &scan_ctx) != XST_SUCCESS) {
        if (result_out != NULL) {
            result_out->fs_result = storage_result.fs_result;
        }
        return XST_FAILURE;
    }

    bytes_aligned = (storage_result.bytes_loaded + 3U) & ~0x3U;
    if (bytes_aligned > storage_result.bytes_loaded) {
        u8 *ddr_ptr = (u8 *)ddr_base_addr;
        memset(&ddr_ptr[storage_result.bytes_loaded], 0, bytes_aligned - storage_result.bytes_loaded);
        Xil_DCacheFlushRange((INTPTR)&ddr_ptr[storage_result.bytes_loaded],
                             bytes_aligned - storage_result.bytes_loaded);
    }

    if (result_out != NULL) {
        result_out->bytes_loaded = storage_result.bytes_loaded;
        result_out->read_ticks = storage_result.read_ticks;
        result_out->cache_ticks = storage_result.cache_ticks;
        result_out->callback_ticks = storage_result.callback_ticks;
        result_out->bytes_aligned = bytes_aligned;
        result_out->max_pak_addr = bytes_aligned >> 2;
        result_out->original_crc32 = ~scan_ctx.scan.crc_state;
        result_out->flash1m_offset = scan_ctx.scan.flash1m_offset;
        result_out->flash_offset = scan_ctx.scan.flash_offset;
        result_out->sram_offset = scan_ctx.scan.sram_offset;
        result_out->eeprom_offset = scan_ctx.scan.eeprom_offset;
        if (storage_result.bytes_loaded >= 0xB2U) {
            const u8 *rom = (const u8 *)ddr_base_addr;
            memcpy(result_out->game_code, &rom[0xACU], 4U);
            result_out->game_code[4] = '\0';
            memcpy(result_out->maker_code, &rom[0xB0U], 2U);
            result_out->maker_code[2] = '\0';
        }
        result_out->fs_result = FR_OK;
    }

    return XST_SUCCESS;
}
