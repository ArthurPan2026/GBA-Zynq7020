#include "Video/Inc/ps_app_video.h"
#include "Led/Inc/ps_game_feedback.h"

#include <string.h>
#include "Common/Inc/ps_app_time.h"

#include "FreeRTOS.h"
#include "portmacro.h"
#include "task.h"
#include "semphr.h"
#include "xaxivdma_hw.h"
#include "xil_cache.h"
#include "ps_log.h"
#include "xiltimer.h"
#include "xinterrupt_wrap.h"
#include "xparameters.h"

#include "Gba/Inc/ps_gba_regs.h"
#include "ps_pl_contract_generated.h"
#include "Vdma/Inc/ps_hdmi_vdma.h"

#if defined(XPAR_ZYNQ_GBA_SYSTEM_FB_CAP_BRAM_CTRL_0_S_AXI_BASEADDR)
#define PS_APP_FB_CAP_BRAM_BASE_ADDR XPAR_ZYNQ_GBA_SYSTEM_FB_CAP_BRAM_CTRL_0_S_AXI_BASEADDR
#elif defined(XPAR_FB_CAP_BRAM_CTRL_0_S_AXI_BASEADDR)
#define PS_APP_FB_CAP_BRAM_BASE_ADDR XPAR_FB_CAP_BRAM_CTRL_0_S_AXI_BASEADDR
#else
#define PS_APP_FB_CAP_BRAM_BASE_ADDR 0x44000000U
#endif

#if defined(XPAR_XAXIVDMA_0_INTERRUPTS) && defined(XPAR_XAXIVDMA_0_INTERRUPT_PARENT)
#define PS_APP_VDMA_READ_INTR_ID XPAR_XAXIVDMA_0_INTERRUPTS
#define PS_APP_VDMA_READ_INTR_PARENT XPAR_XAXIVDMA_0_INTERRUPT_PARENT
#elif defined(XPAR_HDMI_VDMA_INTERRUPTS) && defined(XPAR_HDMI_VDMA_INTERRUPT_PARENT)
#define PS_APP_VDMA_READ_INTR_ID XPAR_HDMI_VDMA_INTERRUPTS
#define PS_APP_VDMA_READ_INTR_PARENT XPAR_HDMI_VDMA_INTERRUPT_PARENT
#else
#define PS_APP_VDMA_READ_INTR_ID 0U
#define PS_APP_VDMA_READ_INTR_PARENT 0U
#endif

/*
 * HDMI 使用 MM2S circular/parking 持续显示。帧计数 IRQ 只用于软件
 * 帧边界同步和安全源切换；CR.FrmCntEn 保持关闭，避免 VDMA 固定帧数后
 * 自动 halted。错误 IRQ 用于故障检测。
 */
#define PS_APP_VDMA_READ_IRQ_MASK (XAXIVDMA_IXR_ERROR_MASK | XAXIVDMA_IXR_FRMCNT_MASK)
#define PS_APP_VIDEO_FRAME_BOUNDARY_TIMEOUT_MS 100U
#define PS_APP_VIDEO_ROUTE_DRAIN_STABLE_SAMPLES 2U
#define PS_APP_VIDEO_ROUTE_DRAIN_MASK (0x18000000U | 0x000000A8U)
#define PS_APP_VIDEO_ROUTE_FRAME_DONE_TOGGLE_MASK (1U << 22U)
#define PS_APP_VIDEO_ROUTE_GAME_ACTIVE (1U << 26U)
#define PS_APP_VDMA_FRAME_COUNT_ENABLE_MASK (1U << 4U)

static u16 s_ps_app_video_capture_shadow[PS_APP_GBA_FRAME_WIDTH * PS_APP_GBA_FRAME_HEIGHT];
/* The HDMI viewport letterboxes 3:2 GBA pixels inside a 4:3 frame.
 * Clear each rotating frame store once per ROM generation so the unused
 * bands cannot retain the LVGL load/menu pixels. */
static u32 s_ps_app_video_frame_clear_generation[8];
static volatile u32 s_ps_app_video_scanned_generation;
static SemaphoreHandle_t s_ps_app_video_vdma_owner_lock;
static TaskHandle_t s_ps_app_video_ui_waiter;
static volatile u32 s_ps_app_video_vdma_frame_irq_count;

static XStatus PsAppVideo_InitInterruptsLocked(PsAppVideoContext *ctx);
static XStatus PsAppVideo_StopAtFrameBoundaryLocked(PsAppVideoContext *ctx);
static XStatus PsAppVideo_SetFrameCountStopLocked(PsAppVideoContext *ctx,
                                                   u8 enable);
static XStatus PsAppVideo_WaitForRouteFrameCloseLocked(
    PsAppVideoContext *ctx, u32 frame_done_before, u32 *debug_status_out);
static XStatus PsAppVideo_RestartCurrentFrameLocked(PsAppVideoContext *ctx);
static XStatus PsAppVideo_SetSourceModeLocked(PsAppVideoContext *ctx, u8 source_mode);
static XStatus PsAppVideo_RequestFrameLocked(PsAppVideoContext *ctx, u32 frame_idx);
static void PsAppVideo_AttemptRecoverLocked(PsAppVideoContext *ctx,
                                             u32 vdma_status,
                                             u32 vdma_errs);
static void PsAppVideo_SyncDisplayFrameLocked(PsAppVideoContext *ctx);
static XStatus PsAppVideo_RenderBootFramesLocked(PsAppVideoContext *ctx);
static XStatus PsAppVideo_FillAllFramesLocked(PsAppVideoContext *ctx,
                                               u32 color_xrgb8888);

static u8 PsAppVideo_IsCoreContextValid(const PsAppVideoContext *ctx) {
    if ((ctx == NULL) || (ctx->vdma == NULL) || (ctx->regs == NULL) || (ctx->state == NULL)) {
        return 0U;
    }
    return 1U;
}

static u8 PsAppVideo_IsPresentContextValid(const PsAppVideoContext *ctx) {
    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) || (ctx->rom == NULL)) {
        return 0U;
    }
    return 1U;
}

static XStatus PsAppVideo_EnsureVdmaOwnerLock(void) {
    if (s_ps_app_video_vdma_owner_lock != NULL) return XST_SUCCESS;
    if (xTaskGetSchedulerState() != taskSCHEDULER_RUNNING) return XST_FAILURE;
    s_ps_app_video_vdma_owner_lock = xSemaphoreCreateRecursiveMutex();
    return (s_ps_app_video_vdma_owner_lock != NULL) ? XST_SUCCESS : XST_FAILURE;
}

static XStatus PsAppVideo_TakeVdmaOwnerLock(void) {
    TickType_t wait_ticks;
    if (PsAppVideo_EnsureVdmaOwnerLock() != XST_SUCCESS) return XST_FAILURE;
    wait_ticks = PsAppTime_MsToTicksCeil(PS_APP_VIDEO_OWNER_WAIT_MS);
    return (xSemaphoreTakeRecursive(s_ps_app_video_vdma_owner_lock, wait_ticks) == pdTRUE) ?
           XST_SUCCESS : XST_TIMEOUT;
}

static void PsAppVideo_GiveVdmaOwnerLock(void) {
    if (s_ps_app_video_vdma_owner_lock != NULL) {
        (void)xSemaphoreGiveRecursive(s_ps_app_video_vdma_owner_lock);
    }
}

/* Arm the VDMA's hardware frame counter for a one-frame stop. Clearing RS in
 * the frame-count ISR is too late: the next free-run frame can already be in
 * progress and AMD documents that clearing RS can terminate a stream transfer
 * early. After the hardware halt, wait for the final transformed frame to be
 * accepted completely by EVIP before resetting any upstream AXIS block. */
