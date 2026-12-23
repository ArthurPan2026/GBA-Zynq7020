#include <stddef.h>

#include "Gba/Inc/ps_gba_regs.h"
#include "Common/Inc/ps_app_time.h"
#include "xil_io.h"

void PsGbaRegs_Init(PsGbaRegs *ctx, UINTPTR base_addr) {
    if (ctx == 0) {
        return;
    }
    ctx->base_addr = base_addr;
}

u32 PsGbaRegs_Read(PsGbaRegs *ctx, u32 reg_offset) {
    if (ctx == 0) {
        return 0U;
    }
    return Xil_In32(ctx->base_addr + reg_offset);
}

void PsGbaRegs_CommitConfig(PsGbaRegs *ctx,
                            u32 ctrl,
                            u32 keys,
                            u32 max_pak_addr,
                            u32 cycle_precalc,
                            u32 rtc_timestamp,
                            u32 rtc_timestamp_saved) {
    if (ctx == 0) {
        return;
    }

    Xil_Out32(ctx->base_addr + GBA_REG_CTRL, ctrl);
    Xil_Out32(ctx->base_addr + GBA_REG_KEYS, keys & 0x3FFU);
    Xil_Out32(ctx->base_addr + GBA_REG_MAX_PAK_ADDR, max_pak_addr & 0x1FFFFFFU);
    Xil_Out32(ctx->base_addr + GBA_REG_CYCLE_PRECALC, cycle_precalc & 0xFFFFU);
    Xil_Out32(ctx->base_addr + GBA_REG_RTC_TIMESTAMP, rtc_timestamp);
    Xil_Out32(ctx->base_addr + GBA_REG_RTC_TIMESTAMP_SAVED, rtc_timestamp_saved);

    Xil_Out32(ctx->base_addr + GBA_REG_COMMIT, 1U);
}

void PsGbaRegs_ApplyBootDefaults(PsGbaRegs *ctx) {
    u32 ctrl;

    if (ctx == 0) {
        return;
    }

    ctrl = PsGbaRegs_Read(ctx, GBA_REG_CTRL);
    ctrl |= (GBA_CTRL_CORE_ON | GBA_CTRL_LOCK_SPEED | GBA_CTRL_SRAM_FLASH_EN);

    PsGbaRegs_CommitConfig(ctx,
                           ctrl,
                           0U,
                           0U,
                           100U,
                           0U,
                           0U);

    Xil_Out32(ctx->base_addr + GBA_REG_SW_RESET, 0U);
}

void PsGbaRegs_SetIrqEnable(PsGbaRegs *ctx, u32 irq_mask) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_IRQ_EN, irq_mask);
}

void PsGbaRegs_ClearIrqStatus(PsGbaRegs *ctx, u32 irq_w1c_bits) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_IRQ_STS, irq_w1c_bits & 0x3U);
}

void PsGbaRegs_ClearErrorLatch(PsGbaRegs *ctx) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_ERROR_LATCH, 1U);
}

void PsGbaRegs_SetSwReset(PsGbaRegs *ctx, u32 asserted) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_SW_RESET, asserted & 0x1U);
}

void PsGbaRegs_SetDisplayFrameIdx(PsGbaRegs *ctx, u32 frame_idx) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_DISPLAY_FRAME, frame_idx & 0x3U);
}

u32 PsGbaRegs_ReadBiosAckSeq(PsGbaRegs *ctx) {
    if (ctx == 0) {
        return 0U;
    }
    return Xil_In32(ctx->base_addr + GBA_REG_BIOS_WR_ACK);
}

void PsGbaRegs_StageBiosWord(PsGbaRegs *ctx, u32 word_addr, u32 word_data) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_BIOS_WR_ADDR, word_addr & 0xFFFU);
    Xil_Out32(ctx->base_addr + GBA_REG_BIOS_WR_DATA, word_data);
}

void PsGbaRegs_RequestBiosWrite(PsGbaRegs *ctx) {
    if (ctx == 0) {
        return;
    }
    Xil_Out32(ctx->base_addr + GBA_REG_BIOS_WR_REQ, 1U);
}

