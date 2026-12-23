#include "Hdmi/Inc/ps_app_hdmi_link.h"
#include "Hdmi/Inc/ps_app_hdmi_ddc_contract.h"

#include <string.h>

#include "FreeRTOS.h"
#include "task.h"
#include "ps_log.h"
#include "sleep.h"
#include "xil_io.h"
#include "xinterrupt_wrap.h"
#include "xparameters.h"

#include "Common/Inc/ps_app_time.h"
#include "Common/Inc/ps_settings.h"
#include "Vdma/Inc/ps_hdmi_vdma.h"
#include "Video/Inc/ps_app_video.h"
#if defined(XPAR_XIICPS_1_BASEADDR)
#define PS_APP_HDMI_DDC_IIC_BASEADDR XPAR_XIICPS_1_BASEADDR
#elif defined(XPAR_PSU_I2C_1_BASEADDR)
#define PS_APP_HDMI_DDC_IIC_BASEADDR XPAR_PSU_I2C_1_BASEADDR
#else
#define PS_APP_HDMI_DDC_IIC_BASEADDR 0U
#endif

#if defined(XPAR_XGPIOPS_0_INTERRUPTS) && defined(XPAR_XGPIOPS_0_INTERRUPT_PARENT)
#define PS_APP_HDMI_GPIO_INTR_ID XPAR_XGPIOPS_0_INTERRUPTS
#define PS_APP_HDMI_GPIO_INTR_PARENT XPAR_XGPIOPS_0_INTERRUPT_PARENT
#elif defined(XPAR_XGPIOPS_0_INTR) && defined(XPAR_SCUGIC_SINGLE_DEVICE_ID)
#define PS_APP_HDMI_GPIO_INTR_ID XPAR_XGPIOPS_0_INTR
#define PS_APP_HDMI_GPIO_INTR_PARENT XPAR_SCUGIC_SINGLE_DEVICE_ID
#else
#define PS_APP_HDMI_GPIO_INTR_ID 0U
#define PS_APP_HDMI_GPIO_INTR_PARENT 0U
#endif

/* The board has one HDMI output. Reset rejected modes on a new connection. */
static u8 boot_safe;
static u8 rejected_modes;
static u8 requested_preference = PS_APP_HDMI_MODE_AUTO;
static u8 preview_pending;

void PsAppHdmiLink_SetBootSafe(u8 enabled) {
    boot_safe = (enabled != 0U);
}

static u8 SelectBootMode(const PsAppHdmiEdidInfo *edid,
                         VideoOutBuildCapabilities *caps,
                         VideoEdidSelection *selection) {
    unsigned preferred = PsSettings_Display();
    caps->output_mode_mask &= (u16)~rejected_modes;
    if (preferred < PS_APP_VIDEO_MODE_COUNT &&
        PsAppVideoMode_SelectMode(edid, caps, (u8)preferred, selection))
        return 1U;
    return PsAppVideoMode_SelectSink(edid, caps, selection);
}

#define PS_APP_HDMI_HPD_PIN                54U
#define PS_APP_HDMI_I2C_IDLE_WAIT_LOOPS    1000000U
#define PS_APP_HDMI_DDC_RECOVERY_DELAY_US  5000U
#define PS_APP_HDMI_SLCR_UNLOCK_ADDR        0xF8000008U
#define PS_APP_HDMI_SLCR_LOCK_ADDR          0xF8000004U
#define PS_APP_HDMI_SLCR_I2C_RST_CTRL_ADDR  0xF8000224U
#define PS_APP_HDMI_SLCR_UNLOCK_KEY         0x0000DF0DU
#define PS_APP_HDMI_SLCR_LOCK_KEY           0x0000767BU
#define PS_APP_HDMI_SLCR_I2C1_RESET_MASK    0x00000002U
#define PS_APP_HDMI_POLL_CONNECTED_MS      1000U
#define PS_APP_HDMI_POLL_DISCONNECTED_MS   250U
#define PS_APP_HDMI_HPD_HIGH_SETTLE_MS      50U
#define PS_APP_HDMI_EDID_RETRY_LIMIT        3U
#define PS_APP_HDMI_HPD_SETTLE_POLL_MS      10U
#define PS_APP_HDMI_MODE_POLL_MS           1U
#define PS_APP_HDMI_MODE_APPLY_TIMEOUT_MS  1000U
#define PS_APP_HDMI_MODE_ERROR_GRACE_MS    10U

static u32 PsAppHdmiLink_GetTick(void) {
    if (xTaskGetSchedulerState() == taskSCHEDULER_NOT_STARTED) {
        return 0U;
    }
    return (u32)xTaskGetTickCount();
}

static u32 PsAppHdmiLink_PollIntervalTicks(const PsAppHdmiLinkState *state) {
    TickType_t ticks;

    if ((state != NULL) && (state->video_mode_apply_pending != 0U)) {
        ticks = PsAppTime_MsToTicksCeil(PS_APP_HDMI_MODE_POLL_MS);
    } else if ((state != NULL) &&
               ((state->hpd_debounce.high_candidate_valid != 0U) ||
                ((state->irq_connected == 0U) &&
                 (state->hpd_level != 0U)))) {
        /* Poll fast during high settling and when no GPIO edge IRQ is available,
         * so a valid >=100 ms Sink low pulse cannot disappear between polls. */
        ticks = PsAppTime_MsToTicksCeil(PS_APP_HDMI_HPD_SETTLE_POLL_MS);
    } else {
        ticks = PsAppTime_MsToTicksCeil((state->present_enable != 0U) ?
                                  PS_APP_HDMI_POLL_CONNECTED_MS :
                                  PS_APP_HDMI_POLL_DISCONNECTED_MS);
    }
    if (ticks == 0U) {
        ticks = 1U;
    }
    return (u32)ticks;
}

static XStatus PsAppHdmiLink_WaitBusIdle(XIicPs *i2c) {
    u32 timeout;

    timeout = PS_APP_HDMI_I2C_IDLE_WAIT_LOOPS;
    while ((XIicPs_BusIsBusy(i2c) == (s32)TRUE) && (timeout != 0U)) {
        timeout--;
    }

    if (timeout == 0U) {
        return XST_FAILURE;
    }

    return XST_SUCCESS;
}

static XStatus PsAppHdmiLink_InitDdcI2c(PsAppHdmiLinkContext *ctx) {
    XIicPs_Config *cfg;
    XStatus status;

    if (PS_APP_HDMI_DDC_IIC_BASEADDR == 0U) {
        return XST_FAILURE;
    }

    cfg = XIicPs_LookupConfig(PS_APP_HDMI_DDC_IIC_BASEADDR);
    if (cfg == NULL) {
        return XST_FAILURE;
    }

    status = XIicPs_CfgInitialize(&ctx->i2c_ddc, cfg, cfg->BaseAddress);
    if (status != XST_SUCCESS) {
        return status;
    }

    status = XIicPs_SetSClk(&ctx->i2c_ddc, PS_APP_HDMI_DDC_I2C_SCL_HZ);
    if (status != XST_SUCCESS) {
        return status;
    }

    return XST_SUCCESS;
}


static XStatus PsAppHdmiLink_ResetDdcI2cHw(PsAppHdmiLinkContext *ctx) {
    u32 reset_ctrl;
    XStatus status;

    if (ctx == NULL) {
        return XST_FAILURE;
    }

    /*
     * XIicPs_Reset() only resets the driver's AMBA registers. A hot-unplug can
     * leave the PS IIC1 bus-active detector wedged, so pulse the documented
     * Zynq-7000 SLCR I2C1 reset, then rebuild the driver state and 100 kHz rate.
     */
    ctx->i2c_ready = 0U;
    reset_ctrl = Xil_In32(PS_APP_HDMI_SLCR_I2C_RST_CTRL_ADDR);
    Xil_Out32(PS_APP_HDMI_SLCR_UNLOCK_ADDR, PS_APP_HDMI_SLCR_UNLOCK_KEY);
    Xil_Out32(PS_APP_HDMI_SLCR_I2C_RST_CTRL_ADDR,
              reset_ctrl | PS_APP_HDMI_SLCR_I2C1_RESET_MASK);
    usleep(100U);
    Xil_Out32(PS_APP_HDMI_SLCR_I2C_RST_CTRL_ADDR,
              reset_ctrl & ~PS_APP_HDMI_SLCR_I2C1_RESET_MASK);
    Xil_Out32(PS_APP_HDMI_SLCR_LOCK_ADDR, PS_APP_HDMI_SLCR_LOCK_KEY);
    usleep(100U);

    status = PsAppHdmiLink_InitDdcI2c(ctx);
    if (status == XST_SUCCESS) {
        ctx->i2c_ready = 1U;
    }
    return status;
}