static XStatus PsAppVideo_StopAtFrameBoundaryLocked(PsAppVideoContext *ctx) {
    TickType_t start_tick;
    TickType_t timeout_ticks;
    u32 control;
    u32 status;
    u32 frame_irq_before;
    u32 route_before;
    u32 current_frame;
    u32 park_pointer;
    u32 debug_status = 0U;
    XStatus frame_status;
    XStatus restart_status;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U)) {
        return XST_INVALID_PARAM;
    }
    /* Initial HDMI mode commit has not enabled the presentation stream yet,
     * so there is no active frame boundary to await. */
    if (ctx->vdma->stream_enabled == 0U) return XST_SUCCESS;

    control = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr + XAXIVDMA_TX_OFFSET,
                               XAXIVDMA_CR_OFFSET);
    status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (((control & XAXIVDMA_CR_RUNSTOP_MASK) == 0U) ||
        ((status & XAXIVDMA_SR_HALTED_MASK) != 0U)) {
        return XST_SUCCESS;
    }
    if (xTaskGetSchedulerState() != taskSCHEDULER_RUNNING) {
        return XST_FAILURE;
    }

    if (ctx->vdma->video_cfg_gpio_ready == 0U) return XST_FAILURE;
    start_tick = xTaskGetTickCount();
    timeout_ticks = PsAppTime_MsToTicksCeil(
        PS_APP_VIDEO_FRAME_BOUNDARY_TIMEOUT_MS);
    if (timeout_ticks == 0U) timeout_ticks = 1U;

    /* In the scaled path MM2S may have consumed line 159 while the scaler
     * still owes repeated rows and the bottom border. If we arm during that
     * tail, both the old canvas and the requested final canvas can close
     * before halt. Two completions look identical to none on a toggle.
     * First acquire a new output boundary with MM2S still running. Sample
     * and arm together, never sleeping or printing inside the critical
     * section. Keep the original deadline, including this alignment. */
    const u32 initial = XGpio_DiscreteRead(&ctx->vdma->video_cfg_gpio, 2U);
    const int scaled = (initial & PS_APP_VIDEO_ROUTE_GAME_ACTIVE) != 0U;
    u32 previous = initial;
    TickType_t sampled = start_tick;
    for (;;) {
        if (scaled) vTaskDelay(1U);
        taskENTER_CRITICAL();
        TickType_t now = xTaskGetTickCount();
        route_before = XGpio_DiscreteRead(&ctx->vdma->video_cfg_gpio, 2U);
        if (now - start_tick >= timeout_ticks) {
            taskEXIT_CRITICAL();
            PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] sync timeout initial=0x%08x route=0x%08x\r\n",
                        (unsigned)initial, (unsigned)route_before);
            return XST_TIMEOUT;
        }
        if (scaled && (now - sampled > 1U ||
                       !((previous ^ route_before) & PS_APP_VIDEO_ROUTE_FRAME_DONE_TOGGLE_MASK))) {
            taskEXIT_CRITICAL();
            previous = route_before;
            sampled = now;
            continue;
        }
        frame_irq_before = s_ps_app_video_vdma_frame_irq_count;
        XAxiVdma_IntrClear(&ctx->vdma->vdma, XAXIVDMA_IXR_FRMCNT_MASK, XAXIVDMA_READ);
        frame_status = PsAppVideo_SetFrameCountStopLocked(ctx, 1U);
        taskEXIT_CRITICAL();
        if (frame_status != XST_SUCCESS) return frame_status;
        break;
    }

    for (;;) {
        control = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr + XAXIVDMA_TX_OFFSET,
                                   XAXIVDMA_CR_OFFSET);
        status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
        if ((s_ps_app_video_vdma_frame_irq_count != frame_irq_before) &&
            ((control & XAXIVDMA_CR_RUNSTOP_MASK) == 0U) &&
            ((status & XAXIVDMA_SR_HALTED_MASK) != 0U)) {
            break;
        }
        TickType_t elapsed = xTaskGetTickCount() - start_tick;
        if (elapsed >= timeout_ticks) {
            (void)PsAppVideo_SetFrameCountStopLocked(ctx, 0U);
            PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] hardware frame stop timeout irq=%u sr=0x%08x cr=0x%08x\r\n",
                       (unsigned int)s_ps_app_video_vdma_frame_irq_count,
                       (unsigned int)status,
                       (unsigned int)control);
            return XST_TIMEOUT;
        }
        vTaskDelay(1U);
    }

    /* A source-side VDMA boundary does not prove that the scaler/route tail
     * has completed. GPIO status bit 22 toggles only when EVIP accepts the
     * configured final EOL of a complete output canvas. */
    frame_status = PsAppVideo_WaitForRouteFrameCloseLocked(
        ctx, route_before & PS_APP_VIDEO_ROUTE_FRAME_DONE_TOGGLE_MASK,
        &debug_status);
    if (frame_status != XST_SUCCESS) {
        (void)PsAppVideo_SetFrameCountStopLocked(ctx, 0U);
        restart_status = PsAppVideo_RestartCurrentFrameLocked(ctx);
        PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] output frame close timeout before=0x%08x debug=0x%08x irq_delta=%u restart=%d\r\n",
                   (unsigned int)route_before,
                   (unsigned int)debug_status,
                   (unsigned int)(s_ps_app_video_vdma_frame_irq_count - frame_irq_before),
                   (int)restart_status);
        return frame_status;
    }

    /* Return the VDMA to continuous mode before the next DmaStart. */
    if (PsAppVideo_SetFrameCountStopLocked(ctx, 0U) != XST_SUCCESS) {
        return XST_FAILURE;
    }
    current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                    XAXIVDMA_PARKPTR_OFFSET);
    status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
    PsLog_Event("vdma", PS_LOG_INFO, "[VDMA] complete-frame stop irq=%u->%u current=%u park=0x%08x sr=0x%08x route=0x%08x before=0x%08x scaled=%u\r\n",
               (unsigned int)frame_irq_before,
               (unsigned int)s_ps_app_video_vdma_frame_irq_count,
               (unsigned int)current_frame,
               (unsigned int)park_pointer,
               (unsigned int)status,
               (unsigned int)debug_status, (unsigned int)route_before, (unsigned int)scaled);
    return XST_SUCCESS;
}

static XStatus PsAppVideo_SetFrameCountStopLocked(PsAppVideoContext *ctx,
                                                   u8 enable) {
    UINTPTR mm2s_base;
    u32 control;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U)) {
        return XST_INVALID_PARAM;
    }
    mm2s_base = ctx->vdma->vdma.BaseAddr + XAXIVDMA_TX_OFFSET;
    control = XAxiVdma_ReadReg(mm2s_base, XAXIVDMA_CR_OFFSET);
    if (enable != 0U)
        control |= PS_APP_VDMA_FRAME_COUNT_ENABLE_MASK;
    else
        control &= ~PS_APP_VDMA_FRAME_COUNT_ENABLE_MASK;
    XAxiVdma_WriteReg(mm2s_base, XAXIVDMA_CR_OFFSET, control);
    return XST_SUCCESS;
}

static XStatus PsAppVideo_WaitForRouteFrameCloseLocked(
    PsAppVideoContext *ctx, u32 frame_done_before, u32 *debug_status_out) {
    TickType_t start_tick = xTaskGetTickCount();
    TickType_t timeout_ticks = PsAppTime_MsToTicksCeil(
        PS_APP_VIDEO_FRAME_BOUNDARY_TIMEOUT_MS);
    u32 debug_status = 0U;
    u8 stable_samples = 0U;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->video_cfg_gpio_ready == 0U)) {
        return XST_FAILURE;
    }
    if (timeout_ticks == 0U) timeout_ticks = 1U;

    for (;;) {
        debug_status = XGpio_DiscreteRead(&ctx->vdma->video_cfg_gpio, 2U);
        if (((debug_status & PS_APP_VIDEO_ROUTE_FRAME_DONE_TOGGLE_MASK) !=
             frame_done_before) &&
            ((debug_status & PS_APP_VIDEO_ROUTE_DRAIN_MASK) == 0U)) {
            if (++stable_samples >= PS_APP_VIDEO_ROUTE_DRAIN_STABLE_SAMPLES) {
                if (debug_status_out != NULL) *debug_status_out = debug_status;
                return XST_SUCCESS;
            }
        } else {
            stable_samples = 0U;
        }

        if ((xTaskGetTickCount() - start_tick) >= timeout_ticks) {
            if (debug_status_out != NULL) *debug_status_out = debug_status;
            return XST_TIMEOUT;
        }
        vTaskDelay(1U);
    }
}

static XStatus PsAppVideo_RestartCurrentFrameLocked(PsAppVideoContext *ctx) {
    u32 current_frame;
    XStatus status;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U)) {
        return XST_INVALID_PARAM;
    }
    current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (current_frame >= ctx->vdma->frame_count) current_frame = 0U;
    status = PsAppVideo_SetFrameCountStopLocked(ctx, 0U);
    if (status != XST_SUCCESS) return status;
    status = XAxiVdma_DmaStart(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (status == XST_SUCCESS) {
        status = XAxiVdma_StartParking(&ctx->vdma->vdma,
                                       (int)current_frame,
                                       XAXIVDMA_READ);
    }
    if (status == XST_SUCCESS)
        ctx->state->pending_frame_idx = (u8)current_frame;
    return status;
}

static void PsAppVideo_UpdateDisplayFrameState(PsAppVideoContext *ctx) {
    u32 frame_idx;

    if ((ctx == NULL) || (ctx->vdma->is_ready == 0U)) {
        return;
    }

    frame_idx = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (frame_idx >= ctx->vdma->frame_count) {
        frame_idx = 0U;
    }

    if ((ctx->state->pending_frame_idx >= ctx->vdma->frame_count) ||
        (ctx->state->pending_frame_idx == (u8)frame_idx)) {
        ctx->state->pending_frame_idx = (u8)frame_idx;
    }

    if (ctx->state->display_frame_idx != (u8)frame_idx) {
        /* 0xFF is the uninitialized sentinel, not a real frame-store transition. */
        if (ctx->state->display_frame_idx < ctx->vdma->frame_count) {
            ctx->state->display_frame_change_count++;
        }
        ctx->state->display_frame_idx = (u8)frame_idx;
        PsGbaRegs_SetDisplayFrameIdx(ctx->regs, frame_idx);
    }
}

static void PsAppVideo_VdmaGeneralCallback(void *ref, u32 intr_mask) {
    PsAppVideoContext *ctx = (PsAppVideoContext *)ref;

    if (ctx == NULL) {
        return;
    }

    ctx->state->vdma_last_intr_mask = intr_mask;
    ctx->state->vdma_irq_count++;
    ctx->state->vdma_frame_update_pending = 1U;
    if ((intr_mask & XAXIVDMA_IXR_FRMCNT_MASK) != 0U)
        s_ps_app_video_vdma_frame_irq_count++;
    if ((intr_mask & XAXIVDMA_IXR_FRMCNT_MASK) && s_ps_app_video_ui_waiter != NULL) {
        BaseType_t wake = pdFALSE;
        vTaskNotifyGiveFromISR(s_ps_app_video_ui_waiter, &wake);
        portYIELD_FROM_ISR(wake);
    }
}