XStatus PsGbaRegs_WriteBiosWord(PsGbaRegs *ctx,
                                u32 word_addr,
                                u32 word_data,
                                u32 timeout_loops) {
    u32 ack_before;
    u32 spin;

    if (ctx == 0) {
        return XST_FAILURE;
    }

    if (timeout_loops == 0U) {
        timeout_loops = 2000000U;
    }

    ack_before = PsGbaRegs_ReadBiosAckSeq(ctx);
    PsGbaRegs_StageBiosWord(ctx, word_addr, word_data);
    PsGbaRegs_RequestBiosWrite(ctx);

    for (spin = 0U; spin < timeout_loops; ++spin) {
        if (PsGbaRegs_ReadBiosAckSeq(ctx) != ack_before) {
            return XST_SUCCESS;
        }
    }

    return XST_FAILURE;
}

void PsGbaRegs_SetFeatureCtrl(PsGbaRegs *ctx, u32 feature_ctrl) {
    if (ctx == 0) {
        return;
    }

    Xil_Out32(ctx->base_addr + GBA_REG_FEATURE_CTRL, feature_ctrl & 0x3FU);
}

void PsGbaRegs_SetSavestateSlot(PsGbaRegs *ctx, u32 slot) {
    if (ctx == 0) {
        return;
    }

    Xil_Out32(ctx->base_addr + GBA_REG_SAVESTATE_SLOT, slot & 0x7U);
}

void PsGbaRegs_SetSensorInput(PsGbaRegs *ctx, u32 solar_level, s8 tilt_x, s8 tilt_y) {
    u32 packed;

    if (ctx == 0) {
        return;
    }

    packed = ((u32)(u8)tilt_y << 16) |
             ((u32)(u8)tilt_x << 8) |
             (solar_level & 0x7U);
    Xil_Out32(ctx->base_addr + GBA_REG_SENSOR_INPUT, packed);
}

void PsGbaRegs_SetCheatCodeWords(PsGbaRegs *ctx, const PsGbaCheatCodeWords *code_words) {
    if ((ctx == 0) || (code_words == 0)) {
        return;
    }

    Xil_Out32(ctx->base_addr + GBA_REG_CHEAT_FLAGS, code_words->flags);
    Xil_Out32(ctx->base_addr + GBA_REG_CHEAT_ADDR, code_words->addr);
    Xil_Out32(ctx->base_addr + GBA_REG_CHEAT_COMPARE, code_words->compare);
    Xil_Out32(ctx->base_addr + GBA_REG_CHEAT_REPLACE, code_words->replace);
}

void PsGbaRegs_TriggerFeatureAction(PsGbaRegs *ctx, u32 action_mask) {
    if (ctx == 0) {
        return;
    }

    Xil_Out32(ctx->base_addr + GBA_REG_FEATURE_ACTION, action_mask & 0x1FU);
}

u32 PsGbaRegs_ReadFeatureStatus(PsGbaRegs *ctx) {
    if (ctx == 0) {
        return 0U;
    }

    return Xil_In32(ctx->base_addr + GBA_REG_FEATURE_STATUS);
}

void PsGbaRegs_ClearFeatureStatus(PsGbaRegs *ctx, u32 clear_mask) {
    if (ctx == 0) {
        return;
    }

    Xil_Out32(ctx->base_addr + GBA_REG_FEATURE_STATUS_CLR, clear_mask & 0x1U);
}

void PsGbaRegs_ReadRtcOut(PsGbaRegs *ctx, PsGbaRtcOut *out) {
    u32 saved_hi;
    u32 saved_lo;

    if (out != 0) {
        out->timestamp = 0U;
        out->savedtime = 0U;
        out->save_loaded = 0U;
    }
    if ((ctx == 0) || (out == 0)) {
        return;
    }

    out->timestamp = Xil_In32(ctx->base_addr + GBA_REG_RTC_OUT_TIMESTAMP);
    saved_lo = Xil_In32(ctx->base_addr + GBA_REG_RTC_OUT_SAVEDTIME_LO);
    saved_hi = Xil_In32(ctx->base_addr + GBA_REG_RTC_OUT_SAVEDTIME_HI);

    out->save_loaded = (u8)((saved_hi >> 31) & 0x1U);
    out->savedtime = (((u64)(saved_hi & 0x3FFU)) << 32) | (u64)saved_lo;
}