static XStatus PsAppHdmiLink_ClearDdcBus(XIicPs *i2c,
                                                u8 issue_stop_probe,
                                                s32 *probe_status_out) {
    u32 control;
    u8 pulse;
    XStatus status;
    u8 edid_offset = 0U;

    if (i2c == NULL) {
        return XST_FAILURE;
    }
    if (probe_status_out != NULL) {
        *probe_status_out = XST_FAILURE;
    }

    /*
     * Abort the interrupted transaction first. A hot-unplug during an EDID
     * read can leave the PS IIC controller in receive/slave state with BA set.
     * Reset() clears the transfer/FIFO state; then restore 100 kHz and enter
     * master-transmit mode before issuing the nine HOLD-based SCL recovery
     * clocks.
     */
    XIicPs_Reset(i2c);
    status = XIicPs_SetSClk(i2c, PS_APP_HDMI_DDC_I2C_SCL_HZ);
    if (status != XST_SUCCESS) {
        return status;
    }

    control = XIicPs_ReadReg(i2c->Config.BaseAddress, XIICPS_CR_OFFSET);
    control &= ~((u32)XIICPS_CR_RD_WR_MASK |
                 (u32)XIICPS_CR_SLVMON_MASK |
                 (u32)XIICPS_CR_HOLD_MASK);
    control |= (u32)XIICPS_CR_MS_MASK |
               (u32)XIICPS_CR_ACKEN_MASK |
               (u32)XIICPS_CR_NEA_MASK |
               (u32)XIICPS_CR_CLR_FIFO_MASK;
    XIicPs_WriteReg(i2c->Config.BaseAddress, XIICPS_CR_OFFSET, control);

    for (pulse = 0U; pulse < PS_APP_HDMI_DDC_RECOVERY_PULSES; ++pulse) {
        XIicPsSclHold(i2c, 1U);
        usleep(PS_APP_HDMI_DDC_RECOVERY_DELAY_US);
        XIicPsSclHold(i2c, 0U);
        usleep(PS_APP_HDMI_DDC_RECOVERY_DELAY_US);
    }

    if (XIicPs_BusIsBusy(i2c) == (s32)FALSE) {
        return XST_SUCCESS;
    }

    /*
     * If BA remains asserted after the recovery clocks, issue a normal EDID
     * pointer transaction to make the controller produce a START/STOP and
     * resynchronize with the sink.
     */
    if (issue_stop_probe != 0U) {
        (void)XIicPs_ClearOptions(i2c, XIICPS_REP_START_OPTION);
        status = XIicPs_MasterSendPolled(i2c, &edid_offset, 1,
                                         PS_APP_HDMI_DDC_EDID_I2C_ADDR);
        if (probe_status_out != NULL) {
            *probe_status_out = (s32)status;
        }
        if (XIicPs_BusIsBusy(i2c) == (s32)FALSE) {
            return XST_SUCCESS;
        }
    }

    return XST_FAILURE;
}

static void PsAppHdmiLink_RecoverDdcBusyTimeout(PsAppHdmiLinkContext *ctx,
                                                 const char *phase) {
    u32 next_fail_count;
    u32 control_before;
    u32 status_before;
    u32 control_after;
    u32 status_after;
    XStatus recovery_status;
    s32 probe_status;
    u8 issue_recovery;

    if (ctx == NULL) {
        return;
    }
    if (ctx->i2c_ready == 0U) {
        recovery_status = PsAppHdmiLink_InitDdcI2c(ctx);
        if (recovery_status != XST_SUCCESS) {
            PsLog_Event("hdmi", PS_LOG_ERROR, "[HDMI-DDC] IIC1 reinitialization failed: %d\r\n",
                       (int)recovery_status);
            return;
        }
        ctx->i2c_ready = 1U;
    }

    next_fail_count = (ctx->state != NULL) ?
                      (ctx->state->edid_read_fail_count + 1U) : 1U;
    issue_recovery = ((next_fail_count == 1U) ||
                      ((next_fail_count & 0x07U) == 0U)) ? 1U : 0U;
    if (issue_recovery == 0U) {
        return;
    }

    control_before = XIicPs_ReadReg(ctx->i2c_ddc.Config.BaseAddress,
                                    XIICPS_CR_OFFSET);
    status_before = XIicPs_ReadReg(ctx->i2c_ddc.Config.BaseAddress,
                                   XIICPS_SR_OFFSET);
    probe_status = -1;
    recovery_status = PsAppHdmiLink_ResetDdcI2cHw(ctx);
    if ((recovery_status == XST_SUCCESS) &&
        (XIicPs_BusIsBusy(&ctx->i2c_ddc) == (s32)TRUE)) {
        recovery_status = PsAppHdmiLink_ClearDdcBus(&ctx->i2c_ddc,
                                                     1U,
                                                     &probe_status);
    }
    control_after = XIicPs_ReadReg(ctx->i2c_ddc.Config.BaseAddress,
                                   XIICPS_CR_OFFSET);
    status_after = XIicPs_ReadReg(ctx->i2c_ddc.Config.BaseAddress,
                                  XIICPS_SR_OFFSET);

    PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI-DDC] recovery phase=%s fail=%u status=%d probe=%d cr=0x%08x sr=0x%08x -> cr=0x%08x sr=0x%08x\r\n",
               phase,
               (unsigned int)next_fail_count,
               (int)recovery_status,
               (int)probe_status,
               (unsigned int)control_before,
               (unsigned int)status_before,
               (unsigned int)control_after,
               (unsigned int)status_after);
}

static XStatus PsAppHdmiLink_ReadEdidBlock(PsAppHdmiLinkContext *ctx,
                                               u16 block_index,
                                               u8 *edid_out) {
    XStatus status;
    u8 segment;
    u8 offset;

    if ((ctx == NULL) || (edid_out == NULL) || (ctx->i2c_ready == 0U) ||
        (PsAppHdmiEdid_GetEddcLocation(block_index, &segment, &offset) == 0U)) {
        return XST_FAILURE;
    }

    status = PsAppHdmiLink_WaitBusIdle(&ctx->i2c_ddc);
    if (status != XST_SUCCESS) {
        PsAppHdmiLink_RecoverDdcBusyTimeout(ctx, "before-read");
        return (XStatus)PS_APP_HDMI_ERR_DDC_BUSY_TIMEOUT;
    }

    /*
     * E-DDC segment pointer is a 7-bit I2C slave at 0x30 (wire address 0x60).
     * Use one repeated-start chain: segment pointer, EDID offset, then block read.
     */
    status = XIicPs_SetOptions(&ctx->i2c_ddc, XIICPS_REP_START_OPTION);
    if (status != XST_SUCCESS) {
        PsAppHdmiLink_RecoverDdcBusyTimeout(ctx, "set-options");
        return status;
    }
    /*
     * The E-DDC segment pointer defaults to zero. Blocks 0 and 1 are in
     * segment zero, so do not probe address 0x30 for them: DDC-only sinks may
     * NACK that optional device even though their EDID at 0x50 is readable.
     * Segment 1 and above still require the E-DDC segment pointer write.
     */
    if (segment != 0U) {
        status = XIicPs_MasterSendPolled(&ctx->i2c_ddc, &segment, 1,
                                         PS_APP_HDMI_DDC_SEGMENT_I2C_ADDR);
        if (status != XST_SUCCESS) {
            (void)XIicPs_ClearOptions(&ctx->i2c_ddc, XIICPS_REP_START_OPTION);
            PsAppHdmiLink_RecoverDdcBusyTimeout(ctx, "send-segment");
            return (XStatus)PS_APP_HDMI_ERR_DDC_SEND_FAILED;
        }
    }

    status = XIicPs_MasterSendPolled(&ctx->i2c_ddc, &offset, 1,
                                     PS_APP_HDMI_DDC_EDID_I2C_ADDR);
    (void)XIicPs_ClearOptions(&ctx->i2c_ddc, XIICPS_REP_START_OPTION);
    if (status != XST_SUCCESS) {
        PsAppHdmiLink_RecoverDdcBusyTimeout(ctx, "send-offset");
        return (XStatus)PS_APP_HDMI_ERR_DDC_SEND_FAILED;
    }

    status = XIicPs_MasterRecvPolled(&ctx->i2c_ddc, edid_out,
                                     PS_APP_HDMI_DDC_EDID_BLOCK_SIZE,
                                     PS_APP_HDMI_DDC_EDID_I2C_ADDR);
    if (status != XST_SUCCESS) {
        PsAppHdmiLink_RecoverDdcBusyTimeout(ctx, "receive-data");
        return (XStatus)PS_APP_HDMI_ERR_DDC_RECV_FAILED;
    }

    status = PsAppHdmiLink_WaitBusIdle(&ctx->i2c_ddc);
    if (status != XST_SUCCESS) {
        PsAppHdmiLink_RecoverDdcBusyTimeout(ctx, "after-read");
        return (XStatus)PS_APP_HDMI_ERR_DDC_BUSY_TIMEOUT;
    }
    return XST_SUCCESS;
}

static u32 PsAppHdmiLink_Crc32Byte(u32 crc, u8 byte) {
    u32 bit;
    crc ^= (u32)byte;
    for (bit = 0U; bit < 8U; ++bit) {
        crc = ((crc & 1U) != 0U) ? ((crc >> 1) ^ 0xEDB88320U) : (crc >> 1);
    }
    return crc;
}

static int PsAppHdmiLink_ReadEdidBlockCallback(void *context,
                                                u8 block_index,
                                                u8 block_out[PS_APP_EDID_BLOCK_SIZE]) {
    PsAppHdmiLinkContext *ctx = (PsAppHdmiLinkContext *)context;
    XStatus status;
    u32 index;
    if ((ctx == NULL) || (ctx->state == NULL) || (block_out == NULL)) {
        return -1;
    }
    ctx->state->edid_last_block_index = (u16)block_index;
    ctx->state->edid_block_read_count++;
    status = PsAppHdmiLink_ReadEdidBlock(ctx, (u16)block_index, block_out);
    ctx->state->edid_last_read_status = (u32)status;
    if (status != XST_SUCCESS) {
        return -1;
    }
    if (block_index == 0U) {
        memcpy(ctx->state->edid_block0, block_out, PS_APP_EDID_BLOCK_SIZE);
    }
    ctx->state->edid_crc32_work =
        PsAppHdmiLink_Crc32Byte(ctx->state->edid_crc32_work, block_index);
    for (index = 0U; index < PS_APP_EDID_BLOCK_SIZE; ++index) {
        ctx->state->edid_crc32_work =
            PsAppHdmiLink_Crc32Byte(ctx->state->edid_crc32_work, block_out[index]);
    }
    return 0;
}