static void PsAppVideo_VdmaErrorCallback(void *ref, u32 err_mask) {
    PsAppVideoContext *ctx = (PsAppVideoContext *)ref;

    if (ctx == NULL) {
        return;
    }

    ctx->state->vdma_last_err_mask = err_mask;
    ctx->state->vdma_err_count++;
}

static UINTPTR PsAppVideo_CaptureBufferBaseAddr(u32 buf_idx) {
    return (UINTPTR)(PS_APP_FB_CAP_BRAM_BASE_ADDR +
                     ((buf_idx & 0x1U) * PS_APP_GBA_FB_CAPTURE_FRAME_BYTES));
}

static u32 PsAppVideo_ResolveBackbufferFrame(u32 display_frame_idx) {
    switch (display_frame_idx % 3U) {
        case 0U:
            return 2U;
        case 1U:
            return 0U;
        default:
            return 1U;
    }
}

static u32 PsAppVideo_SelectSafeFrame(PsAppVideoContext *ctx, u32 current_frame) {
    u32 preferred_frame;
    u32 idx;

    if ((ctx == NULL) || (ctx->vdma->frame_count == 0U)) {
        return 0U;
    }

    preferred_frame = PsAppVideo_ResolveBackbufferFrame(current_frame);
    if ((preferred_frame < ctx->vdma->frame_count) &&
        (preferred_frame != current_frame) &&
        ((ctx->state->pending_frame_idx >= ctx->vdma->frame_count) ||
         (ctx->state->pending_frame_idx == current_frame) ||
         (preferred_frame != ctx->state->pending_frame_idx))) {
        return preferred_frame;
    }

    for (idx = 0U; idx < ctx->vdma->frame_count; ++idx) {
        if (idx == current_frame) {
            continue;
        }
        if ((ctx->state->pending_frame_idx < ctx->vdma->frame_count) &&
            (ctx->state->pending_frame_idx != current_frame) &&
            (idx == ctx->state->pending_frame_idx)) {
            continue;
        }
        return idx;
    }

    return current_frame;
}

static void PsAppVideo_LoadCaptureShadowFromBram(u32 buf_idx) {
    volatile const u32 *src_words;
    u32 word_idx;
    u32 pixel_idx;

    src_words = (volatile const u32 *)(PS_APP_FB_CAP_BRAM_BASE_ADDR +
                                       ((buf_idx & 0x1U) * PS_APP_GBA_FB_CAPTURE_FRAME_BYTES));
    pixel_idx = 0U;
    for (word_idx = 0U; word_idx < PS_APP_GBA_FB_CAPTURE_WORDS; ++word_idx) {
        u32 packed = src_words[word_idx];
        s_ps_app_video_capture_shadow[pixel_idx++] = (u16)(packed & 0xFFFFU);
        s_ps_app_video_capture_shadow[pixel_idx++] = (u16)((packed >> 16) & 0xFFFFU);
    }
}


static u32 PsAppVideo_TicksToUs(u64 ticks) {
#if defined(COUNTS_PER_SECOND) && (COUNTS_PER_SECOND != 0)
    u64 scaled = (ticks * 1000000ULL) + ((u64)(COUNTS_PER_SECOND) / 2ULL);
    return (u32)(scaled / (u64)(COUNTS_PER_SECOND));
#else
    return (u32)ticks;
#endif
}

static void PsAppVideo_UpdateBlitStats(PsAppVideoContext *ctx,
                                       u32 prev_frame_seq,
                                       u32 frame_seq,
                                       u32 blit_us) {
    u32 seq_gap;

    if (ctx == NULL) {
        return;
    }

    if (!ctx->state->blit_count) ctx->state->blit_total_us = 0U;
    ++ctx->state->blit_count;
    ctx->state->window_copy_us += blit_us;
    ctx->state->blit_consecutive = 0U;
    if (ctx->state->perf_monitor) {
        u32 now = xTaskGetTickCount();
        u32 gap = now - ctx->state->blit_last_tick;
        if (gap > ctx->state->blit_max_gap_ticks) ctx->state->blit_max_gap_ticks = gap;
        ctx->state->blit_last_tick = now;
    }
    ctx->state->blit_last_us = blit_us;
    if (blit_us > ctx->state->blit_max_us) {
        ctx->state->blit_max_us = blit_us;
    }
    ctx->state->blit_total_us += blit_us;
    ctx->state->blit_average_us = ctx->state->blit_count ?
        (u32)(ctx->state->blit_total_us / ctx->state->blit_count) : 0U;

    if ((prev_frame_seq != 0U) && (frame_seq > prev_frame_seq)) {
        seq_gap = frame_seq - prev_frame_seq;
        if (seq_gap > ctx->state->blit_seq_gap_max) {
            ctx->state->blit_seq_gap_max = seq_gap;
        }
    }
}

/* Keep the order of blit_fault[] and the BLIT_WINDOW diagnostic fields. */
typedef enum {
    BLIT_NO_SAFE_FRAME,
    BLIT_SNAPSHOT_TIMEOUT,
    BLIT_BANK_CHANGED,
    BLIT_ROM_CHANGED,
    BLIT_WRITER_ACTIVE,
    BLIT_INVALID_DESCRIPTOR,
    BLIT_SUBMIT_FAILED,
    BLIT_OK
} PsAppBlitResult;

static void PsAppVideo_ReportBlit(PsAppBlitResult cause, u32 count, u32 sequence,
                                  u32 bank, u32 request) {
    static const char *const names[BLIT_OK] = {
        "NO_SAFE_FRAME", "SNAPSHOT_TIMEOUT", "BANK_CHANGED", "ROM_CHANGED",
        "WRITER_ACTIVE", "INVALID_DESCRIPTOR", "SUBMIT_FAILED"
    };
    const int skipped = cause == BLIT_NO_SAFE_FRAME || cause == BLIT_BANK_CHANGED ||
                        cause == BLIT_ROM_CHANGED || cause == BLIT_WRITER_ACTIVE;
    /* Limit each cause separately so routine skips never mask a new fault. */
    if (count > 5U && (count & 1023U) != 0U) return;
    PsLog_Event("video", skipped ? PS_LOG_WARN : PS_LOG_ERROR,
                "[BLIT] %s cause=%s seq=%u bank=%u request=%u count=%u\r\n",
                skipped ? "skipped" : "failed", names[cause], (unsigned)sequence,
                (unsigned)bank, (unsigned)request, (unsigned)count);
}