void PsGbaRegs_WriteRtcSavedTimeIn(PsGbaRegs *ctx, u64 savedtime, u8 save_loaded) {
    u32 hi_word;
    u32 lo_word;

    if (ctx == 0) {
        return;
    }

    lo_word = (u32)(savedtime & 0xFFFFFFFFULL);
    hi_word = (u32)((savedtime >> 32) & 0x3FFULL);
    if (save_loaded != 0U) {
        hi_word |= (1UL << 31);
    }

    Xil_Out32(ctx->base_addr + GBA_REG_RTC_IN_SAVEDTIME_LO, lo_word);
    Xil_Out32(ctx->base_addr + GBA_REG_RTC_IN_SAVEDTIME_HI, hi_word);
}


static XStatus PsGbaRegs_WaitMailbox(PsGbaRegs *ctx,
                                     u32 ack_seq_reg,
                                     u32 ack_toggle_reg,
                                     u32 sequence,
                                     u32 toggle,
                                     u32 timeout_ms) {
    u32 start_ms;

    if (ctx == NULL) {
        return XST_FAILURE;
    }
    start_ms = PsAppTime_GetNowMs();

    for (;;) {
        if (((PsGbaRegs_Read(ctx, ack_toggle_reg) & 1U) == (toggle & 1U)) &&
            (PsGbaRegs_Read(ctx, ack_seq_reg) == sequence)) {
            return XST_SUCCESS;
        }
        if (timeout_ms == 0U) {
            return XST_TIMEOUT;
        }
        /* Unsigned subtraction keeps the deadline correct across millisecond wrap. */
        if ((u32)(PsAppTime_GetNowMs() - start_ms) >= timeout_ms) {
            return XST_TIMEOUT;
        }
    }
}

static u32 PsGbaRegs_NextToggle(PsGbaRegs *ctx, u32 toggle_reg) {
    return (PsGbaRegs_Read(ctx, toggle_reg) ^ 1U) & 1U;
}

XStatus PsGbaRegs_CheckAbi(PsGbaRegs *ctx, u32 required_caps) {
    u32 magic;
    u32 version;
    u32 capabilities;
    u32 build_id;

    if (ctx == NULL) {
        return XST_INVALID_PARAM;
    }

    required_caps |= GBA_ABI_CAP_PERF_SNAPSHOT | GBA_ABI_CAP_SAFE_PAUSE;
    magic = PsGbaRegs_Read(ctx, GBA_REG_ABI_MAGIC);
    version = PsGbaRegs_Read(ctx, GBA_REG_ABI_VERSION);
    capabilities = PsGbaRegs_Read(ctx, GBA_REG_ABI_CAPS);
    build_id = PsGbaRegs_Read(ctx, GBA_REG_ABI_BUILD_ID);

    if ((magic != PS_PL_ABI_MAGIC) ||
        (version != PS_PL_ABI_VERSION) ||
        ((capabilities & required_caps) != required_caps) ||
        (build_id != PS_PL_ABI_BUILD_ID)) {
        return XST_FAILURE;
    }
    return XST_SUCCESS;
}