static u32 PsAppHdmiLink_MapEdidError(const PsAppHdmiLinkState *state,
                                      VideoEdidStatus error,
                                      u16 failed_block,
                                      u32 transport_status) {
    switch (error) {
        case VIDEO_EDID_STATUS_READ_ERROR:
            return (failed_block == 0U) ?
                   PS_APP_HDMI_ERR_DDC_RECV_FAILED :
                   PS_APP_HDMI_ERR_EDID_EXTENSION_READ_FAILED;
        case VIDEO_EDID_STATUS_BAD_CHECKSUM:
            return (failed_block == 0U) ?
                   PS_APP_HDMI_ERR_EDID_CHECKSUM_INVALID :
                   PS_APP_HDMI_ERR_EDID_EXTENSION_CHECKSUM_INVALID;
        case VIDEO_EDID_STATUS_BAD_HEADER:
            return PS_APP_HDMI_ERR_EDID_HEADER_INVALID;
        case VIDEO_EDID_STATUS_DEGRADED:
            return (transport_status != XST_SUCCESS) ?
                   PS_APP_HDMI_ERR_EDID_EXTENSION_READ_FAILED :
                   PS_APP_HDMI_ERR_EDID_EXTENSION_INVALID;
        case VIDEO_EDID_STATUS_MALFORMED:
            if ((state != NULL) && (failed_block == 0U) &&
                ((state->edid_block0[18] != 1U) ||
                 (state->edid_block0[19] > 4U))) {
                return PS_APP_HDMI_ERR_EDID_VERSION_INVALID;
            }
            return PS_APP_HDMI_ERR_EDID_EXTENSION_INVALID;
        case VIDEO_EDID_STATUS_TOO_MANY_BLOCKS:
        case VIDEO_EDID_STATUS_CAPACITY:
            return PS_APP_HDMI_ERR_EDID_EXTENSION_INVALID;
        case VIDEO_EDID_STATUS_INVALID_ARGUMENT:
            return PS_APP_HDMI_ERR_EDID_HEADER_INVALID;
        default:
            return (transport_status != XST_SUCCESS) ?
                   PS_APP_HDMI_ERR_DDC_RECV_FAILED :
                   PS_APP_HDMI_ERR_EDID_EXTENSION_INVALID;
    }
}

static void PsAppHdmiLink_ResetEdidState(PsAppHdmiLinkState *state, u8 clear_block0) {
    if (state == NULL) {
        return;
    }
    PsAppHdmiEdid_ResetInfo(&state->edid);
    PsAppHdmiEdid_ResetInfo(&state->edid_candidate);
    memset(&state->video_selection, 0, sizeof(state->video_selection));
    state->link_mode_requested = (u8)PS_APP_HDMI_SINK_DVI;
    state->link_mode_request_written = 0U;
    state->edid_audio_48k_24bit_supported = 0U;
    state->edid_block_read_count = 0U;
    state->edid_last_block_index = 0U;
    state->edid_last_read_status = XST_SUCCESS;
    state->edid_crc32_work = 0xffffffffU;
    state->edid_crc32 = 0U;
    state->edid_selection_reason = (u8)VIDEO_EDID_SELECTION_NONE;
    state->preferred_is_640x480p60 = 0U;
    state->preferred_timing_valid = 0U;
    state->preferred_vic = 0U;
    state->vendor_id = 0U;
    state->product_code = 0U;
    if (clear_block0 != 0U) {
        memset(state->edid_block0, 0, sizeof(state->edid_block0));
    }
}

static XStatus PsAppHdmiLink_ApplyLinkMode(PsAppHdmiLinkContext *ctx, u8 sink_type) {
    XStatus status;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return XST_FAILURE;
    }
    if ((sink_type == (u8)PS_APP_HDMI_SINK_HDMI) &&
        ((PsAppHdmiEdid_IsValid(&ctx->state->edid) == 0U) ||
         (ctx->state->edid.hdmi_vsdb_present == 0U))) {
        sink_type = (u8)PS_APP_HDMI_SINK_DVI;
    }
    ctx->state->link_mode_requested = (u8)PS_APP_HDMI_SINK_DVI;
    ctx->state->link_mode_request_written = 0U;
    if ((ctx->vdma == NULL) || (ctx->vdma->is_ready == 0U)) {
        return XST_FAILURE;
    }
    /* Link/color/audio are committed atomically with the 1.1 output mode. */
    status = (sink_type == (u8)PS_APP_HDMI_SINK_DVI) ?
             PsHdmiVdma_ForceDviSafe(ctx->vdma) : XST_SUCCESS;
    if (status == XST_SUCCESS) {
        ctx->state->link_mode_requested = sink_type;
        /* HDMI selection is committed with the output mode, not by this helper. */
        ctx->state->link_mode_request_written =
            (sink_type == (u8)PS_APP_HDMI_SINK_DVI) ? 1U : 0U;
    }
    return status;
}


static u8 PsAppHdmiLink_ComputeVideoProfile(PsAppHdmiLinkContext *ctx,
                                            u8 mode_id,
                                            PsAppVideoModeProfile *profile) {
    if ((ctx == NULL) || (ctx->vdma == NULL) || (ctx->vdma->is_ready == 0U) ||
        (profile == NULL)) {
        return 0U;
    }
    if (ctx->vdma->source_mode == PS_HDMI_VDMA_SOURCE_GAME) {
        return (PsAppVideoMode_Compute(mode_id,
                    PS_APP_GBA_FRAME_WIDTH, PS_APP_GBA_FRAME_HEIGHT,
                    profile) == PS_APP_VIDEO_MODE_OK) ? 1U : 0U;
    }
    return (PsAppVideoMode_ComputeNative(mode_id, profile) ==
            PS_APP_VIDEO_MODE_OK) ? 1U : 0U;
}
static u8 PsAppHdmiLink_ComputeNativeVideoProfile(u8 mode, PsAppVideoModeProfile *profile) {
    return PsAppVideoMode_ComputeNative(mode, profile) == PS_APP_VIDEO_MODE_OK;
}

static XStatus PsAppHdmiLink_GetBuildCapabilities(
    const PsAppHdmiLinkContext *ctx,
    VideoOutBuildCapabilities *capabilities) {
    if ((ctx == NULL) || (ctx->vdma == NULL) || (capabilities == NULL))
        return XST_INVALID_PARAM;
    return PsHdmiVdma_GetBuildCapabilities(ctx->vdma, capabilities);
}

static void PsAppHdmiLink_QueueVideoProfileAtEdge(PsAppHdmiLinkContext *ctx,
                                                   const PsAppVideoModeProfile *profile,
                                                   u8 present_after,
                                                   u32 now_tick,
                                                   u32 hpd_edge_generation) {
    PsAppHdmiLinkState *state;

    if ((ctx == NULL) || (ctx->state == NULL) || (profile == NULL)) {
        return;
    }
    state = ctx->state;
    if ((hpd_edge_generation != state->hpd_edge_generation) ||
        (state->hpd_low_seen != 0U) || (state->hpd_pending != 0U)) {
        state->present_enable = 0U;
        return;
    }
    if ((state->dvi_recovery_latched != 0U) &&
        (state->dvi_recovery_preview == 0U)) {
        return;
    }
    state->video_mode_present_after = (present_after != 0U) ? 1U : 0U;

    /* A matching live stream can skip MMCM/VDMA programming, but must
     * still pass the same fresh-frame check as a newly committed mode. */
    u8 reuse = 0U;
    if ((state->video_mode_apply_pending == 0U) &&
        (state->link_mode_request_written != 0U) &&
        (state->video_mode_request_generation == state->sink_generation) &&
        (state->video_mode_request_hpd_edge_generation == hpd_edge_generation) &&
        (state->video_mode_active == profile->mode_id)) {
        PsAppVideoModeStatus hardware_mode;
        if ((PsHdmiVdma_ReadOutputModeStatus(ctx->vdma, &hardware_mode) == XST_SUCCESS) &&
            PsAppVideoMode_OutputMatches(&hardware_mode, profile->mode_id,
                state->video_selection.link_protocol, ctx->vdma->stream_enabled)) {
            reuse = 1U;
            state->video_frame_baseline = hardware_mode.frame_count;
        }
    }

    state->video_mode_request = profile->mode_id;
    state->selected_vic = profile->vic;
    state->video_mode_request_generation = state->sink_generation;
    state->video_mode_request_hpd_edge_generation = hpd_edge_generation;
    state->video_frame_confirmed = 0U;
    state->video_mode_apply_pending = 1U;
    state->video_mode_commit_sent = reuse;
    state->video_frame_sampled = reuse;
    state->link_mode_request_written = reuse;
    state->video_mode_fallback_attempted = 0U;
    state->video_mode_request_tick = now_tick;
    state->present_enable = 0U;
    state->video_mode_retry_count = 0U;
}