static PsAppBlitResult PsAppVideo_BlitCapturedFrameToHdmi(PsAppVideoContext *ctx,
                                                          const PsGbaFrameSnapshot *before) {
    u32 current_frame;
    u32 target_frame;
    u32 *fb32;
    u32 prev_frame_seq;
    u32 dst_y;
    u32 dst_x;
    XTime tick_begin;
    XTime tick_end;
    u32 frame_seq;
    u32 buf_idx;
    u32 bank;
    u32 rom_generation;
    PsGbaFrameSnapshot after;
    u32 after_seq;
    u32 shadow_hash;

    if ((ctx == NULL) || (before == NULL) || (ctx->rom == NULL) ||
        (ctx->vdma->is_ready == 0U) ||
        (ctx->vdma->source_mode != PS_HDMI_VDMA_SOURCE_GAME) ||
        (ctx->vdma->width != PS_APP_GBA_FRAME_WIDTH) ||
        (ctx->vdma->height != PS_APP_GBA_FRAME_HEIGHT) ||
        (ctx->vdma->line_stride_bytes < (PS_APP_GBA_FRAME_WIDTH * sizeof(u32)))) {
        return BLIT_INVALID_DESCRIPTOR;
    }

    if (((before->status & GBA_FRAME_STATUS_VALID) == 0U) ||
        ((before->status & GBA_FRAME_STATUS_PARTIAL) != 0U) ||
        ((before->status & GBA_FRAME_STATUS_ERROR) != 0U)) {
        return BLIT_INVALID_DESCRIPTOR;
    }
    bank = ((before->status & GBA_FRAME_STATUS_PUBLISHED_BANK1) != 0U) ? 1U : 0U;
    if (((bank == 0U) && ((before->status & GBA_FRAME_STATUS_BANK0_WRITING) != 0U)) ||
        ((bank == 1U) && ((before->status & GBA_FRAME_STATUS_BANK1_WRITING) != 0U))) {
        return BLIT_WRITER_ACTIVE;
    }
    frame_seq = before->sequence;
    buf_idx = bank;
    rom_generation = ctx->rom->generation;

    XTime_GetTime(&tick_begin);
    prev_frame_seq = ctx->state->fbcap_last_frame_seq;

    current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (current_frame >= ctx->vdma->frame_count) {
        current_frame = 0U;
    }
    target_frame = PsAppVideo_SelectSafeFrame(ctx, current_frame);
    if ((target_frame >= ctx->vdma->frame_count) ||
        (target_frame == current_frame)) {
        return BLIT_NO_SAFE_FRAME;
    }

    fb32 = (u32 *)ctx->vdma->frame_addrs[target_frame];
    PsAppVideo_LoadCaptureShadowFromBram(buf_idx);
    ctx->frame_snapshot_request_sequence++;
    if (ctx->frame_snapshot_request_sequence == 0U) {
        ctx->frame_snapshot_request_sequence = 1U;
    }
    after_seq = ctx->frame_snapshot_request_sequence;
    if (PsGbaRegs_ReadFrameSnapshot(ctx->regs,
                                    after_seq,
                                    PS_APP_VIDEO_FRAME_SNAPSHOT_TIMEOUT_MS,
                                    &after) != XST_SUCCESS) {
        return BLIT_SNAPSHOT_TIMEOUT;
    }
    {
        u32 writer_mask = (bank == 0U) ? GBA_FRAME_STATUS_BANK0_WRITING :
                                        GBA_FRAME_STATUS_BANK1_WRITING;
        if (((after.status & GBA_FRAME_STATUS_VALID) == 0U) ||
            ((after.status & GBA_FRAME_STATUS_PARTIAL) != 0U) ||
            ((after.status & GBA_FRAME_STATUS_ERROR) != 0U) ||
            (after.bank_generation[bank] != before->bank_generation[bank]) ||
            (after.rom_epoch != before->rom_epoch) ||
            ((after.status & writer_mask) != 0U)) {
            if (after.rom_epoch != before->rom_epoch) return BLIT_ROM_CHANGED;
            if (after.bank_generation[bank] != before->bank_generation[bank]) return BLIT_BANK_CHANGED;
            if ((after.status & writer_mask) != 0U) return BLIT_WRITER_ACTIVE;
            return BLIT_INVALID_DESCRIPTOR;
        }
    }

    /* Upload and hash the full 240x160 source raster in one pass. */
    shadow_hash = 2166136261U;
    for (dst_y = 0U; dst_y < PS_APP_GBA_FRAME_HEIGHT; ++dst_y) {
        u32 *dst_row = (u32 *)((UINTPTR)fb32 +
                               dst_y * ctx->vdma->line_stride_bytes);
        const u16 *src_row =
            &s_ps_app_video_capture_shadow[dst_y * PS_APP_GBA_FRAME_WIDTH];
        for (dst_x = 0U; dst_x < PS_APP_GBA_FRAME_WIDTH; ++dst_x) {
            u16 source_pixel = src_row[dst_x];
            dst_row[dst_x] = PsAppVideo_ConvertRgb565ToXrgb8888(source_pixel);
            shadow_hash ^= source_pixel;
            shadow_hash *= 16777619U;
        }
    }
    /* The source hash and BRAM remain pristine. Never touch scanout. */
    PsHud_Game((uint32_t *)fb32,ctx->vdma->line_stride_bytes);
    Xil_DCacheFlushRange((INTPTR)fb32, (INTPTR)ctx->vdma->frame_size_bytes);

    if ((ctx->rom->is_loading != 0U) ||
        (ctx->rom->generation != rom_generation)) {
        return BLIT_ROM_CHANGED;
    }
    if (PsAppVideo_RequestFrameLocked(ctx, target_frame) != XST_SUCCESS) {
        return BLIT_SUBMIT_FAILED;
    }

    s_ps_app_video_frame_clear_generation[target_frame] = rom_generation;
    XTime_GetTime(&tick_end);
    if (ctx->state->blit_shadow_hash_valid != 0U) {
        if ((shadow_hash != ctx->state->blit_shadow_hash_last) &&
            (ctx->state->blit_shadow_hash_change_count < 0xFFFFFFFFU)) {
            ctx->state->blit_shadow_hash_change_count++;
        }
    } else {
        ctx->state->blit_shadow_hash_valid = 1U;
    }
    ctx->state->blit_shadow_hash_last = shadow_hash;
    PsAppVideo_UpdateBlitStats(ctx, prev_frame_seq, frame_seq,
                               PsAppVideo_TicksToUs((u64)(tick_end - tick_begin)));
    ctx->state->fbcap_last_frame_seq = frame_seq;
    ctx->state->fbcap_last_buf_idx = (u8)(buf_idx & 0x1U);
    ctx->state->fbcap_last_frame_idx = (u8)target_frame;
    return BLIT_OK;
}

static XStatus PsAppVideo_InitInterruptsLocked(PsAppVideoContext *ctx) {
    XStatus status;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) || (ctx->vdma->is_ready == 0U)) {
        return XST_FAILURE;
    }

    if ((PS_APP_VDMA_READ_INTR_ID == 0U) || (PS_APP_VDMA_READ_INTR_PARENT == 0U)) {
        return XST_FAILURE;
    }

    ctx->state->vdma_irq_count = 0U;
    ctx->state->vdma_err_count = 0U;
    ctx->state->vdma_last_intr_mask = 0U;
    ctx->state->vdma_last_err_mask = 0U;
    s_ps_app_video_vdma_frame_irq_count = 0U;

    XAxiVdma_IntrDisable(&ctx->vdma->vdma, XAXIVDMA_IXR_ALL_MASK, XAXIVDMA_READ);
    XAxiVdma_IntrClear(&ctx->vdma->vdma, XAXIVDMA_IXR_ALL_MASK, XAXIVDMA_READ);

    status = XAxiVdma_SetCallBack(&ctx->vdma->vdma,
                                  XAXIVDMA_HANDLER_GENERAL,
                                  (void *)PsAppVideo_VdmaGeneralCallback,
                                  (void *)ctx,
                                  XAXIVDMA_READ);
    if (status != XST_SUCCESS) {
        return status;
    }

    status = XAxiVdma_SetCallBack(&ctx->vdma->vdma,
                                  XAXIVDMA_HANDLER_ERROR,
                                  (void *)PsAppVideo_VdmaErrorCallback,
                                  (void *)ctx,
                                  XAXIVDMA_READ);
    if (status != XST_SUCCESS) {
        return status;
    }

    /* IRQ threshold is one frame. Keep CR.FrmCntEn clear for continuous MM2S. */
    status = XSetupInterruptSystem(&ctx->vdma->vdma,
                                   (void *)XAxiVdma_ReadIntrHandler,
                                   PS_APP_VDMA_READ_INTR_ID,
                                   PS_APP_VDMA_READ_INTR_PARENT,
                                   XINTERRUPT_DEFAULT_PRIORITY);
    if (status != XST_SUCCESS) {
        return status;
    }

    {
        XAxiVdma_FrameCounter counter = {0};
        counter.ReadFrameCount = 1U;
        counter.WriteFrameCount = 1U;
        if (XAxiVdma_SetFrameCounter(&ctx->vdma->vdma, &counter) != XST_SUCCESS)
            return XST_FAILURE;
    }
    if (PsAppVideo_SetFrameCountStopLocked(ctx, 0U) != XST_SUCCESS)
        return XST_FAILURE;
    XAxiVdma_IntrClear(&ctx->vdma->vdma, XAXIVDMA_IXR_ALL_MASK, XAXIVDMA_READ);
    XAxiVdma_IntrEnable(&ctx->vdma->vdma, PS_APP_VDMA_READ_IRQ_MASK, XAXIVDMA_READ);
    PsAppVideo_UpdateDisplayFrameState(ctx);
    PsLog_Event("vdma", PS_LOG_INFO, "[VDMA] interrupt mode: per-frame and error IRQ enabled\r\n");
    return XST_SUCCESS;
}

XStatus PsAppVideo_InitDisplay(PsAppVideoContext *ctx,
                               u32 vdma_base_addr,
                               UINTPTR video_core_register_base,
                               UINTPTR frame0_addr,
                               u32 frame_stride_bytes,
                               u32 width,
                               u32 height,
                               u32 bytes_per_pixel) {
    XStatus status;

    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) return XST_INVALID_PARAM;
    status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsHdmiVdma_Init(ctx->vdma,
                             vdma_base_addr,
                             video_core_register_base,
                             frame0_addr,
                             frame_stride_bytes,
                             width,
                             height,
                             bytes_per_pixel);
    if (status == XST_SUCCESS) {
        status = PsAppVideo_InitInterruptsLocked(ctx);
    }
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}
XStatus PsAppVideo_DisconnectOutput(PsAppVideoContext *ctx) {
    if (!ctx || !ctx->vdma) return XST_INVALID_PARAM;
    XStatus status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    /* HPD loss does not stop the local pixel clock. Drain the route before
     * gating TX so the next SOF cannot terminate a partial line/frame. */
    XStatus drain = PsAppVideo_StopAtFrameBoundaryLocked(ctx);
    status = PsHdmiVdma_Disconnect(ctx->vdma);
    PsAppVideo_GiveVdmaOwnerLock();
    return status == XST_SUCCESS ? drain : status;
}

XStatus PsAppVideo_ApplyOutputMode(PsAppVideoContext *ctx,
                                    const PsAppVideoModeProfile *profile,
                                    const VideoEdidSelection *selection) {
    XStatus status;

    if ((ctx == NULL) || (ctx->vdma == NULL) || (profile == NULL) ||
        (selection == NULL)) {
        return XST_INVALID_PARAM;
    }
    status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) {
        return (status == XST_TIMEOUT) ? XST_DEVICE_BUSY : status;
    }
    status = PsAppVideo_StopAtFrameBoundaryLocked(ctx);
    if (status == XST_SUCCESS)
        status = PsHdmiVdma_ApplyOutputMode(ctx->vdma, profile, selection);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