XStatus PsGbaRegs_MemoryCommand(PsGbaRegs *ctx,
                                u32 command,
                                u32 sequence,
                                u32 timeout_ms,
                                u32 *status_out,
                                u32 *error_out) {
    u32 toggle;
    XStatus status;

    if ((ctx == NULL) ||
        ((command != GBA_MEM_CMD_QUIESCE) &&
         (command != GBA_MEM_CMD_FLUSH_ROM) &&
         (command != GBA_MEM_CMD_RESUME) &&
         (command != GBA_MEM_CMD_CLEAR_ERROR))) {
        return XST_INVALID_PARAM;
    }

    toggle = PsGbaRegs_NextToggle(ctx, GBA_REG_MEM_CMD_REQ_TOGGLE);
    Xil_Out32(ctx->base_addr + GBA_REG_MEM_CMD, command);
    Xil_Out32(ctx->base_addr + GBA_REG_MEM_CMD_SEQ, sequence);
    Xil_Out32(ctx->base_addr + GBA_REG_MEM_CMD_REQ_TOGGLE, toggle);
    status = PsGbaRegs_WaitMailbox(ctx, GBA_REG_MEM_CMD_ACK_SEQ,
                                   GBA_REG_MEM_CMD_REQ_TOGGLE,
                                   sequence, toggle, timeout_ms);
    if (status != XST_SUCCESS) {
        /* Preserve the hardware snapshot on timeout so callers can report the
         * actual quiesce/fault state instead of the zero-initialized outputs. */
        if (status_out != NULL) {
            *status_out = PsGbaRegs_Read(ctx, GBA_REG_MEM_STATUS);
        }
        if (error_out != NULL) {
            *error_out = PsGbaRegs_Read(ctx, GBA_REG_MEM_ERROR);
        }
        return status;
    }

    if (status_out != NULL) {
        *status_out = PsGbaRegs_Read(ctx, GBA_REG_MEM_STATUS);
    }
    if (error_out != NULL) {
        *error_out = PsGbaRegs_Read(ctx, GBA_REG_MEM_ERROR);
    }
    if (((PsGbaRegs_Read(ctx, GBA_REG_MEM_STATUS) &
          (GBA_MEM_STATUS_FAULTED | GBA_MEM_STATUS_FATAL_FAULT)) != 0U) ||
        (PsGbaRegs_Read(ctx, GBA_REG_MEM_ERROR) != 0U)) {
        return XST_FAILURE;
    }
    return XST_SUCCESS;
}

XStatus PsGbaRegs_ReadFrameSnapshot(PsGbaRegs *ctx,
                                    u32 sequence,
                                    u32 timeout_ms,
                                    PsGbaFrameSnapshot *out) {
    u32 toggle;
    XStatus status;

    if ((ctx == NULL) || (out == NULL)) {
        return XST_INVALID_PARAM;
    }

    toggle = PsGbaRegs_NextToggle(ctx, GBA_REG_FRAME_SNAP_REQ_TOGGLE);
    Xil_Out32(ctx->base_addr + GBA_REG_FRAME_SNAP_REQ_SEQ, sequence);
    Xil_Out32(ctx->base_addr + GBA_REG_FRAME_SNAP_REQ_TOGGLE, toggle);
    status = PsGbaRegs_WaitMailbox(ctx, GBA_REG_FRAME_SNAP_ACK_SEQ,
                                   GBA_REG_FRAME_SNAP_ACK_TOGGLE,
                                   sequence, toggle, timeout_ms);
    if (status != XST_SUCCESS) {
        return status;
    }

    out->status = PsGbaRegs_Read(ctx, GBA_REG_SNAP_FRAME_STATUS);
    out->sequence = PsGbaRegs_Read(ctx, GBA_REG_SNAP_FRAME_SEQ);
    out->bank_generation[0] = PsGbaRegs_Read(ctx, GBA_REG_SNAP_FRAME_BANK0_GEN);
    out->bank_generation[1] = PsGbaRegs_Read(ctx, GBA_REG_SNAP_FRAME_BANK1_GEN);
    out->rom_epoch = PsGbaRegs_Read(ctx, GBA_REG_SNAP_FRAME_ROM_EPOCH);
    return XST_SUCCESS;
}

XStatus PsGbaRegs_ReadSaveSnapshot(PsGbaRegs *ctx,
                                   u32 sequence,
                                   u32 timeout_ms,
                                   PsGbaSaveSnapshot *out) {
    u32 toggle;
    XStatus status;

    if ((ctx == NULL) || (out == NULL)) {
        return XST_INVALID_PARAM;
    }

    toggle = PsGbaRegs_NextToggle(ctx, GBA_REG_SAVE_SNAP_REQ_TOGGLE);
    Xil_Out32(ctx->base_addr + GBA_REG_SAVE_SNAP_REQ_SEQ, sequence);
    Xil_Out32(ctx->base_addr + GBA_REG_SAVE_SNAP_REQ_TOGGLE, toggle);
    status = PsGbaRegs_WaitMailbox(ctx, GBA_REG_SAVE_SNAP_ACK_SEQ,
                                   GBA_REG_SAVE_SNAP_ACK_TOGGLE,
                                   sequence, toggle, timeout_ms);
    if (status != XST_SUCCESS) {
        return status;
    }

    out->legacy_counters = PsGbaRegs_Read(ctx, GBA_REG_SNAP_SAVE_COUNTERS);
    out->status = PsGbaRegs_Read(ctx, GBA_REG_SNAP_SAVE_STATUS);
    out->generation[0] = PsGbaRegs_Read(ctx, GBA_REG_SNAP_SAVE_SRAM_GEN);
    out->generation[1] = PsGbaRegs_Read(ctx, GBA_REG_SNAP_SAVE_FLASH_GEN);
    out->generation[2] = PsGbaRegs_Read(ctx, GBA_REG_SNAP_SAVE_EEPROM_GEN);
    return XST_SUCCESS;
}