static void PsAppHdmiLink_QueueVideoProfile(PsAppHdmiLinkContext *ctx,
                                            const PsAppVideoModeProfile *profile,
                                            u8 present_after,
                                            u32 now_tick) {
    u32 edge_generation = 0U;
    if ((ctx != NULL) && (ctx->state != NULL)) {
        edge_generation = ctx->state->hpd_edge_generation;
    }
    PsAppHdmiLink_QueueVideoProfileAtEdge(ctx, profile, present_after,
                                          now_tick, edge_generation);
}

static void PsAppHdmiLink_QueueVgaFallback(PsAppHdmiLinkContext *ctx,
                                          u8 present_after,
                                          u32 now_tick) {
    PsAppVideoModeProfile profile;

    if (PsAppHdmiLink_ComputeVideoProfile(ctx, PS_APP_VIDEO_MODE_VGA480,
                                          &profile) != 0U) {
        memset(&ctx->state->video_selection, 0,
               sizeof(ctx->state->video_selection));
        ctx->state->video_selection.vic = 1U;
        ctx->state->video_selection.profile_index = PS_APP_VIDEO_MODE_VGA480;
        ctx->state->video_selection.link_protocol = VIDEO_EDID_LINK_DVI;
        ctx->state->video_selection.selection_reason = VIDEO_EDID_SELECTION_NONE;
        PsAppHdmiLink_QueueVideoProfile(ctx, &profile, present_after, now_tick);
    } else if ((ctx != NULL) && (ctx->state != NULL)) {
        ctx->state->present_enable = 0U;
        ctx->state->last_error = PS_APP_HDMI_ERR_VIDEO_MODE_FAILED;
    }
}

static void PsAppHdmiLink_FailVideoModeRequest(PsAppHdmiLinkContext *ctx,
                                                u32 now_tick) {
    PsAppHdmiLinkState *state;
    PsAppVideoModeProfile recovery_profile;
    VideoOutBuildCapabilities build_capabilities;
    u8 present_after;
    u8 recovery_mode;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return;
    }
    state = ctx->state;
    state->last_error = PS_APP_HDMI_ERR_VIDEO_MODE_FAILED;
    state->dvi_recovery_failed = 0U;
    /* Clock switching at startup can fail before the pipeline settles. A
     * valid commit recovers the hardware controller from its held-reset state.
     * Retry once before changing the requested mode or disabling presentation. */
    if (state->video_mode_retry_count == 0U) {
        state->video_mode_retry_count = 1U;
        state->video_mode_commit_sent = 0U;
        state->video_mode_request_tick = now_tick;
        state->present_enable = 0U;
        return;
    }
    preview_pending = 0U;
    if (state->video_mode_request > PS_APP_VIDEO_MODE_VGA480 &&
        state->video_mode_request < PS_APP_VIDEO_MODE_COUNT)
        rejected_modes |= (u8)(1U << state->video_mode_request);
    /* A new sink has no confirmed mode to restore. Try the remaining
     * supported modes in gameplay order, then force VGA/DVI once. */
    if (state->video_mode_confirmed >= PS_APP_VIDEO_MODE_COUNT &&
        state->dvi_recovery_preview == 0U &&
        state->video_mode_fallback_attempted == 0U) {
        VideoEdidSelection next;
        if (state->video_mode_request != PS_APP_VIDEO_MODE_VGA480 &&
            PsAppHdmiLink_GetBuildCapabilities(ctx, &build_capabilities) == XST_SUCCESS &&
            SelectBootMode(&state->edid, &build_capabilities, &next) &&
            next.profile_index != PS_APP_VIDEO_MODE_VGA480 &&
            PsAppHdmiLink_ComputeNativeVideoProfile((u8)next.profile_index,
                                                     &recovery_profile)) {
            state->video_selection = next;
            PsAppHdmiLink_QueueVideoProfile(ctx, &recovery_profile,
                                            state->hpd_level, now_tick);
            return;
        }
        state->video_mode_fallback_attempted = 1U;
    }
    if ((state->dvi_recovery_preview != 0U) ||
        (state->video_mode_request == state->video_mode_confirmed) ||
        (state->video_mode_fallback_attempted >= 1U)) {
        if (state->video_mode_fallback_attempted < 2U) {
            (void)PsAppHdmiLink_ApplyLinkMode(ctx, (u8)PS_APP_HDMI_SINK_DVI);
            present_after = (state->hpd_level != 0U) ? 1U : 0U;
            state->dvi_recovery_latched = 0U;
            PsAppHdmiLink_QueueVgaFallback(ctx, present_after, now_tick);
            state->dvi_recovery_latched = 1U;
            state->dvi_recovery_preview = 0U;
            state->video_mode_fallback_attempted = 2U;
            state->dvi_recovery_failed = 0U;
            state->last_error = PS_APP_HDMI_ERR_VIDEO_MODE_FAILED;
            return;
        }
    } else if ((state->video_mode_request != state->video_mode_confirmed) &&
               (state->video_mode_confirmed < PS_APP_VIDEO_MODE_COUNT) &&
               (state->video_mode_confirmed_generation == state->sink_generation) &&
               (state->video_mode_confirmed_hpd_edge_generation == state->hpd_edge_generation) &&
               (PsAppHdmiLink_ModeSupported(ctx, state->video_mode_confirmed) != 0U) &&
               (PsAppHdmiLink_GetBuildCapabilities(ctx, &build_capabilities) == XST_SUCCESS) &&
               (PsAppVideoMode_SelectMode(&state->edid, &build_capabilities,
                                          state->video_mode_confirmed,
                                          &state->video_selection) != 0U) &&
               (PsAppHdmiLink_ComputeVideoProfile(ctx, state->video_mode_confirmed,
                                                  &recovery_profile) != 0U)) {
        recovery_mode = state->video_mode_confirmed;
        (void)PsAppHdmiLink_ApplyLinkMode(ctx,
                                          state->video_mode_confirmed_link_mode);
        state->dvi_recovery_latched = 0U;
        PsAppHdmiLink_QueueVideoProfile(ctx, &recovery_profile,
                                        state->hpd_level, now_tick);
        state->video_mode_fallback_attempted = 1U;
        state->video_mode_request = recovery_mode;
        state->last_error = PS_APP_HDMI_ERR_VIDEO_MODE_FAILED;
        return;
    }
    state->video_mode_apply_pending = 0U;
    state->video_mode_commit_sent = 0U;
    state->present_enable = 0U;
    if (state->video_mode_fallback_attempted == 2U) {
        state->dvi_recovery_latched = 0U;
        state->dvi_recovery_preview = 0U;
        state->dvi_recovery_failed = 1U;
    }
}

static void PsAppHdmiLink_ServiceVideoMode(PsAppHdmiLinkContext *ctx, u32 now_tick) {
    PsAppHdmiLinkState *state;
    PsAppVideoModeStatus mode_status;
    PsAppVideoModeProfile profile;
    u32 timeout_ticks;
    u32 error_grace_ticks;
    u32 elapsed;
    XStatus status;

    if ((ctx == NULL) || (ctx->state == NULL) ||
        (ctx->state->video_mode_apply_pending == 0U)) {
        return;
    }
    state = ctx->state;
    if (PsAppHdmiHpd_ModeRequestCurrent(
            state->video_mode_request_generation, state->sink_generation,
            state->video_mode_request_hpd_edge_generation,
            state->hpd_edge_generation, state->hpd_low_seen,
            state->hpd_pending) == 0U) {
        state->video_mode_apply_pending = 0U;
        state->video_mode_commit_sent = 0U;
        state->present_enable = 0U;
        state->last_error = PS_APP_HDMI_ERR_VIDEO_MODE_FAILED;
        return;
    }
    timeout_ticks = (u32)PsAppTime_MsToTicksCeil(PS_APP_HDMI_MODE_APPLY_TIMEOUT_MS);
    error_grace_ticks = (u32)PsAppTime_MsToTicksCeil(PS_APP_HDMI_MODE_ERROR_GRACE_MS);
    if (timeout_ticks == 0U) timeout_ticks = 1U;
    if (error_grace_ticks == 0U) error_grace_ticks = 1U;
    elapsed = now_tick - state->video_mode_request_tick;

    status = PsHdmiVdma_ReadOutputModeStatus(ctx->vdma, &mode_status);
    if (status != XST_SUCCESS) {
        if (elapsed >= timeout_ticks) {
            PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
        }
        return;
    }
    state->video_mode_active = mode_status.active_mode;

    if (state->video_mode_commit_sent == 0U) {
        if (mode_status.mode_busy != 0U) {
            if (elapsed >= timeout_ticks) {
                PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
            }
            return;
        }
        if (PsAppHdmiLink_ComputeNativeVideoProfile(state->video_mode_request,
                                                    &profile) == 0U) {
            PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
            return;
        }
        if (PsAppHdmiHpd_ModeRequestCurrent(
                state->video_mode_request_generation, state->sink_generation,
                state->video_mode_request_hpd_edge_generation,
                state->hpd_edge_generation, state->hpd_low_seen,
                state->hpd_pending) == 0U) {
            state->video_mode_apply_pending = 0U;
            state->video_mode_commit_sent = 0U;
            state->present_enable = 0U;
            return;
        }
        status = (ctx->video_ctx != NULL)
            ? PsAppVideo_ApplyOutputMode(ctx->video_ctx, &profile,
                                         &state->video_selection)
            : PsHdmiVdma_ApplyOutputMode(ctx->vdma, &profile,
                                         &state->video_selection);
        if (status == XST_SUCCESS) {
            state->video_mode_commit_sent = 1U;
            state->video_frame_sampled = 0U;
            state->link_mode_request_written = 1U;
            state->video_mode_request_tick = now_tick;
            return;
        }
        if (status == XST_DEVICE_BUSY) {
            if (elapsed >= timeout_ticks) {
                PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
            }
            return;
        }
        PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
        return;
    }

    if (PsAppVideoMode_OutputMatches(&mode_status, state->video_mode_request,
            state->video_selection.link_protocol, ctx->vdma->stream_enabled)) {
        /* Sample only after the target link is live. Never accept an old
         * nonzero counter as proof. The existing timeout bounds both paths. */
        if (!state->video_frame_sampled) {
            state->video_frame_baseline = mode_status.frame_count;
            state->video_frame_sampled = 1U;
        }
        if (mode_status.frame_count == state->video_frame_baseline) {
            if (elapsed >= timeout_ticks) {
                PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] no fresh frame after mode %u\r\n",
                            (unsigned int)state->video_mode_request);
                PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
            }
            return;
        }
        if (PsAppHdmiHpd_ModeRequestCurrent(
                state->video_mode_request_generation, state->sink_generation,
                state->video_mode_request_hpd_edge_generation,
                state->hpd_edge_generation, state->hpd_low_seen,
                state->hpd_pending) == 0U) {
            state->video_mode_apply_pending = 0U;
            state->video_mode_commit_sent = 0U;
            state->present_enable = 0U;
            return;
        }
        state->video_mode_active = state->video_mode_request;
        if ((state->last_error == PS_APP_HDMI_ERR_VIDEO_MODE_FAILED) &&
            (state->video_mode_fallback_attempted == 0U) &&
            (state->dvi_recovery_latched == 0U)) {
            state->last_error = PS_APP_HDMI_ERR_NONE;
        }
        state->video_mode_apply_pending = 0U;
        state->video_mode_commit_sent = 0U;
        state->video_frame_confirmed = state->video_mode_present_after;
        state->present_enable = state->video_mode_present_after;
        /* The successful VideoOut_ConfigureMode commit already contains the
         * selected DVI/HDMI framing and audio policy. */
        state->video_mode_fallback_attempted = 0U;
        return;
    }

    state->video_frame_sampled = 0U;
    if ((mode_status.mode_busy == 0U) && (mode_status.mode_error != 0U) &&
        (elapsed >= error_grace_ticks)) {
        PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
    } else if (elapsed >= timeout_ticks) {
        PsAppHdmiLink_FailVideoModeRequest(ctx, now_tick);
    }
}