static XStatus PsAppVideo_SetSourceModeLocked(PsAppVideoContext *ctx, u8 source_mode) {
    XStatus status;
    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) return XST_INVALID_PARAM;
    if (ctx->vdma->source_mode == source_mode) return XST_SUCCESS;
    status = PsAppVideo_StopAtFrameBoundaryLocked(ctx);
    if (status == XST_SUCCESS)
        status = PsHdmiVdma_SetSourceMode(ctx->vdma, source_mode);
    if (status != XST_SUCCESS) return status;
    memset(s_ps_app_video_frame_clear_generation, 0,
           sizeof(s_ps_app_video_frame_clear_generation));
    ctx->state->fbcap_last_frame_idx = 0xFFU;
    ctx->state->fbcap_last_buf_idx = 0xFFU;
    s_ps_app_video_scanned_generation = 0U;
    PsAppVideo_SyncDisplayFrameLocked(ctx);
    return XST_SUCCESS;
}

XStatus PsAppVideo_SetSourceMode(PsAppVideoContext *ctx, u8 source_mode) {
    XStatus status;
    if ((ctx == NULL) || (ctx->vdma == NULL) ||
        (source_mode > PS_APP_VIDEO_SOURCE_GAME)) {
        return XST_INVALID_PARAM;
    }
    if (ctx->vdma->source_mode == source_mode) return XST_SUCCESS;
    status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsAppVideo_SetSourceModeLocked(ctx, source_mode);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

XStatus PsAppVideo_InitInterrupts(PsAppVideoContext *ctx) {
    XStatus status;

    status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsAppVideo_InitInterruptsLocked(ctx);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

static XStatus PsAppVideo_RequestFrameLocked(PsAppVideoContext *ctx, u32 frame_idx) {
    BaseType_t use_critical;
    XStatus status;
    u32 current_frame;
    u32 requested_frame;
    u32 park_pointer;
    u32 vdma_control;
    u32 vdma_status;
    u32 rollback_frame;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) || (ctx->vdma->is_ready == 0U)) {
        return XST_FAILURE;
    }

    if (frame_idx >= ctx->vdma->frame_count) {
        frame_idx = 0U;
    }

    vdma_status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
    vdma_control = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr + XAXIVDMA_TX_OFFSET,
                                     XAXIVDMA_CR_OFFSET);
    park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                    XAXIVDMA_PARKPTR_OFFSET);
    requested_frame = park_pointer & XAXIVDMA_PARKPTR_READREF_MASK;
    current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (current_frame >= ctx->vdma->frame_count) {
        current_frame = 0U;
    }

    /*
     * PARKPTR contains two independent values: the requested read frame in
     * bits [4:0] and the frame currently being read in bits [20:16].  The
     * current-frame value can equal the requested frame while an older park
     * request is still pending.  Do not return early in that state: rewrite
     * the request so a stale target cannot switch the display later.
     */
    if (((vdma_status & XAXIVDMA_SR_HALTED_MASK) == 0U) &&
        ((vdma_control & XAXIVDMA_CR_RUNSTOP_MASK) != 0U) &&
        ((vdma_control & XAXIVDMA_CR_TAIL_EN_MASK) == 0U) &&
        (requested_frame == frame_idx) &&
        (current_frame == frame_idx)) {
        ctx->state->pending_frame_idx = (u8)frame_idx;
        return XST_SUCCESS;
    }

    use_critical = (xTaskGetSchedulerState() != taskSCHEDULER_NOT_STARTED) ? pdTRUE : pdFALSE;
    if (use_critical != pdFALSE) {
        taskENTER_CRITICAL();
    }

    status = PsHdmiVdma_Park(ctx->vdma, frame_idx);
    park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                    XAXIVDMA_PARKPTR_OFFSET);
    requested_frame = park_pointer & XAXIVDMA_PARKPTR_READREF_MASK;
    if ((status == XST_SUCCESS) && (requested_frame != frame_idx)) {
        /* The driver writes PARKPTR before changing the channel mode.  Treat
         * a failed readback as a failed request instead of publishing a stale
         * pending frame index to the UI. */
        status = XST_FAILURE;
        PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] park target readback mismatch: want=%u got=%u park=0x%08x\r\n",
                   (unsigned int)frame_idx,
                   (unsigned int)requested_frame,
                   (unsigned int)park_pointer);
    }
    if (status != XST_SUCCESS) {
        vdma_status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
        vdma_control = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr + XAXIVDMA_TX_OFFSET,
                                         XAXIVDMA_CR_OFFSET);
        park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                        XAXIVDMA_PARKPTR_OFFSET);
        requested_frame = park_pointer & XAXIVDMA_PARKPTR_READREF_MASK;
        current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
        if (current_frame >= ctx->vdma->frame_count) {
            current_frame = 0U;
        }
        if (((vdma_status & XAXIVDMA_SR_HALTED_MASK) == 0U) &&
            ((vdma_control & XAXIVDMA_CR_RUNSTOP_MASK) != 0U) &&
            ((vdma_control & XAXIVDMA_CR_TAIL_EN_MASK) == 0U) &&
            (requested_frame == frame_idx) &&
            (current_frame == frame_idx)) {
            status = XST_SUCCESS;
        } else {
            /*
             * XAxiVdma_StartParking() writes PARKPTR before it asks the
             * channel to enter parking mode.  If that second step fails, the
             * write can survive even though the request is reported failed.
             * Restore the observed current frame instead of the old requested
             * value: the old value may itself be the stale target we are
             * trying to remove.
             */
            rollback_frame = current_frame;
            park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                            XAXIVDMA_PARKPTR_OFFSET);
            park_pointer &= ~XAXIVDMA_PARKPTR_READREF_MASK;
            park_pointer |= rollback_frame & XAXIVDMA_PARKPTR_READREF_MASK;
            XAxiVdma_WriteReg(ctx->vdma->vdma.BaseAddr,
                              XAXIVDMA_PARKPTR_OFFSET,
                              park_pointer);
            park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                            XAXIVDMA_PARKPTR_OFFSET);
            requested_frame = park_pointer & XAXIVDMA_PARKPTR_READREF_MASK;
            if (requested_frame != rollback_frame) {
                PsLog_Event("vdma", PS_LOG_ERROR, "[VDMA] park rollback readback mismatch: want=%u got=%u park=0x%08x\r\n",
                           (unsigned int)rollback_frame,
                           (unsigned int)requested_frame,
                           (unsigned int)park_pointer);
            }
        }
    }
    if (status == XST_SUCCESS) {
        ctx->state->pending_frame_idx = (u8)frame_idx;
    }

    if (use_critical != pdFALSE) {
        taskEXIT_CRITICAL();
    }

    return status;
}

XStatus PsAppVideo_RequestFrame(PsAppVideoContext *ctx, u32 frame_idx) {
    XStatus status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsAppVideo_RequestFrameLocked(ctx, frame_idx);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

static void PsAppVideo_AttemptRecoverLocked(PsAppVideoContext *ctx,
                                             u32 vdma_status,
                                             u32 vdma_errs) {
    u32 is_halted;

    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) {
        return;
    }

    is_halted = (vdma_status & XAXIVDMA_SR_HALTED_MASK) ? 1U : 0U;
    /* A drained stream remains parked until the next mode commit. */
    if (!ctx->vdma->stream_enabled && !vdma_errs) return;
    if ((vdma_errs == 0U) && (is_halted == 0U)) {
        return;
    }

    PsLog_Event("vdma", PS_LOG_WARN, "[VDMA] recover: sr=0x%08x err=0x%03x halted=%u\r\n",
               (unsigned int)vdma_status,
               (unsigned int)vdma_errs,
               (unsigned int)is_halted);

    if (vdma_errs != 0U) {
        (void)XAxiVdma_ClearDmaChannelErrors(&ctx->vdma->vdma, XAXIVDMA_READ, vdma_errs);
    }

    if (is_halted != 0U) {
        /*
         * 恢复时只重新启动连续输出通道，不要重新打开 FrameCounter。
         * 之前黑屏的根因就是在 recover 路径里把 FRMCNT_EN 重新拉起，
         * 导致 VDMA 反复“启动后又按固定帧数停机”。
         */
        (void)XAxiVdma_DmaStart(&ctx->vdma->vdma, XAXIVDMA_READ);
    }

    (void)PsAppVideo_RequestFrameLocked(ctx, 0U);
    /* 恢复后重新打开 error irq，继续监控真实的 DMA 故障。 */
    XAxiVdma_IntrClear(&ctx->vdma->vdma, XAXIVDMA_IXR_ALL_MASK, XAXIVDMA_READ);
    XAxiVdma_IntrEnable(&ctx->vdma->vdma, PS_APP_VDMA_READ_IRQ_MASK, XAXIVDMA_READ);
    PsAppVideo_UpdateDisplayFrameState(ctx);
}

void PsAppVideo_AttemptRecover(PsAppVideoContext *ctx, u32 vdma_status, u32 vdma_errs) {
    if (PsAppVideo_TakeVdmaOwnerLock() != XST_SUCCESS) return;
    PsAppVideo_AttemptRecoverLocked(ctx, vdma_status, vdma_errs);
    PsAppVideo_GiveVdmaOwnerLock();
}