XStatus PsGbaRegs_AckSaveGeneration(PsGbaRegs *ctx,
                                    u32 kind,
                                    u32 generation,
                                    u32 sequence,
                                    u32 timeout_ms) {
    u32 toggle;

    if ((ctx == NULL) || (kind > GBA_SAVE_KIND_EEPROM)) {
        return XST_INVALID_PARAM;
    }

    toggle = PsGbaRegs_NextToggle(ctx, GBA_REG_SAVE_ACK_REQ_TOGGLE);
    Xil_Out32(ctx->base_addr + GBA_REG_SAVE_ACK_KIND, kind);
    Xil_Out32(ctx->base_addr + GBA_REG_SAVE_ACK_GEN, generation);
    Xil_Out32(ctx->base_addr + GBA_REG_SAVE_ACK_SEQ, sequence);
    Xil_Out32(ctx->base_addr + GBA_REG_SAVE_ACK_REQ_TOGGLE, toggle);
    return PsGbaRegs_WaitMailbox(ctx, GBA_REG_SAVE_ACK_ACK_SEQ,
                                 GBA_REG_SAVE_ACK_ACK_TOGGLE,
                                 sequence, toggle, timeout_ms);
}

/* One performance mailbox independent of the video task. No spinning on
 * another task's lock. A busy/late reply can never be used as a sample. */
XStatus PsGbaRegs_Perf(PsGbaRegs *ctx, u32 begin, PsGbaPerf *out) {
    static unsigned char busy;
    static u32 next;
    XStatus rc = XST_FAILURE;
    if (!ctx || !out || __atomic_test_and_set(&busy, __ATOMIC_ACQUIRE)) return rc;
    u32 toggle = PsGbaRegs_NextToggle(ctx, GBA_REG_PERF_SNAP_REQ_TOGGLE);
    if (toggle != PsGbaRegs_Read(ctx, GBA_REG_PERF_SNAP_ACK_TOGGLE)) {
        u32 seq = (++next & 0x7fffffffU) | (begin ? 0x80000000U : 0U);
        Xil_Out32(ctx->base_addr + GBA_REG_PERF_SNAP_REQ_SEQ, seq);
        Xil_Out32(ctx->base_addr + GBA_REG_PERF_SNAP_REQ_TOGGLE, toggle);
        rc = PsGbaRegs_WaitMailbox(ctx, GBA_REG_PERF_SNAP_ACK_SEQ,
                                   GBA_REG_PERF_SNAP_ACK_TOGGLE, seq, toggle, 20U);
        if (rc == XST_SUCCESS) {
            out->status = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_STATUS);
            out->epoch = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_EPOCH);
            out->missing = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_MISSING);
            out->target = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_TARGET_CYCLES);
            out->peak = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_MAX_MISS_RUN);
            out->frame = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_FRAME_SEQ);
            out->rom_epoch = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_ROM_EPOCH);
            out->ahead = PsGbaRegs_Read(ctx, GBA_REG_SNAP_PERF_CYCLES_AHEAD);
        }
    }
    __atomic_clear(&busy, __ATOMIC_RELEASE);
    return rc;
}

u32 PsGbaRegs_Missing(PsGbaRegs *ctx) {
    PsGbaPerf p;
    return PsGbaRegs_Perf(ctx, 0U, &p) == XST_SUCCESS ? p.missing : 0xffffffffU;
}