static void PsAppHdmiLink_ManufacturerToAscii(u16 vendor_id, char out_code[4]) {
    out_code[0] = (char)('A' + (char)(((vendor_id >> 10) & 0x1FU) - 1U));
    out_code[1] = (char)('A' + (char)(((vendor_id >> 5) & 0x1FU) - 1U));
    out_code[2] = (char)('A' + (char)((vendor_id & 0x1FU) - 1U));
    out_code[3] = '\0';
}

static u8 PsAppHdmiLink_ReadHpdLevel(PsAppHdmiLinkContext *ctx) {
    if ((ctx == NULL) || (ctx->ps_gpio == NULL)) {
        return 0U;
    }

#if defined(XPAR_XGPIOPS_0_BASEADDR) || defined(XPAR_XGPIOPS_0_DEVICE_ID)
    return (XGpioPs_ReadPin(ctx->ps_gpio, (u32)ctx->hpd_pin) != 0U) ? 1U : 0U;
#else
    return 0U;
#endif
}

static void PsAppHdmiLink_GpioCallback(void *callback_ref, u32 bank, u32 status) {
    PsAppHdmiLinkContext *ctx;
    u8 bank_id;
    u8 pin_in_bank;
    u32 pin_mask;

    ctx = (PsAppHdmiLinkContext *)callback_ref;
    if ((ctx == NULL) || (ctx->state == NULL) || (ctx->ps_gpio == NULL)) {
        return;
    }

#if defined(versal)
    XGpioPs_GetBankPin(ctx->ps_gpio, (u8)ctx->hpd_pin, &bank_id, &pin_in_bank);
#else
    XGpioPs_GetBankPin((u8)ctx->hpd_pin, &bank_id, &pin_in_bank);
#endif
    pin_mask = (1UL << pin_in_bank);
    if ((bank != (u32)bank_id) || ((status & pin_mask) == 0U)) {
        return;
    }

    XGpioPs_IntrClearPin(ctx->ps_gpio, (u32)ctx->hpd_pin);
    if (PsAppHdmiLink_ReadHpdLevel(ctx) == 0U) {
        ctx->state->hpd_edge_generation++;
        ctx->state->hpd_low_seen = 1U;
    }
    ctx->state->hpd_pending = 1U;
}

XStatus PsAppHdmiLink_Init(PsAppHdmiLinkContext *ctx) {
    XStatus status;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return XST_FAILURE;
    }

    memset(&ctx->i2c_ddc, 0, sizeof(ctx->i2c_ddc));
    ctx->i2c_ready = 0U;
    ctx->hpd_pin = (u8)PS_APP_HDMI_HPD_PIN;
    ctx->last_poll_tick = 0U;

    ctx->state->initialized = 0U;
    ctx->state->irq_connected = 0U;
    ctx->state->hpd_level = 0U;
    ctx->state->present_enable = 0U;
    ctx->state->hpd_pending = 1U;
    ctx->state->hpd_low_seen = 0U;
    ctx->state->hpd_edge_generation = 0U;
    ctx->state->sink_generation = 0U;
    ctx->state->video_mode_request_generation = 0U;
    ctx->state->video_mode_confirmed_generation = 0U;
    ctx->state->video_mode_request_hpd_edge_generation = 0U;
    ctx->state->video_mode_confirmed_hpd_edge_generation = 0U;
    PsAppHdmiHpd_Init(&ctx->state->hpd_debounce, 0U, PsAppHdmiLink_GetTick());
    PsAppHdmiLink_ResetEdidState(ctx->state, 1U);
    ctx->state->edid_refresh_pending = 0U;
    ctx->state->blank_frame_pending = 1U;
    ctx->state->last_error = PS_APP_HDMI_ERR_NONE;
    ctx->state->last_service_tick = 0U;
    ctx->state->last_hpd_change_tick = 0U;
    ctx->state->selected_vic = 1U;
    ctx->state->video_mode_active = PS_APP_VIDEO_MODE_VGA480;
    ctx->state->video_mode_request = PS_APP_VIDEO_MODE_VGA480;
    ctx->state->video_mode_apply_pending = 0U;
    ctx->state->video_mode_commit_sent = 0U;
    ctx->state->video_mode_fallback_attempted = 0U;
    ctx->state->video_mode_retry_count = 0U;
    ctx->state->video_mode_confirmed = PS_APP_VIDEO_MODE_VGA480;
    ctx->state->video_mode_confirmed_link_mode = (u8)PS_APP_HDMI_SINK_DVI;
    ctx->state->dvi_recovery_latched = 0U;
    ctx->state->dvi_recovery_preview = 0U;
    ctx->state->dvi_recovery_failed = 0U;
    ctx->state->dvi_recovery_failed = 0U;
    ctx->state->video_mode_present_after = 0U;
    ctx->state->video_mode_request_tick = 0U;
    status = (ctx->vdma != NULL) ? PsHdmiVdma_Disconnect(ctx->vdma) : XST_FAILURE;
    if (status != XST_SUCCESS) {
        ctx->state->last_error = PS_APP_HDMI_ERR_LINK_MODE_FAILED;
        PsLog_Event("hdmi", PS_LOG_INFO, "[HDMI] output remains disabled until a Sink is ready (%d)\r\n", (int)status);
    }

    if (PS_APP_HDMI_DDC_IIC_BASEADDR == 0U) {
        ctx->state->last_error = PS_APP_HDMI_ERR_I2C1_CONFIG_MISSING;
        PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] warning: XIICPS_1 base address is unavailable; EDID read disabled\r\n");
    } else {
        status = PsAppHdmiLink_InitDdcI2c(ctx);
        if (status != XST_SUCCESS) {
            ctx->state->last_error = PS_APP_HDMI_ERR_I2C1_INIT_FAILED;
            PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] warning: DDC IIC1 init failed: %d\r\n", status);
        } else {
            ctx->i2c_ready = 1U;
        }
    }

    if (ctx->ps_gpio != NULL) {
#if defined(XPAR_XGPIOPS_0_BASEADDR) || defined(XPAR_XGPIOPS_0_DEVICE_ID)
        XGpioPs_SetDirectionPin(ctx->ps_gpio, (u32)ctx->hpd_pin, 0U);
        XGpioPs_SetOutputEnablePin(ctx->ps_gpio, (u32)ctx->hpd_pin, 0U);
        PsAppHdmiHpd_Init(&ctx->state->hpd_debounce,
                          PsAppHdmiLink_ReadHpdLevel(ctx),
                          PsAppHdmiLink_GetTick());
        ctx->state->hpd_level = 0U;
        ctx->state->present_enable = 0U;
        ctx->state->edid_refresh_pending = 0U;
        ctx->state->blank_frame_pending = 1U;

        if ((PS_APP_HDMI_GPIO_INTR_ID != 0U) && (PS_APP_HDMI_GPIO_INTR_PARENT != 0U)) {
            XGpioPs_SetCallbackHandler(ctx->ps_gpio, (void *)ctx, PsAppHdmiLink_GpioCallback);
            XGpioPs_SetIntrTypePin(ctx->ps_gpio, (u32)ctx->hpd_pin, XGPIOPS_IRQ_TYPE_EDGE_BOTH);
            XGpioPs_IntrDisablePin(ctx->ps_gpio, (u32)ctx->hpd_pin);
            XGpioPs_IntrClearPin(ctx->ps_gpio, (u32)ctx->hpd_pin);

            status = XSetupInterruptSystem((void *)ctx->ps_gpio,
                                           (void *)XGpioPs_IntrHandler,
                                           PS_APP_HDMI_GPIO_INTR_ID,
                                           PS_APP_HDMI_GPIO_INTR_PARENT,
                                           XINTERRUPT_DEFAULT_PRIORITY);
            if (status == XST_SUCCESS) {
                XGpioPs_IntrEnablePin(ctx->ps_gpio, (u32)ctx->hpd_pin);
                ctx->state->irq_connected = 1U;
            } else {
                PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] warning: HPD GPIO interrupt setup failed: %d (fallback poll)\r\n",
                           status);
            }
        } else {
            PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] warning: HPD GPIO interrupt macros missing, using poll mode\r\n");
        }