static void PsAppVideo_SyncDisplayFrameLocked(PsAppVideoContext *ctx) {
    PsAppVideo_UpdateDisplayFrameState(ctx);
    if ((ctx != NULL) && (ctx->state != NULL)) ctx->state->vdma_frame_update_pending = 0U;
}

void PsAppVideo_SyncDisplayFrame(PsAppVideoContext *ctx) {
    if (PsAppVideo_TakeVdmaOwnerLock() != XST_SUCCESS) return;
    PsAppVideo_SyncDisplayFrameLocked(ctx);
    PsAppVideo_GiveVdmaOwnerLock();
}

XStatus PsAppVideo_BeginUiFrameUpdate(PsAppVideoContext *ctx,
                                      PsAppVideoUiFrameUpdate *update) {
    XStatus status;
    UINTPTR source_addr;
    UINTPTR target_addr;
    u32 current_frame;
    u32 target_frame;

    if (update == NULL) {
        return XST_INVALID_PARAM;
    }
    memset(update, 0, sizeof(*update));
    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U) ||
        (ctx->vdma->frame_count < 2U) ||
        (ctx->vdma->frame_size_bytes == 0U)) {
        return XST_FAILURE;
    }

    status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) {
        return status;
    }
    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U) ||
        (ctx->vdma->frame_count < 2U) ||
        (ctx->vdma->frame_size_bytes == 0U)) {
        PsAppVideo_GiveVdmaOwnerLock();
        return XST_FAILURE;
    }
    if ((ctx->rom != NULL) && (ctx->rom->loaded == 0U) &&
        (ctx->vdma->source_mode == PS_HDMI_VDMA_SOURCE_GAME)) {
        status = PsAppVideo_SetSourceModeLocked(ctx, PS_HDMI_VDMA_SOURCE_UI);
        if (status != XST_SUCCESS) {
            PsAppVideo_GiveVdmaOwnerLock();
            return status;
        }
    }

    current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (current_frame >= ctx->vdma->frame_count) {
        current_frame = 0U;
    }
    target_frame = PsAppVideo_SelectSafeFrame(ctx, current_frame);
    if ((target_frame >= ctx->vdma->frame_count) ||
        (target_frame == current_frame)) {
        PsAppVideo_GiveVdmaOwnerLock();
        return XST_FAILURE;
    }

    source_addr = ctx->vdma->frame_addrs[current_frame];
    target_addr = ctx->vdma->frame_addrs[target_frame];
    if ((source_addr == 0U) || (target_addr == 0U) ||
        (source_addr == target_addr)) {
        PsAppVideo_GiveVdmaOwnerLock();
        return XST_FAILURE;
    }

    Xil_DCacheInvalidateRange((INTPTR)source_addr, (INTPTR)ctx->vdma->frame_size_bytes);
    memcpy((void *)target_addr, (const void *)source_addr, ctx->vdma->frame_size_bytes);
    Xil_DCacheFlushRange((INTPTR)target_addr, (INTPTR)ctx->vdma->frame_size_bytes);

    update->video = ctx;
    update->source_frame_idx = current_frame;
    update->target_frame_idx = target_frame;
    update->active = 1U;
    return XST_SUCCESS;
}

void PsAppVideo_AbortUiFrameUpdate(PsAppVideoUiFrameUpdate *update) {
    PsAppVideoContext *ctx;
    u32 current_frame;

    if ((update == NULL) || (update->active == 0U)) {
        return;
    }
    ctx = update->video;
    if ((PsAppVideo_IsCoreContextValid(ctx) != 0U) &&
        (ctx->vdma->is_ready != 0U) &&
        (update->target_frame_idx < ctx->vdma->frame_count) &&
        (ctx->vdma->frame_size_bytes != 0U)) {
        current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
        if (current_frame >= ctx->vdma->frame_count) {
            current_frame = update->source_frame_idx;
        }
        if ((current_frame < ctx->vdma->frame_count) &&
            (current_frame != update->target_frame_idx)) {
            UINTPTR source_addr = ctx->vdma->frame_addrs[current_frame];
            UINTPTR target_addr = ctx->vdma->frame_addrs[update->target_frame_idx];
            Xil_DCacheInvalidateRange((INTPTR)source_addr, (INTPTR)ctx->vdma->frame_size_bytes);
            memcpy((void *)target_addr, (const void *)source_addr, ctx->vdma->frame_size_bytes);
            Xil_DCacheFlushRange((INTPTR)target_addr, (INTPTR)ctx->vdma->frame_size_bytes);
        }
    }

    update->active = 0U;
    update->video = NULL;
    PsAppVideo_GiveVdmaOwnerLock();
}

XStatus PsAppVideo_EndUiFrameUpdate(PsAppVideoUiFrameUpdate *update) {
    PsAppVideoContext *ctx;
    XStatus status;

    if ((update == NULL) || (update->active == 0U) || (update->video == NULL)) {
        return XST_INVALID_PARAM;
    }
    ctx = update->video;
    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U) ||
        (update->target_frame_idx >= ctx->vdma->frame_count)) {
        PsAppVideo_AbortUiFrameUpdate(update);
        return XST_FAILURE;
    }

    status = PsAppVideo_RequestFrameLocked(ctx, update->target_frame_idx);
    if (status != XST_SUCCESS) {
        PsAppVideo_AbortUiFrameUpdate(update);
        return status;
    }
    PsAppVideo_SyncDisplayFrameLocked(ctx);
    update->active = 0U;
    update->video = NULL;
    PsAppVideo_GiveVdmaOwnerLock();
    return XST_SUCCESS;
}

static XStatus PsAppVideo_RenderBootFramesLocked(PsAppVideoContext *ctx) {
    XStatus status;

    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) {
        return XST_FAILURE;
    }
    status = PsAppVideo_SetSourceModeLocked(ctx, PS_HDMI_VDMA_SOURCE_UI);
    if (status != XST_SUCCESS) return status;

    status = PsAppVideo_FillAllFramesLocked(ctx, 0x00000000U);
    if (status != XST_SUCCESS) {
        return status;
    }

    (void)PsAppVideo_RequestFrameLocked(ctx, 0U);
    PsAppVideo_SyncDisplayFrameLocked(ctx);
    return XST_SUCCESS;
}

XStatus PsAppVideo_RenderBootFrames(PsAppVideoContext *ctx) {
    XStatus status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsAppVideo_RenderBootFramesLocked(ctx);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

void PsAppVideo_PresentCapturedFrameIfReady(PsAppVideoContext *ctx) {
    PsGbaFrameSnapshot snapshot;
    u32 last_seq;
    u32 sampled_buf_idx;
    u32 request_sequence;
    u32 current_frame;
    u32 channel_status;
    u32 park_pointer;
    u32 requested_frame;

    if ((PsAppVideo_IsPresentContextValid(ctx) == 0U) ||
        (ctx->rom->loaded == 0U) ||
        (ctx->rom->is_loading != 0U) ||
        (ctx->rom->load_result == (u8)PS_APP_ROM_LOAD_RESULT_RUNNING) ||
        (ctx->rom->load_result == (u8)PS_APP_ROM_LOAD_RESULT_FAILED)) {
        return;
    }
    if (ctx->vdma->source_mode != PS_HDMI_VDMA_SOURCE_GAME &&
        (PsAppVideo_SetSourceMode(ctx, PS_HDMI_VDMA_SOURCE_GAME) != XST_SUCCESS)) {
        return;
    }
    if (PsAppVideo_TakeVdmaOwnerLock() != XST_SUCCESS) return;

    /* Keep the first complete frame requested until VDMA is scanning it. */
    if (s_ps_app_video_scanned_generation != ctx->rom->generation &&
        PsAppVideo_GameFrameSubmittedLocked(ctx)) {
        u32 first_frame = ctx->state->fbcap_last_frame_idx;
        current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
        if (current_frame >= ctx->vdma->frame_count) {
            current_frame = 0U;
        }
        channel_status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
        if ((current_frame != first_frame) ||
            ((channel_status & XAXIVDMA_SR_HALTED_MASK) != 0U)) {
            /* UI flush completion can race the source handoff and leave its
             * old frame parked after the first GBA blit. Reassert the game
             * frame once if that stale park target is still selected; do not
             * wait forever for a frame that VDMA was never asked to scan. */
            if ((current_frame != first_frame) &&
                ((channel_status & XAXIVDMA_SR_HALTED_MASK) == 0U)) {
                park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr,
                                                 XAXIVDMA_PARKPTR_OFFSET);
                requested_frame = park_pointer & XAXIVDMA_PARKPTR_READREF_MASK;
                if (requested_frame != first_frame) {
                    (void)PsAppVideo_RequestFrameLocked(ctx, first_frame);
                }
            }
            PsAppVideo_GiveVdmaOwnerLock();
            return;
        }
        s_ps_app_video_scanned_generation = ctx->rom->generation;
    }

    ctx->frame_snapshot_request_sequence++;
    if (ctx->frame_snapshot_request_sequence == 0U) {
        ctx->frame_snapshot_request_sequence = 1U;
    }
    request_sequence = ctx->frame_snapshot_request_sequence;
    if (PsGbaRegs_ReadFrameSnapshot(ctx->regs,
                                    request_sequence,
                                    PS_APP_VIDEO_FRAME_SNAPSHOT_TIMEOUT_MS,
                                    &snapshot) != XST_SUCCESS) {
        const u32 count = ++ctx->state->blit_fault[BLIT_SNAPSHOT_TIMEOUT];
        PsAppVideo_GiveVdmaOwnerLock();
        /* No valid sequence or bank exists before the first snapshot. */
        if (count <= 5U || (count & 1023U) == 0U)
            PsLog_Event("video", PS_LOG_ERROR,
                        "[BLIT] failed cause=SNAPSHOT_TIMEOUT phase=before request=%u count=%u\r\n",
                        (unsigned)request_sequence, (unsigned)count);
        return;
    }
    ctx->state->fbcap_snapshot_status = snapshot.status;
    ctx->state->fbcap_snapshot_seq = snapshot.sequence;
    ctx->state->fbcap_bank_generation[0] = snapshot.bank_generation[0];
    ctx->state->fbcap_bank_generation[1] = snapshot.bank_generation[1];
    ctx->state->fbcap_snapshot_rom_epoch = snapshot.rom_epoch;
    ctx->state->fbcap_published_bank = (u8)(((snapshot.status & GBA_FRAME_STATUS_PUBLISHED_BANK1) != 0U) ? 1U : 0U);
    ctx->state->fbcap_snapshot_valid = 1U;

    sampled_buf_idx = ctx->state->fbcap_published_bank;
    last_seq = ctx->state->fbcap_last_frame_seq;
    if ((snapshot.sequence == 0U) ||
        ((snapshot.status & GBA_FRAME_STATUS_VALID) == 0U) ||
        ((snapshot.status & GBA_FRAME_STATUS_PARTIAL) != 0U) ||
        ((snapshot.status & GBA_FRAME_STATUS_ERROR) != 0U)) {
        const u32 count = snapshot.sequence != 0U ?
                          ++ctx->state->blit_fault[BLIT_INVALID_DESCRIPTOR] : 0U;
        PsAppVideo_GiveVdmaOwnerLock();
        if (snapshot.sequence != 0U)
            PsAppVideo_ReportBlit(BLIT_INVALID_DESCRIPTOR, count, snapshot.sequence,
                                  sampled_buf_idx, request_sequence);
        return;
    }
    if (snapshot.sequence == last_seq) {
        // A sequence that has not advanced is the previous published image.
        // Never re-blit it after a ROM switch while waiting for the new game's
        // first complete capture.
        PsAppVideo_GiveVdmaOwnerLock();
        return;
    }
    if ((last_seq != 0U) && (snapshot.sequence < last_seq)) {
        if (ctx->state->blit_seq_glitch_drop < 0xFFFFFFFFU) {
            ctx->state->blit_seq_glitch_drop++;
        }
    }

    const PsAppBlitResult result = PsAppVideo_BlitCapturedFrameToHdmi(ctx, &snapshot);
    if (result != BLIT_OK) {
        const u32 count = ++ctx->state->blit_fault[result];
        const u32 last_request = ctx->frame_snapshot_request_sequence;
        if (ctx->state->perf_monitor && ++ctx->state->blit_consecutive > ctx->state->blit_peak_fail)
            ctx->state->blit_peak_fail = ctx->state->blit_consecutive;
        PsAppVideo_GiveVdmaOwnerLock();
        PsAppVideo_ReportBlit(result, count, snapshot.sequence, sampled_buf_idx, last_request);
        return;
    }
    PsAppVideo_GiveVdmaOwnerLock();
}

static XStatus PsAppVideo_FillFrameLocked(PsAppVideoContext *ctx,
                                              u32 frame_idx,
                                              u32 color_xrgb8888) {
    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) return XST_FAILURE;
    return PsHdmiVdma_FillFrame(ctx->vdma, frame_idx, color_xrgb8888);
}

static XStatus PsAppVideo_FillAllFramesLocked(PsAppVideoContext *ctx,
                                               u32 color_xrgb8888) {
    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) return XST_FAILURE;
    return PsHdmiVdma_FillAllFrames(ctx->vdma, color_xrgb8888);
}

XStatus PsAppVideo_FillFrame(PsAppVideoContext *ctx, u32 frame_idx, u32 color_xrgb8888) {
    XStatus status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsAppVideo_FillFrameLocked(ctx, frame_idx, color_xrgb8888);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

XStatus PsAppVideo_FillAllFrames(PsAppVideoContext *ctx, u32 color_xrgb8888) {
    XStatus status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    status = PsAppVideo_FillAllFramesLocked(ctx, color_xrgb8888);
    PsAppVideo_GiveVdmaOwnerLock();
    return status;
}

XStatus PsAppVideo_GetVdmaStatus(PsAppVideoContext *ctx,
                                 u32 *current_frame_out,
                                 u32 *status_out,
                                 u32 *error_mask_out) {
    XStatus status;
    u32 current_frame;
    u32 channel_status;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) || (ctx->vdma->is_ready == 0U)) {
        return XST_FAILURE;
    }
    status = PsAppVideo_TakeVdmaOwnerLock();
    if (status != XST_SUCCESS) return status;
    channel_status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
    current_frame = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    if (current_frame >= ctx->vdma->frame_count) current_frame = 0U;
    if (current_frame_out != NULL) *current_frame_out = current_frame;
    if (status_out != NULL) *status_out = channel_status;
    if (error_mask_out != NULL) *error_mask_out = channel_status & XAXIVDMA_SR_ERR_ALL_MASK;
    PsAppVideo_GiveVdmaOwnerLock();
    return XST_SUCCESS;
}

XStatus PsAppVideo_ReadVdmaDiagnostics(PsAppVideoContext *ctx,
                                       PsAppVideoVdmaDiagnostics *out) {
    UINTPTR channel_base;
    UINTPTR config_base;
    u32 frame_idx;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) ||
        (ctx->vdma->is_ready == 0U) || (out == NULL)) {
        return XST_INVALID_PARAM;
    }

    /*
     * Diagnostic register reads are observational MMIO accesses. Do not take
     * the frame-owner mutex: the same-priority render/present tasks can
     * continuously reacquire it and starve console diagnostics.
     */
    channel_base = ctx->vdma->vdma.BaseAddr + XAXIVDMA_TX_OFFSET;
    config_base = ctx->vdma->vdma.BaseAddr + XAXIVDMA_MM2S_ADDR_OFFSET;
    out->control_reg = XAxiVdma_ReadReg(channel_base, XAXIVDMA_CR_OFFSET);
    out->channel_status_reg = XAxiVdma_ReadReg(channel_base, XAXIVDMA_SR_OFFSET);
    out->status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
    out->error_mask = out->channel_status_reg & XAXIVDMA_SR_ERR_ALL_MASK;
    out->vertical_size = XAxiVdma_ReadReg(config_base, XAXIVDMA_VSIZE_OFFSET);
    out->horizontal_size = XAxiVdma_ReadReg(config_base, XAXIVDMA_HSIZE_OFFSET);
    out->stride_frame_delay = XAxiVdma_ReadReg(config_base, XAXIVDMA_STRD_FRMDLY_OFFSET);
    out->park_pointer = XAxiVdma_ReadReg(ctx->vdma->vdma.BaseAddr, XAXIVDMA_PARKPTR_OFFSET);
    out->frame_start[0] = XAxiVdma_ReadReg(config_base, XAXIVDMA_START_ADDR_OFFSET);
    out->frame_start[1] = XAxiVdma_ReadReg(config_base, XAXIVDMA_START_ADDR_OFFSET + 4U);
    out->frame_start[2] = XAxiVdma_ReadReg(config_base, XAXIVDMA_START_ADDR_OFFSET + 8U);
    frame_idx = XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ);
    out->current_frame = (frame_idx < ctx->vdma->frame_count) ? frame_idx : 0U;
    return XST_SUCCESS;
}

u32 PsAppVideo_DefaultCaptureBuffer(PsAppVideoContext *ctx) {
    u32 seq;
    u32 buf_idx;

    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) {
        return 0U;
    }

    if ((ctx->state->fbcap_last_frame_seq != 0U) && (ctx->state->fbcap_last_buf_idx < 2U)) {
        return ctx->state->fbcap_last_buf_idx;
    }

    PsAppVideo_ReadCaptureStatus(ctx, &seq, &buf_idx);
    (void)seq;
    return buf_idx & 0x1U;
}

u32 PsAppVideo_DefaultFrameIndex(PsAppVideoContext *ctx) {
    u32 frame_idx;

    if (PsAppVideo_IsCoreContextValid(ctx) == 0U) {
        return 0U;
    }

    if ((ctx->vdma->frame_count != 0U) && (ctx->state->display_frame_idx < ctx->vdma->frame_count)) {
        return ctx->state->display_frame_idx;
    }

    if (ctx->vdma->is_ready == 0U) {
        return 0U;
    }

    if (PsAppVideo_GetVdmaStatus(ctx, &frame_idx, NULL, NULL) != XST_SUCCESS) {
        return 0U;
    }
    return frame_idx;
}

void PsAppVideo_ReadCaptureStatus(PsAppVideoContext *ctx, u32 *seq_out, u32 *buf_out) {
    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) || (seq_out == NULL) || (buf_out == NULL)) {
        return;
    }
    *seq_out = (ctx->state->fbcap_snapshot_valid != 0U) ?
               ctx->state->fbcap_snapshot_seq : 0U;
    *buf_out = (ctx->state->fbcap_snapshot_valid != 0U) ?
               (u32)ctx->state->fbcap_published_bank : 0U;
}