#else
        PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] warning: XGpioPs is unavailable, HPD read disabled\r\n");
#endif
    } else {
        PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] warning: no PS GPIO context, HPD read disabled\r\n");
    }

    ctx->state->initialized = 1U;
    PsAppHdmiLink_Service(ctx);
    return XST_SUCCESS;
}

static const char *PsAppHdmiLink_SelectionReasonName(
    VideoEdidSelectionReason reason) {
    switch (reason) {
        case VIDEO_EDID_SELECTION_PREFERRED_DTD:
            return "preferred-dtd";
        case VIDEO_EDID_SELECTION_NATIVE_VIC:
            return "native-vic";
        case VIDEO_EDID_SELECTION_HIGHEST_COMMON:
            return "highest-common";
        default:
            return "none";
    }
}

static void PsAppHdmiLink_HandleEdidFailure(PsAppHdmiLinkContext *ctx,
                                             u32 error,
                                             u8 base_only_available,
                                             u32 now_tick) {
    PsAppHdmiLinkState *state;
    XStatus link_status;

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return;
    }
    state = ctx->state;
    state->edid_read_fail_count++;
    state->edid_refresh_pending = 1U;
    state->present_enable = 0U;
    state->video_mode_apply_pending = 0U;
    state->video_mode_commit_sent = 0U;
    state->video_mode_present_after = 0U;
    state->last_error = error;
    link_status = PsAppHdmiLink_ApplyLinkMode(ctx,
                                               (u8)PS_APP_HDMI_SINK_DVI);
    if (link_status != XST_SUCCESS) {
        state->last_error = PS_APP_HDMI_ERR_LINK_MODE_FAILED;
    }

    if (state->edid_read_fail_count < PS_APP_HDMI_EDID_RETRY_LIMIT) {
        if (state->edid_read_fail_count == 1U) {
            PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] EDID read/validation failed block=%u error=%u; short retry %u/%u\r\n",
                       (unsigned int)state->edid_last_block_index,
                       (unsigned int)state->last_error,
                       (unsigned int)state->edid_read_fail_count,
                       (unsigned int)PS_APP_HDMI_EDID_RETRY_LIMIT);
        }
        return;
    }

    PsAppHdmiEdid_ResetInfo(&state->edid);
    if ((base_only_available != 0U) &&
        (state->edid_candidate.base_valid != 0U)) {
        state->edid = state->edid_candidate;
        state->vendor_id = ((u16)state->edid_block0[8] << 8) |
                           (u16)state->edid_block0[9];
        state->product_code = (u16)state->edid_block0[10] |
                              ((u16)state->edid_block0[11] << 8);
        state->edid_crc32 = state->edid_crc32_work ^ 0xffffffffU;
    } else {
        state->vendor_id = 0U;
        state->product_code = 0U;
        state->edid_crc32 = 0U;
        memset(state->edid_block0, 0, sizeof(state->edid_block0));
    }
    state->link_mode_requested = (u8)PS_APP_HDMI_SINK_DVI;
    state->link_mode_request_written = (link_status == XST_SUCCESS) ? 1U : 0U;
    state->edid_audio_48k_24bit_supported = 0U;
    state->edid_selection_reason = (u8)VIDEO_EDID_SELECTION_NONE;
    state->preferred_timing_valid = 0U;
    state->preferred_is_640x480p60 = 0U;
    state->preferred_vic = 0U;
    PsAppHdmiLink_QueueVgaFallback(ctx, 1U, now_tick);
    PsAppHdmiLink_ServiceVideoMode(ctx, now_tick);
    if (state->dvi_recovery_latched != 0U) {
        state->present_enable = 1U;
    }
    PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] DVI-safe VGA fallback active after %u EDID failures; retrying while HPD remains high\r\n",
               (unsigned int)state->edid_read_fail_count);
}

static XStatus DisconnectOutput(PsAppHdmiLinkContext *ctx) {
    return ctx->video_ctx ? PsAppVideo_DisconnectOutput(ctx->video_ctx)
                          : PsHdmiVdma_Disconnect(ctx->vdma);
}