u32 PsAppVideo_ReadCaptureWord(u32 buf_idx, u32 word_idx) {
    if (word_idx >= PS_APP_GBA_FB_CAPTURE_WORDS) {
        return 0U;
    }

    return Xil_In32(PsAppVideo_CaptureBufferBaseAddr(buf_idx) + (word_idx * sizeof(u32)));
}

u16 PsAppVideo_ReadCapturePixelRgb565(u32 buf_idx, u32 x, u32 y) {
    u32 packed;
    u32 word_idx;

    if ((x >= PS_APP_GBA_FRAME_WIDTH) || (y >= PS_APP_GBA_FRAME_HEIGHT)) {
        return 0U;
    }

    word_idx = (y * PS_APP_GBA_FB_CAPTURE_ROW_WORDS) + (x >> 1);
    packed = PsAppVideo_ReadCaptureWord(buf_idx, word_idx);
    if ((x & 0x1U) != 0U) {
        return (u16)((packed >> 16) & 0xFFFFU);
    }

    return (u16)(packed & 0xFFFFU);
}

u32 PsAppVideo_ComputeCaptureSparseHash(u32 buf_idx, u32 samples) {
    u32 word_count;
    u32 step_words;
    u32 idx;
    u32 word_idx;
    u32 hash;

    word_count = PS_APP_GBA_FB_CAPTURE_WORDS;
    if (word_count == 0U) {
        return 0U;
    }

    if ((samples == 0U) || (samples > word_count)) {
        samples = word_count;
    }

    step_words = word_count / samples;
    if (step_words == 0U) {
        step_words = 1U;
    }

    hash = 2166136261U;
    word_idx = 0U;
    for (idx = 0U; idx < samples; ++idx) {
        hash ^= PsAppVideo_ReadCaptureWord(buf_idx, word_idx);
        hash *= 16777619U;

        if ((word_count - word_idx) <= step_words) {
            break;
        }
        word_idx += step_words;
    }

    return hash;
}

u32 PsAppVideo_ComputeCaptureRowHash(u32 buf_idx, u32 y) {
    u32 hash;
    u32 idx;
    u32 base_word_idx;

    if (y >= PS_APP_GBA_FRAME_HEIGHT) {
        return 0U;
    }

    hash = 2166136261U;
    base_word_idx = y * PS_APP_GBA_FB_CAPTURE_ROW_WORDS;
    for (idx = 0U; idx < PS_APP_GBA_FB_CAPTURE_ROW_WORDS; ++idx) {
        hash ^= PsAppVideo_ReadCaptureWord(buf_idx, base_word_idx + idx);
        hash *= 16777619U;
    }

    return hash;
}

u32 PsAppVideo_ComputeSparseHash(UINTPTR base_addr, u32 bytes, u32 samples) {
    volatile const u32 *ptr;
    u32 word_count;
    u32 step_words;
    u32 idx;
    u32 word_idx;
    u32 hash;

    if (bytes < 4U) {
        return 0U;
    }

    Xil_DCacheInvalidateRange((INTPTR)base_addr, bytes);

    ptr = (volatile const u32 *)base_addr;
    word_count = bytes >> 2;
    if (word_count == 0U) {
        return 0U;
    }

    if ((samples == 0U) || (samples > word_count)) {
        samples = word_count;
    }

    step_words = word_count / samples;
    if (step_words == 0U) {
        step_words = 1U;
    }

    hash = 2166136261U;
    word_idx = 0U;
    for (idx = 0U; idx < samples; ++idx) {
        hash ^= ptr[word_idx];
        hash *= 16777619U;

        if ((word_count - word_idx) <= step_words) {
            break;
        }
        word_idx += step_words;
    }

    return hash;
}

u32 PsAppVideo_ReadHdmiFramePixel(PsAppVideoContext *ctx, u32 frame_idx, u32 x, u32 y) {
    UINTPTR addr;

    if ((PsAppVideo_IsCoreContextValid(ctx) == 0U) || (ctx->vdma->is_ready == 0U) ||
        (frame_idx >= ctx->vdma->frame_count) ||
        (x >= ctx->vdma->width) ||
        (y >= ctx->vdma->height)) {
        return 0U;
    }

    Xil_DCacheInvalidateRange((INTPTR)ctx->vdma->frame_addrs[frame_idx],
                              (INTPTR)ctx->vdma->frame_size_bytes);
    addr = ctx->vdma->frame_addrs[frame_idx] +
           (y * ctx->vdma->line_stride_bytes) +
           (x * sizeof(u32));
    return Xil_In32(addr);
}

u32 PsAppVideo_ConvertRgb565ToXrgb8888(u16 pixel) {
    u32 r5;
    u32 g6;
    u32 b5;
    u32 r8;
    u32 g8;
    u32 b8;

    r5 = (pixel >> 11) & 0x1FU;
    g6 = (pixel >> 5) & 0x3FU;
    b5 = pixel & 0x1FU;

    r8 = (r5 << 3) | (r5 >> 2);
    g8 = (g6 << 2) | (g6 >> 4);
    b8 = (b5 << 3) | (b5 >> 2);

    return (r8 << 16) | (g8 << 8) | b8;
}

void PsAppVideo_ComputeDisplayWindow(PsAppVideoContext *ctx,
                                     u32 *x_out,
                                     u32 *y_out,
                                     u32 *w_out,
                                     u32 *h_out) {
    u32 x;
    u32 y;
    u32 w;
    u32 h;

    x = 0U;
    y = 0U;
    w = 0U;
    h = 0U;

    if ((PsAppVideo_IsCoreContextValid(ctx) != 0U) && (ctx->vdma->is_ready != 0U) &&
        (ctx->vdma->width != 0U) && (ctx->vdma->height != 0U)) {
        if ((ctx->vdma->width * PS_APP_GBA_FRAME_HEIGHT) <=
            (ctx->vdma->height * PS_APP_GBA_FRAME_WIDTH)) {
            w = ctx->vdma->width;
            h = (ctx->vdma->width * PS_APP_GBA_FRAME_HEIGHT) / PS_APP_GBA_FRAME_WIDTH;
        } else {
            h = ctx->vdma->height;
            w = (ctx->vdma->height * PS_APP_GBA_FRAME_WIDTH) / PS_APP_GBA_FRAME_HEIGHT;
        }

        if (w == 0U) {
            w = 1U;
        }
        if (h == 0U) {
            h = 1U;
        }

        x = (ctx->vdma->width - w) / 2U;
        y = (ctx->vdma->height - h) / 2U;
    }

    if (x_out != NULL) {
        *x_out = x;
    }
    if (y_out != NULL) {
        *y_out = y;
    }
    if (w_out != NULL) {
        *w_out = w;
    }
    if (h_out != NULL) {
        *h_out = h;
    }
}


void PsAppVideo_RegisterUiFrameWaiter(void) {
    s_ps_app_video_ui_waiter = xTaskGetCurrentTaskHandle();
}

XStatus PsAppVideo_WaitUiFrame(PsAppVideoContext *ctx, u32 frame_idx, u32 timeout_ms) {
    TickType_t start = xTaskGetTickCount();
    TickType_t timeout = PsAppTime_MsToTicksCeil(timeout_ms);
    if (ctx == NULL || ctx->vdma == NULL) return XST_INVALID_PARAM;
    while (XAxiVdma_CurrFrameStore(&ctx->vdma->vdma, XAXIVDMA_READ) != frame_idx) {
        TickType_t elapsed = xTaskGetTickCount() - start;
        if (elapsed >= timeout) {
            u32 status = XAxiVdma_GetStatus(&ctx->vdma->vdma, XAXIVDMA_READ);
            u32 errors = XAxiVdma_GetDmaChannelErrors(&ctx->vdma->vdma, XAXIVDMA_READ);
            /* Rendering owns the DMA here, so recovery must run in this task. */
            PsAppVideo_AttemptRecover(ctx, status, errors);
            (void)PsAppVideo_RequestFrame(ctx, frame_idx);
            return XST_TIMEOUT;
        }
        (void)ulTaskNotifyTake(pdTRUE, timeout - elapsed);
    }
    PsAppVideo_SyncDisplayFrame(ctx);
    return XST_SUCCESS;
}

/* Hold the same owner while LVGL draws and waits for its park request. */
XStatus PsAppVideo_BeginUiRender(void) {
    return PsAppVideo_TakeVdmaOwnerLock();
}

u8 PsAppVideo_GameFrameSubmittedLocked(PsAppVideoContext *ctx) {
    u32 frame = ctx->state->fbcap_last_frame_idx;
    return ctx->rom != NULL && ctx->rom->loaded != 0U &&
           ctx->rom->is_loading == 0U && ctx->rom->generation != 0U &&
           ctx->state->blit_count != 0U && frame < ctx->vdma->frame_count &&
           frame < 8U &&
           s_ps_app_video_frame_clear_generation[frame] == ctx->rom->generation;
}

u8 PsAppVideo_GameFrameScanning(PsAppVideoContext *ctx) {
    return ctx != NULL && ctx->rom != NULL && ctx->rom->loaded != 0U &&
           ctx->rom->is_loading == 0U && ctx->rom->generation != 0U &&
           s_ps_app_video_scanned_generation == ctx->rom->generation;
}

void PsAppVideo_EndUiRender(void) {
    PsAppVideo_GiveVdmaOwnerLock();
}