void PsAppHdmiLink_Service(PsAppHdmiLinkContext *ctx) {
    PsAppHdmiLinkState *state;
    u8 hpd_now;
    u8 hpd_low_event;
    u32 now_tick;
    u32 poll_interval;
    u32 hpd_high_settle_ticks;
    u32 edid_snapshot_edge_generation;
    PsAppHdmiHpdResult hpd_result;
    XStatus status;
    VideoEdidStatus edid_status;
    VideoEdidReader reader;
    VideoEdidSelection selection;
    VideoOutBuildCapabilities build_capabilities;
    PsAppVideoModeProfile output_profile;
    u8 selected_mode;
    u8 preferred_valid;
    u16 preferred_h;
    u16 preferred_v;
    XStatus link_status;
    char vendor_code[4];

    if ((ctx == NULL) || (ctx->state == NULL)) {
        return;
    }
    state = ctx->state;
    if (state->initialized == 0U) {
        return;
    }

    now_tick = PsAppHdmiLink_GetTick();
    state->last_service_tick = now_tick;

    if (state->hpd_pending == 0U) {
        poll_interval = PsAppHdmiLink_PollIntervalTicks(state);
        if ((now_tick - ctx->last_poll_tick) < poll_interval) {
            return;
        }
    }
    ctx->last_poll_tick = now_tick;

    hpd_now = PsAppHdmiLink_ReadHpdLevel(ctx);
    hpd_low_event = state->hpd_low_seen;
    state->hpd_low_seen = 0U;
    hpd_high_settle_ticks =
        (u32)PsAppTime_MsToTicksCeil(PS_APP_HDMI_HPD_HIGH_SETTLE_MS);
    if (hpd_low_event != 0U) {
        hpd_result = PsAppHdmiHpd_LowEvent(&state->hpd_debounce);
    } else {
        hpd_result = PsAppHdmiHpd_Update(&state->hpd_debounce, hpd_now,
                                         now_tick, hpd_high_settle_ticks);
    }

    if (hpd_result == PS_APP_HDMI_HPD_FALLING) {
        rejected_modes = 0U;
        preview_pending = 0U;
        state->hpd_level = 0U;
        state->video_frame_confirmed = 0U;
        state->sink_generation = state->hpd_debounce.generation;
        state->last_hpd_change_tick = now_tick;
        state->edid_read_fail_count = 0U;
        state->hpd_fall_count++;
        state->last_error = PS_APP_HDMI_ERR_NONE;
        state->video_mode_request_generation = state->sink_generation;
        state->video_mode_request_hpd_edge_generation = state->hpd_edge_generation;
        PsAppHdmiLink_ResetEdidState(state, 1U);
        state->edid_refresh_pending = 0U;
        state->present_enable = 0U;
        /* TX is gated below. Preserve the LVGL canvas across hotplug. */
        state->video_mode_apply_pending = 0U;
        state->video_mode_commit_sent = 0U;
        state->video_mode_present_after = 0U;
        state->video_mode_fallback_attempted = 0U;
        state->video_mode_confirmed = PS_APP_VIDEO_MODE_COUNT;
        state->video_mode_confirmed_generation = 0U;
        state->video_mode_confirmed_hpd_edge_generation = 0U;
        state->video_mode_confirmed_link_mode = (u8)PS_APP_HDMI_SINK_DVI;
        state->dvi_recovery_latched = 0U;
        state->dvi_recovery_preview = 0U;
        state->dvi_recovery_failed = 0U;
        status = DisconnectOutput(ctx);
        if (status != XST_SUCCESS) {
            state->last_error = PS_APP_HDMI_ERR_LINK_MODE_FAILED;
        }
        state->hpd_pending = 0U;
        PsLog_Event("hdmi", PS_LOG_INFO, "[HDMI] HPD low captured; sink generation invalidated immediately\r\n");
        PsAppHdmiLink_ServiceVideoMode(ctx, now_tick);
        return;
    }

    if (hpd_result == PS_APP_HDMI_HPD_WAITING) {
        state->hpd_pending = 0U;
        return;
    }

    if (hpd_result == PS_APP_HDMI_HPD_RISING) {
        state->hpd_level = 1U;
        state->video_frame_confirmed = 0U;
        state->sink_generation = state->hpd_debounce.generation;
        state->last_hpd_change_tick = now_tick;
        state->edid_read_fail_count = 0U;
        state->last_error = PS_APP_HDMI_ERR_NONE;
        PsAppHdmiLink_ResetEdidState(state, 1U);
        state->edid_refresh_pending = 1U;
        state->present_enable = 0U;
        state->hpd_rise_count++;
        state->video_mode_confirmed = PS_APP_VIDEO_MODE_COUNT;
        state->video_mode_confirmed_generation = 0U;
        state->video_mode_confirmed_hpd_edge_generation = 0U;
        state->video_mode_confirmed_link_mode = (u8)PS_APP_HDMI_SINK_DVI;
        state->video_mode_apply_pending = 0U;
        state->video_mode_commit_sent = 0U;
        state->dvi_recovery_latched = 0U;
        state->dvi_recovery_preview = 0U;
        state->dvi_recovery_failed = 0U;
        status = PsAppHdmiLink_ApplyLinkMode(ctx, (u8)PS_APP_HDMI_SINK_DVI);
        if (status != XST_SUCCESS) {
            state->last_error = PS_APP_HDMI_ERR_LINK_MODE_FAILED;
        }
        PsLog_Event("hdmi", PS_LOG_INFO, "[HDMI] HPD high settled, probing EDID over IIC1\r\n");
    } else {
        state->hpd_level = state->hpd_debounce.stable_level;
    }

    state->hpd_pending = 0U;
    PsAppHdmiLink_ServiceVideoMode(ctx, now_tick);

    if (state->hpd_level == 0U) {
        return;
    }

    if (state->edid_refresh_pending == 0U) {
        return;
    }

    if (ctx->i2c_ready == 0U) {
        status = PsAppHdmiLink_InitDdcI2c(ctx);
        if (status == XST_SUCCESS) {
            ctx->i2c_ready = 1U;
            PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI-DDC] IIC1 reinitialized; retrying EDID\r\n");
        }
    }
    if (ctx->i2c_ready == 0U) {
        PsAppHdmiLink_HandleEdidFailure(ctx,
                                        PS_APP_HDMI_ERR_I2C1_INIT_FAILED,
                                        0U, now_tick);
        return;
    }

    PsAppHdmiEdid_ResetInfo(&state->edid_candidate);
    state->edid_block_read_count = 0U;
    state->edid_last_block_index = 0U;
    state->edid_last_read_status = XST_SUCCESS;
    state->edid_crc32_work = 0xffffffffU;
    state->edid_crc32 = 0U;
    memset(state->edid_block0, 0, sizeof(state->edid_block0));
    edid_snapshot_edge_generation = state->hpd_edge_generation;
    reader.read_block = PsAppHdmiLink_ReadEdidBlockCallback;
    reader.context = ctx;
    edid_status = VideoEdid_ReadSink(&reader, &state->edid_candidate);

    /*
     * HPD can fall in the GPIO ISR while the synchronous EDID reader is in I2C.
     * Do not publish those caps or queue a mode from the previous Sink snapshot.
     */
    hpd_now = PsAppHdmiLink_ReadHpdLevel(ctx);
    if (PsAppHdmiHpd_EdidSnapshotCurrent(
            edid_snapshot_edge_generation, state->hpd_edge_generation,
            (u8)((state->hpd_low_seen != 0U) ||
                 (state->hpd_pending != 0U)),
            hpd_now) == 0U) {
        PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] discarded EDID snapshot after HPD event gen=%u/%u pending=%u hpd=%u\r\n",
                   (unsigned int)edid_snapshot_edge_generation,
                   (unsigned int)state->sink_generation,
                   (unsigned int)((state->hpd_low_seen != 0U) ||
                                  (state->hpd_pending != 0U)),
                   (unsigned int)hpd_now);
        PsAppHdmiEdid_ResetInfo(&state->edid_candidate);
        memset(state->edid_block0, 0, sizeof(state->edid_block0));
        state->edid_crc32 = 0U;
        return;
    }

    if (edid_status == VIDEO_EDID_STATUS_DEGRADED) {
        PsAppHdmiLink_HandleEdidFailure(
            ctx,
            PsAppHdmiLink_MapEdidError(state, edid_status,
                                       state->edid_last_block_index,
                                       state->edid_last_read_status),
            (state->edid_candidate.base_valid != 0U) ? 1U : 0U,
            now_tick);
        if (state->edid_read_fail_count < PS_APP_HDMI_EDID_RETRY_LIMIT) {
            return;
        }
        /* After three failed snapshots, keep valid base-only facts but force DVI/VGA. */
        PsAppHdmiLink_ManufacturerToAscii(state->vendor_id, vendor_code);
        PsLog_Event("hdmi", PS_LOG_WARN, "[HDMI] degraded EDID base accepted for safe fallback vendor=%s product=0x%04x block=%u crc32=0x%08x\r\n",
                   vendor_code,
                   (unsigned int)state->product_code,
                   (unsigned int)state->edid.required_cea_block_index,
                   (unsigned int)state->edid_crc32);
        return;
    }
    hpd_now = PsAppHdmiLink_ReadHpdLevel(ctx);
    if (PsAppHdmiHpd_EdidSnapshotCurrent(
            edid_snapshot_edge_generation, state->hpd_edge_generation,
            (u8)((state->hpd_low_seen != 0U) ||
                 (state->hpd_pending != 0U)),
            hpd_now) == 0U) {
        PsAppHdmiEdid_ResetInfo(&state->edid_candidate);
        memset(state->edid_block0, 0, sizeof(state->edid_block0));
        state->edid_crc32 = 0U;
        return;
    }

    if (edid_status != VIDEO_EDID_STATUS_OK ||
        state->edid_candidate.base_valid == 0U) {
        u32 error = PsAppHdmiLink_MapEdidError(state, edid_status,
                                               state->edid_last_block_index,
                                               state->edid_last_read_status);
        PsAppHdmiLink_HandleEdidFailure(ctx, error, 0U, now_tick);
        return;
    }

    state->edid = state->edid_candidate;
    state->edid_crc32 = state->edid_crc32_work ^ 0xffffffffU;
    state->edid_read_fail_count = 0U;
    state->edid_read_ok_count++;
    state->edid_refresh_pending = 0U;
    state->last_error = PS_APP_HDMI_ERR_NONE;
    preferred_valid = state->edid.preferred_timing_valid;
    preferred_h = preferred_valid != 0U ?
                  state->edid.preferred_timing.h_active : 0U;
    preferred_v = preferred_valid != 0U ?
                  state->edid.preferred_timing.v_active : 0U;
    state->preferred_timing_valid = preferred_valid;
    state->preferred_is_640x480p60 =
        ((preferred_valid != 0U) && (preferred_h == 640U) &&
         (preferred_v == 480U)) ? 1U : 0U;
    state->preferred_vic = state->preferred_is_640x480p60 ? 1U : 0U;
    state->vendor_id = ((u16)state->edid_block0[8] << 8) |
                       (u16)state->edid_block0[9];
    state->product_code = (u16)state->edid_block0[10] |
                          ((u16)state->edid_block0[11] << 8);

    if (state->dvi_recovery_latched != 0U) {
        state->present_enable = (state->hpd_level != 0U) ? 1U : 0U;
        return;
    }

    if (boot_safe) {
        (void)PsAppHdmiLink_ApplyLinkMode(ctx, (u8)PS_APP_HDMI_SINK_DVI);
        state->edid_audio_48k_24bit_supported = 0U;
        PsAppHdmiLink_QueueVgaFallback(ctx, state->hpd_level, now_tick);
        state->dvi_recovery_latched = 1U;
        state->video_mode_fallback_attempted = 2U;
        return;
    }
    if (PsAppHdmiLink_GetBuildCapabilities(ctx, &build_capabilities) != XST_SUCCESS ||
        SelectBootMode(&state->edid, &build_capabilities,
                                  &selection) == 0U) {
        state->present_enable = 0U;
        state->video_mode_apply_pending = 0U;
        state->video_mode_commit_sent = 0U;
        state->video_mode_present_after = 0U;
        state->edid_audio_48k_24bit_supported = 0U;
        state->edid_selection_reason = (u8)VIDEO_EDID_SELECTION_NONE;
        state->last_error = PS_APP_HDMI_ERR_NO_COMMON_MODE;
        memset(&state->video_selection, 0, sizeof(state->video_selection));
        state->link_mode_requested = (u8)PS_APP_HDMI_SINK_DVI;
        state->link_mode_request_written =
            (DisconnectOutput(ctx) == XST_SUCCESS) ? 1U : 0U;
        PsLog_Event("hdmi", PS_LOG_ERROR, "[HDMI] valid EDID has no common Sink/TX/PHY mode; output held blank\r\n");
        return;
    }

    selected_mode = (u8)selection.profile_index;
    state->video_selection = selection;
    state->edid_selection_reason = (u8)selection.selection_reason;
    state->selected_vic = selection.vic;
    state->edid_audio_48k_24bit_supported =
        ((selection.link_protocol == VIDEO_EDID_LINK_HDMI) &&
         (selection.lpcm_channels_by_rate_size[2][2] >= 2U)) ? 1U : 0U;
    if (selection.profile_index >= PS_APP_VIDEO_MODE_COUNT ||
        PsAppHdmiLink_ComputeNativeVideoProfile(selected_mode,
                                                &output_profile) == 0U) {
        state->present_enable = 0U;
        state->last_error = PS_APP_HDMI_ERR_NO_COMMON_MODE;
        return;
    }

    state->present_enable = 0U;
    hpd_now = PsAppHdmiLink_ReadHpdLevel(ctx);
    if (PsAppHdmiHpd_EdidSnapshotCurrent(
            edid_snapshot_edge_generation, state->hpd_edge_generation,
            (u8)((state->hpd_low_seen != 0U) ||
                 (state->hpd_pending != 0U)),
            hpd_now) == 0U) {
        PsAppHdmiEdid_ResetInfo(&state->edid);
        state->edid_crc32 = 0U;
        state->edid_audio_48k_24bit_supported = 0U;
        memset(&state->video_selection, 0, sizeof(state->video_selection));
        state->present_enable = 0U;
        state->video_mode_apply_pending = 0U;
        state->video_mode_commit_sent = 0U;
        return;
    }
    link_status = PsAppHdmiLink_ApplyLinkMode(ctx,
                                               (u8)selection.link_protocol);
    if (link_status != XST_SUCCESS) {
        state->last_error = PS_APP_HDMI_ERR_LINK_MODE_FAILED;
        (void)PsAppHdmiLink_ApplyLinkMode(ctx,
                                          (u8)PS_APP_HDMI_SINK_DVI);
        state->edid_audio_48k_24bit_supported = 0U;
    }
    PsAppHdmiLink_QueueVideoProfileAtEdge(
        ctx, &output_profile, 1U, now_tick, edid_snapshot_edge_generation);
    PsAppHdmiLink_ServiceVideoMode(ctx, now_tick);

    PsAppHdmiLink_ManufacturerToAscii(state->vendor_id, vendor_code);
    PsLog_Event("hdmi", PS_LOG_INFO, "[HDMI] EDID valid vendor=%s product=0x%04x blocks=%u read=%u crc32=0x%08x preferred=%ux%u sink=%s link=%s selected_vic=%u reason=%s implicit_vic1=%u audio_48k24=%u vsdb=%u cea_block=%u optional_errors=%u truncated=%u\r\n",
               vendor_code,
               (unsigned int)state->product_code,
               (unsigned int)state->edid.block_count,
               (unsigned int)state->edid_block_read_count,
               (unsigned int)state->edid_crc32,
               (unsigned int)preferred_h,
               (unsigned int)preferred_v,
               PsAppHdmiEdid_SinkName(PsAppHdmiEdid_SinkType(&state->edid)),
               PsAppHdmiEdid_LinkModeName(state->link_mode_requested),
               (unsigned int)selection.vic,
               PsAppHdmiLink_SelectionReasonName(selection.selection_reason),
               (unsigned int)((selection.vic == 1U) &&
                              (state->edid.explicitly_advertised_vic[1] == 0U)),
               (unsigned int)state->edid_audio_48k_24bit_supported,
               (unsigned int)state->edid.hdmi_vsdb_present,
               (unsigned int)state->edid.required_cea_block_index,
               (unsigned int)state->edid.optional_extension_error_count,
               (unsigned int)state->edid.optional_extensions_truncated);
    if (state->edid_audio_48k_24bit_supported == 0U) {
        PsLog_Event("hdmi", PS_LOG_INFO, "[HDMI-AUDIO] Sink does not advertise 2ch LPCM 48kHz/24-bit; HDMI audio remains disabled\r\n");
    }

}

u8 PsAppHdmiLink_ModeSupported(const PsAppHdmiLinkContext *ctx, u8 mode) {
    VideoOutBuildCapabilities capabilities;
    if (ctx == NULL || ctx->state == NULL ||
        PsAppHdmiLink_GetBuildCapabilities(ctx, &capabilities) != XST_SUCCESS)
        return 0U;
    return PsAppVideoMode_SinkSupports(ctx->state->hpd_level ? &ctx->state->edid : NULL,
                                       &capabilities, mode);
}

XStatus PsAppHdmiLink_RequestMode(PsAppHdmiLinkContext *ctx, u8 mode) {
    PsAppVideoModeProfile profile;
    VideoOutBuildCapabilities capabilities;
    VideoEdidSelection selection;
    PsAppHdmiLinkState *state;
    u8 was_dvi_recovery;
    const u8 preference = mode;
    if ((ctx == NULL) || (ctx->state == NULL)) {
        return XST_INVALID_PARAM;
    }
    state = ctx->state;
    if (state->video_mode_apply_pending != 0U) {
        return XST_DEVICE_BUSY;
    }
    was_dvi_recovery = state->dvi_recovery_latched;
    state->dvi_recovery_failed = 0U;
    if (PsAppHdmiLink_GetBuildCapabilities(ctx, &capabilities) != XST_SUCCESS)
        return XST_FAILURE;
    if ((state->hpd_low_seen != 0U) || (state->hpd_pending != 0U)) {
        return XST_DEVICE_BUSY;
    }
    if (state->hpd_level == 0U) return XST_INVALID_PARAM;
    if (mode == PS_APP_HDMI_MODE_AUTO) {
        capabilities.output_mode_mask &= (u16)~rejected_modes;
        if (PsAppVideoMode_SelectSink(&state->edid, &capabilities,
                                      &selection) == 0U)
            return XST_INVALID_PARAM;
        mode = (u8)selection.profile_index;
    } else {
        if (mode == PS_APP_HDMI_MODE_SAFE) mode = PS_APP_VIDEO_MODE_VGA480;
        if (PsAppVideoMode_SelectMode(&state->edid, &capabilities, mode,
                                      &selection) == 0U)
            return XST_INVALID_PARAM;
    }
    if (PsAppHdmiLink_ComputeNativeVideoProfile(mode, &profile) == 0U) {
        return XST_INVALID_PARAM;
    }
    state->video_selection = selection;
    if (was_dvi_recovery != 0U) {
        if ((state->hpd_level != 0U) && (PsAppHdmiEdid_IsValid(&state->edid) != 0U) &&
            (PsAppHdmiLink_ApplyLinkMode(ctx, PsAppHdmiEdid_SinkType(&state->edid)) != XST_SUCCESS)) {
            return XST_FAILURE;
        }
        state->dvi_recovery_preview = 1U;
        state->dvi_recovery_latched = 0U;
    }
    requested_preference = (preference == PS_APP_HDMI_MODE_AUTO) ? preference : mode;
    preview_pending = 1U;
    PsAppHdmiLink_QueueVideoProfile(ctx, &profile, state->hpd_level,
                                    PsAppHdmiLink_GetTick());
    if (was_dvi_recovery != 0U) {
        state->dvi_recovery_latched = 1U;
    }
    return XST_SUCCESS;
}

void PsAppHdmiLink_ConfirmMode(PsAppHdmiLinkContext *ctx) {
    if ((ctx == NULL) || (ctx->state == NULL) ||
        (ctx->state->video_mode_apply_pending != 0U)) {
        return;
    }
    if (preview_pending && ctx->state->hpd_level && !ctx->state->hpd_pending &&
        !ctx->state->hpd_low_seen && ctx->state->present_enable &&
        ctx->state->video_mode_request == ctx->state->video_mode_active) {
        PsSettings_SetDisplay(requested_preference);
        rejected_modes &= (u8)~(1U << ctx->state->video_mode_active);
        boot_safe = 0U;
    }
    preview_pending = 0U;
    ctx->state->video_mode_confirmed = ctx->state->video_mode_active;
    ctx->state->video_mode_confirmed_generation = ctx->state->sink_generation;
    ctx->state->video_mode_confirmed_hpd_edge_generation =
        ctx->state->hpd_edge_generation;
    ctx->state->video_mode_confirmed_link_mode =
        ctx->state->link_mode_requested;
    ctx->state->dvi_recovery_latched = 0U;
    ctx->state->dvi_recovery_preview = 0U;
    if (ctx->state->last_error == PS_APP_HDMI_ERR_VIDEO_MODE_FAILED) {
        ctx->state->last_error = PS_APP_HDMI_ERR_NONE;
    }
}

void PsAppHdmiLink_CancelModePreview(PsAppHdmiLinkContext *ctx) {
    PsAppHdmiLinkState *state;
    u32 now_tick;

    preview_pending = 0U;
    if ((ctx == NULL) || (ctx->state == NULL) ||
        (ctx->state->dvi_recovery_preview == 0U)) {
        return;
    }
    state = ctx->state;
    now_tick = PsAppHdmiLink_GetTick();
    if ((state->hpd_level == 0U) || (state->hpd_low_seen != 0U) ||
        (state->hpd_pending != 0U)) {
        (void)DisconnectOutput(ctx);
        state->present_enable = 0U;
        state->dvi_recovery_latched = 0U;
        state->dvi_recovery_preview = 0U;
        return;
    }
    (void)PsAppHdmiLink_ApplyLinkMode(ctx, (u8)PS_APP_HDMI_SINK_DVI);
    state->dvi_recovery_latched = 0U;
    PsAppHdmiLink_QueueVgaFallback(ctx, (state->hpd_level != 0U) ? 1U : 0U,
                                   now_tick);
    state->dvi_recovery_latched = 1U;
    state->dvi_recovery_preview = 0U;
    state->dvi_recovery_failed = 0U;
    state->video_mode_fallback_attempted = 2U;
}

u8 PsAppHdmiLink_PresentEnabled(const PsAppHdmiLinkContext *ctx) {
    if ((ctx == NULL) || (ctx->state == NULL)) {
        return 1U;
    }
    return ctx->state->present_enable;
}
