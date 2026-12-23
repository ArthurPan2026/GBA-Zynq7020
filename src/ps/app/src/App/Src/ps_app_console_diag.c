#include "App/Src/ps_app_console_internal.h"

#include <string.h>

#include "FreeRTOS.h"
#include "task.h"
#include "App/Inc/ps_log.h"
#include "xiltimer.h"

#include "Diagnostics/Inc/ps_app_diag.h"
#include "Diagnostics/Inc/ps_app_power_monitor.h"
#include "Gba/Inc/ps_gba_regs.h"
#include "Video/Inc/ps_app_video.h"
#include "Video/Inc/ps_app_video_mode_logic.h"
#include "xil_io.h"
#include "Common/Inc/ps_app_time.h"
#include "Vdma/Inc/ps_hdmi_vdma.h"

#define PS_APP_CPUSET_PC_START 0x08056166U
#define PS_APP_CPUSET_PC_END   0x08056184U
#define PS_APP_VRAM_STATE_WRITE      21U
#define PS_APP_VRAM_STATE_WAITWRITE  22U
#define PS_APP_POWER_SAMPLE_INTERVAL_MS 200U
#define PS_APP_POWER_DEFAULT_SECONDS   10U
#define PS_APP_POWER_MAX_SECONDS      600U
#define PS_APP_POWER_DEFAULT_INPUT_MV 5000U

static void PsAppConsole_RunPowerMeasurement(void) {
    char *arg1;
    char *arg2;
    char *extra;
    u32 duration_seconds;
    u32 input_mv;
    u32 target_samples;
    u32 valid_samples;
    u32 invalid_samples;
    u32 min_current_ma;
    u32 max_current_ma;
    u32 average_raw12;
    u32 average_current_ma;
    u32 average_power_mw;
    u32 i;
    u64 raw12_sum;
    u64 current_ma_sum;
    PsAppPowerSample sample;
    int status;

    duration_seconds = PS_APP_POWER_DEFAULT_SECONDS;
    input_mv = PS_APP_POWER_DEFAULT_INPUT_MV;
    arg1 = strtok(NULL, " \t");
    arg2 = strtok(NULL, " \t");
    extra = strtok(NULL, " \t");
    if (((arg1 != NULL) &&
         (PsAppConsole_ParseU32Value(arg1, &duration_seconds) != 0)) ||
        ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &input_mv) != 0)) ||
        (extra != NULL) ||
        (duration_seconds == 0U) ||
        (duration_seconds > PS_APP_POWER_MAX_SECONDS) ||
        (input_mv < 4500U) || (input_mv > 5500U)) {
        PS_CMD_ERROR(PS_CMD_INVALID, "[POWER] usage: power [seconds 1-600] [input_mV 4500-5500]\r\n");
        return;
    }

    status = PsAppPowerMonitor_Init();
    if (status != XST_SUCCESS) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[POWER] XADC init failed status=%d\r\n", status);
        return;
    }

    target_samples = duration_seconds * (1000U / PS_APP_POWER_SAMPLE_INTERVAL_MS);
    valid_samples = 0U;
    invalid_samples = 0U;
    min_current_ma = 0xFFFFFFFFU;
    max_current_ma = 0U;
    raw12_sum = 0U;
    current_ma_sum = 0U;

    PsLog_Printf("[POWER] start seconds=%u input_mV_assumed=%u source=IMON(VP/VN) avg=256\r\n",
               (unsigned int)duration_seconds,
               (unsigned int)input_mv);

    vTaskDelay(PsAppTime_MsToTicksCeil(250U));
    for (i = 0U; i < target_samples; ++i) {
        status = PsAppPowerMonitor_Read(&sample);
        if (status == XST_SUCCESS) {
            raw12_sum += sample.raw12;
            current_ma_sum += sample.current_ma;
            if (sample.current_ma < min_current_ma) {
                min_current_ma = sample.current_ma;
            }
            if (sample.current_ma > max_current_ma) {
                max_current_ma = sample.current_ma;
            }
            valid_samples++;
        } else {
            invalid_samples++;
        }

        if ((i + 1U) < target_samples) {
            vTaskDelay(PsAppTime_MsToTicksCeil(PS_APP_POWER_SAMPLE_INTERVAL_MS));
        }
    }

    if (valid_samples == 0U) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[POWER] no valid XADC samples invalid=%u\r\n",
                   (unsigned int)invalid_samples);
        return;
    }

    average_raw12 = (u32)((raw12_sum + (valid_samples / 2U)) / valid_samples);
    average_current_ma = (u32)((current_ma_sum + (valid_samples / 2U)) / valid_samples);
    average_power_mw = (u32)(((u64)average_current_ma * input_mv + 500U) / 1000U);

    PsLog_Printf("[POWER] done samples=%u invalid=%u raw12_avg=%u current_avg_mA=%u current_min_mA=%u current_max_mA=%u input_mV_assumed=%u power_est_mW=%u\r\n",
               (unsigned int)valid_samples,
               (unsigned int)invalid_samples,
               (unsigned int)average_raw12,
               (unsigned int)average_current_ma,
               (unsigned int)min_current_ma,
               (unsigned int)max_current_ma,
               (unsigned int)input_mv,
               (unsigned int)average_power_mw);
}

static u32 PsAppConsole_TicksToMs(u64 ticks) {
#if defined(COUNTS_PER_SECOND) && (COUNTS_PER_SECOND != 0)
    u64 scaled = (ticks * 1000ULL) + ((u64)(COUNTS_PER_SECOND) / 2ULL);
    return (u32)(scaled / (u64)(COUNTS_PER_SECOND));
#else
    return (u32)ticks;
#endif
}

static u32 PsAppConsole_DeltaMasked(u32 start, u32 end, u32 mask) {
    return (end - start) & mask;
}

static u32 PsAppConsole_ReadDisplayFrameIdx(PsAppRuntimeContext *app) {
    return (app != NULL) ? PsAppVideo_DefaultFrameIndex(app->video_ctx) : 0U;
}

static const char *PsAppConsole_PcRegionName(u32 pc) {
    if (pc < 0x00004000U) {
        return "BIOS";
    }
    if ((pc >= 0x03000000U) && (pc <= 0x03007FFFU)) {
        return "IWRAM";
    }
    if ((pc >= 0x08000000U) && (pc <= 0x0DFFFFFFU)) {
        return "ROM";
    }
    return "OTHER";
}

static const char *PsAppConsole_MemStateName(u32 state) {
    switch (state) {
        case 0U:  return "IDLE";
        case 1U:  return "READBIOS";
        case 2U:  return "READSMALLRAM";
        case 11U: return "WAIT_SDRAM";
        case 14U: return "ROTATE";
        case PS_APP_VRAM_STATE_WRITE: return "WRITE_VRAM";
        case PS_APP_VRAM_STATE_WAITWRITE: return "VRAMWAITWRITE";
        default: return "OTHER";
    }
}

static void PsAppConsole_PrintVramWhySnapshot(PsAppRuntimeContext *app) {
    u32 regs0;
    u32 regs1;
    u32 regs2;
    u32 regs3;
    u32 regs4;
    u32 hits;
    u32 rings[4];
    u32 dist0;
    u32 dist1;
    u32 dma_tr[9];
    u32 wait0;
    u32 wait1;
    u32 wait2;
    u32 wait3;
    u32 dma_dbg;
    u32 i;

    if (app == NULL) {
        return;
    }

    regs0 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_REGS0);
    regs1 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_REGS1);
    regs2 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_REGS2);
    regs3 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_REGS3);
    regs4 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_REGS4);
    hits  = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_HITS);
    rings[0] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_RING0);
    rings[1] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_RING1);
    rings[2] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_RING2);
    rings[3] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_RING3);
    dist0 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_DIST0);
    dist1 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_DIST1);
    dma_tr[0] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR0);
    dma_tr[1] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR1);
    dma_tr[2] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR2);
    dma_tr[3] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR3);
    dma_tr[4] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR4);
    dma_tr[5] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR5);
    dma_tr[6] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR6);
    dma_tr[7] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR7);
    dma_tr[8] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA_TR8);
    wait0 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_WAIT0);
    wait1 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_WAIT1);
    wait2 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_WAIT2);
    wait3 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_WAIT3);
    dma_dbg = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA);

    PsLog_Printf("[VRREG] last dispcnt=0x%04x bldcnt=0x%04x bg0=0x%04x bg1=0x%04x bg2=0x%04x bg3=0x%04x\r\n",
               (unsigned int)(regs0 & 0xFFFFU),
               (unsigned int)((regs0 >> 16) & 0xFFFFU),
               (unsigned int)(regs1 & 0xFFFFU),
               (unsigned int)((regs1 >> 16) & 0xFFFFU),
               (unsigned int)(regs2 & 0xFFFFU),
               (unsigned int)((regs2 >> 16) & 0xFFFFU));
    PsLog_Printf("[VRREG] cnt dispcnt=%u bldcnt=%u bg0=%u bg1=%u bg2=%u bg3=%u hits_cpu=%u hits_dma=%u\r\n",
               (unsigned int)(regs3 & 0xFFU),
               (unsigned int)((regs3 >> 8) & 0xFFU),
               (unsigned int)((regs3 >> 16) & 0xFFU),
               (unsigned int)((regs3 >> 24) & 0xFFU),
               (unsigned int)(regs4 & 0xFFU),
               (unsigned int)((regs4 >> 8) & 0xFFU),
               (unsigned int)(hits & 0xFFFFU),
               (unsigned int)((hits >> 16) & 0xFFFFU));
    PsLog_Printf("[VRREG] dist pal=%u vram=%u oam=%u\r\n",
               (unsigned int)(dist0 & 0xFFFFU),
               (unsigned int)((dist0 >> 16) & 0xFFFFU),
               (unsigned int)(dist1 & 0xFFFFU));

    for (i = 0U; i < 4U; ++i) {
        u32 raw = rings[i];
        u32 src_dma = (raw >> 31) & 0x1U;
        u32 nz = (raw >> 30) & 0x1U;
        u32 be = (raw >> 26) & 0xFU;
        u32 acc = (raw >> 24) & 0x3U;
        u32 ofs = (raw >> 6) & 0x3FFFFU;
        PsLog_Printf("[VRREG] ring%u src=%s ofs=0x%05x acc=%u be=0x%x nz=%u raw=0x%08x\r\n",
                   (unsigned int)i,
                   (src_dma != 0U) ? "DMA" : "CPU",
                   (unsigned int)ofs,
                   (unsigned int)acc,
                   (unsigned int)be,
                   (unsigned int)nz,
                   (unsigned int)raw);
    }

    for (i = 0U; i < 4U; ++i) {
        u32 start_src = dma_tr[i] & 0x0FFFFFFFU;
        u32 finish_dst = dma_tr[i + 4U] & 0x0FFFFFFFU;
        u32 start_cnt = (dma_tr[8] >> (i * 8U)) & 0xFFU;
        u32 start_valid = (dma_dbg >> (28U + i)) & 0x1U;
        u32 finish_valid = (dma_dbg >> (24U + i)) & 0x1U;
        u32 vram_seen = (dma_dbg >> (20U + i)) & 0x1U;
        PsLog_Printf("[DMATR] ch%u start_src=0x%07x finish_dst=0x%07x start_cnt_l8=%u\r\n",
                   (unsigned int)i,
                   (unsigned int)start_src,
                   (unsigned int)finish_dst,
                   (unsigned int)start_cnt);
        PsLog_Printf("[DMATR] ch%u start=%u finish=%u dst_vram_seen=%u\r\n",
                   (unsigned int)i,
                   (unsigned int)start_valid,
                   (unsigned int)finish_valid,
                   (unsigned int)vram_seen);
    }

    PsLog_Printf("[WAIT] ie_chg=%u if_chg=%u wake_cnt=%u ime_chg=%u last_src=%u flags(ime/irq/dma/idle)=%u%u%u%u\r\n",
               (unsigned int)((wait0 >> 16) & 0xFFFFU),
               (unsigned int)(wait0 & 0xFFFFU),
               (unsigned int)((wait1 >> 16) & 0xFFFFU),
               (unsigned int)((wait1 >> 8) & 0xFFU),
               (unsigned int)((wait1 >> 4) & 0xFU),
               (unsigned int)((wait1 >> 3) & 0x1U),
               (unsigned int)((wait1 >> 2) & 0x1U),
               (unsigned int)((wait1 >> 1) & 0x1U),
               (unsigned int)(wait1 & 0x1U));
    PsLog_Printf("[WAIT] last_ie=0x%04x last_if=0x%04x cur_ie=0x%04x cur_if=0x%04x\r\n",
               (unsigned int)((wait2 >> 16) & 0xFFFFU),
               (unsigned int)(wait2 & 0xFFFFU),
               (unsigned int)((wait3 >> 16) & 0xFFFFU),
               (unsigned int)(wait3 & 0xFFFFU));
}

static void PsAppConsole_RunVramProbe(PsAppConsoleContext *ctx,
                                      u32 samples,
                                      u32 interval_ms,
                                      u8 dump_bundle) {
    PsAppRuntimeContext *app;
    u32 idx;
    u32 first_vreq = 0U;
    u32 first_vwe = 0U;
    u32 first_vblk = 0U;
    u32 first_seq = 0U;
    u32 last_vreq = 0U;
    u32 last_vwe = 0U;
    u32 last_vblk = 0U;
    u32 last_seq = 0U;
    u32 first_pal = 0U;
    u32 first_vram = 0U;
    u32 first_oam = 0U;
    u32 last_pal = 0U;
    u32 last_vram = 0U;
    u32 last_oam = 0U;
    u32 prev_vreq = 0U;
    u32 prev_vwe = 0U;
    u32 prev_vblk = 0U;
    u32 sw_window_hits = 0U;
    u32 hw_window_hits = 0U;
    u32 write_state_hits = 0U;
    u32 waitwrite_hits = 0U;
    u32 rom_pc_hits = 0U;
    u32 iwram_pc_hits = 0U;
    u32 bios_pc_hits = 0U;
    u32 first_seen_set = 0U;

    if ((ctx == NULL) || (ctx->runtime == NULL)) {
        return;
    }
    app = ctx->runtime;

    if (samples == 0U) {
        samples = 16U;
    }
    if (samples > PS_APP_TRACE_MAX_SAMPLES) {
        samples = PS_APP_TRACE_MAX_SAMPLES;
    }
    if (interval_ms > 5000U) {
        interval_ms = 5000U;
    }

    PsLog_Printf("[VRAM] begin samples=%u interval_ms=%u pc_win=0x%08x..0x%08x\r\n",
               (unsigned int)samples,
               (unsigned int)interval_ms,
               (unsigned int)PS_APP_CPUSET_PC_START,
               (unsigned int)PS_APP_CPUSET_PC_END);
    PsLog_Printf("[VRAM] fields: state/miss/fbseq/vreq/vwe/vblk/vnz + cpuset(sw/hw) + iwram(iw_win/iw_seen/iw_cnt)\r\n");

    for (idx = 0U; idx < samples; ++idx) {
        u32 ctrl = PsGbaRegs_Read(app->regs, GBA_REG_CTRL);
        u32 pc = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_PC);
        u32 mix = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_MIX);
        u32 mem = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_MEM);
        u32 dma = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA);
        u32 status1 = PsGbaRegs_Read(app->regs, GBA_REG_STATUS1);
        u32 fbseq = PsGbaRegs_Read(app->regs, GBA_REG_FB_CAP_SEQ);
        u32 fbcap = PsGbaRegs_Read(app->regs, GBA_REG_FB_CAP_STATUS);
        u32 cpuset = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_CPUSET);
        u32 dist0 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_DIST0);
        u32 dist1 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_VRAM_DIST1);
        u32 park = PsAppConsole_ReadDisplayFrameIdx(app);
        u32 state = mem & 0xFFU;
        u32 vreq = (mem >> 8) & 0xFFU;
        u32 vwe = (mem >> 16) & 0xFFU;
        u32 vblk = (mem >> 24) & 0xFU;
        u32 vnz = (mem >> 31) & 0x1U;
        u32 frame = status1 & 0x3U;
        u32 miss = PsGbaRegs_Missing(app->regs);
        u32 vsync = (status1 >> 16) & 0xFFFFU;
        u32 sw_in_window = ((pc >= PS_APP_CPUSET_PC_START) && (pc <= PS_APP_CPUSET_PC_END)) ? 1U : 0U;
        u32 hw_in_window = (cpuset >> 17) & 0x1U;
        u32 cs_seen = (cpuset >> 16) & 0x1U;
        u32 cs_cnt = cpuset & 0xFFFFU;
        u32 iw_in_window = (cpuset >> 27) & 0x1U;
        u32 iw_seen      = (cpuset >> 26) & 0x1U;
        u32 iw_cnt       = (cpuset >> 18) & 0xFFU;
        u32 d_vreq = 0U;
        u32 d_vwe = 0U;
        u32 d_vblk = 0U;

        if (first_seen_set == 0U) {
            first_vreq = vreq;
            first_vwe = vwe;
            first_vblk = vblk;
            first_seq = fbseq;
            first_pal = dist0 & 0xFFFFU;
            first_vram = (dist0 >> 16) & 0xFFFFU;
            first_oam = dist1 & 0xFFFFU;
            first_seen_set = 1U;
        } else {
            d_vreq = PsAppConsole_DeltaMasked(prev_vreq, vreq, 0xFFU);
            d_vwe = PsAppConsole_DeltaMasked(prev_vwe, vwe, 0xFFU);
            d_vblk = PsAppConsole_DeltaMasked(prev_vblk, vblk, 0x0FU);
        }

        prev_vreq = vreq;
        prev_vwe = vwe;
        prev_vblk = vblk;
        last_vreq = vreq;
        last_vwe = vwe;
        last_vblk = vblk;
        last_seq = fbseq;
        last_pal = dist0 & 0xFFFFU;
        last_vram = (dist0 >> 16) & 0xFFFFU;
        last_oam = dist1 & 0xFFFFU;

        if (sw_in_window != 0U) {
            sw_window_hits++;
        }
        if (hw_in_window != 0U) {
            hw_window_hits++;
        }
        if (state == PS_APP_VRAM_STATE_WRITE) {
            write_state_hits++;
        }
        if (state == PS_APP_VRAM_STATE_WAITWRITE) {
            waitwrite_hits++;
        }
        if (pc < 0x00004000U) {
            bios_pc_hits++;
        } else if ((pc >= 0x03000000U) && (pc <= 0x03007FFFU)) {
            iwram_pc_hits++;
        } else if ((pc >= 0x08000000U) && (pc <= 0x0DFFFFFFU)) {
            rom_pc_hits++;
        }

        PsLog_Printf("[VRAM] i=%u pc=0x%08x region=%s state=0x%02x(%s) thumb=%u mode=0x%x frame=%u miss=%u vsync=%u fbseq=%u fbbuf=%u park=%u vreq=%u dreq=%u vwe=%u dwe=%u vblk=%u dblk=%u vnz=%u sw_win=%u hw_win=%u seen=%u cs_cnt=%u iw_win=%u iw_seen=%u iw_cnt=%u mem=0x%08x dma=0x%08x romsafe=%u\r\n",
                   (unsigned int)idx,
                   (unsigned int)pc,
                   PsAppConsole_PcRegionName(pc),
                   (unsigned int)state,
                   PsAppConsole_MemStateName(state),
                   (unsigned int)((mix >> 5) & 0x1U),
                   (unsigned int)((mix >> 6) & 0xFU),
                   (unsigned int)frame,
                   (unsigned int)miss,
                   (unsigned int)vsync,
                   (unsigned int)fbseq,
                   (unsigned int)(fbcap & 0x1U),
                   (unsigned int)park,
                   (unsigned int)vreq,
                   (unsigned int)d_vreq,
                   (unsigned int)vwe,
                   (unsigned int)d_vwe,
                   (unsigned int)vblk,
                   (unsigned int)d_vblk,
                   (unsigned int)vnz,
                   (unsigned int)sw_in_window,
                   (unsigned int)hw_in_window,
                   (unsigned int)cs_seen,
                   (unsigned int)cs_cnt,
                   (unsigned int)iw_in_window,
                   (unsigned int)iw_seen,
                   (unsigned int)iw_cnt,
                   (unsigned int)mem,
                   (unsigned int)dma,
                   (unsigned int)((ctrl & GBA_CTRL_ROM_DDR_SAFE) != 0U));

        if ((idx + 1U) < samples) {
            vTaskDelay(PsAppTime_MsToTicksCeil(interval_ms));
        }
    }

    PsLog_Printf("[VRAM] summary dseq=%u dvreq=%u dvwe=%u dvblk=%u dpal=%u dvram=%u doam=%u sw_hits=%u hw_hits=%u write_state=%u waitwrite_state=%u pc_hits(bios=%u iwram=%u rom=%u)\r\n",
               (unsigned int)PsAppConsole_DeltaMasked(first_seq, last_seq, 0xFFFFFFFFU),
               (unsigned int)PsAppConsole_DeltaMasked(first_vreq, last_vreq, 0xFFU),
               (unsigned int)PsAppConsole_DeltaMasked(first_vwe, last_vwe, 0xFFU),
               (unsigned int)PsAppConsole_DeltaMasked(first_vblk, last_vblk, 0x0FU),
               (unsigned int)PsAppConsole_DeltaMasked(first_pal, last_pal, 0xFFFFU),
               (unsigned int)PsAppConsole_DeltaMasked(first_vram, last_vram, 0xFFFFU),
               (unsigned int)PsAppConsole_DeltaMasked(first_oam, last_oam, 0xFFFFU),
               (unsigned int)sw_window_hits,
               (unsigned int)hw_window_hits,
               (unsigned int)write_state_hits,
               (unsigned int)waitwrite_hits,
               (unsigned int)bios_pc_hits,
               (unsigned int)iwram_pc_hits,
               (unsigned int)rom_pc_hits);

    {
        u32 w0 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_WORD0);
        u32 w1 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_WORD1);
        u32 n0 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_NEXT0);
        u32 n1 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_NEXT1);
        u32 st = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_STAT);
        PsLog_Printf("[VRAM] ddratom w0=0x%08x w1=0x%08x n0=0x%08x n1=0x%08x st=0x%08x sw_d0=%u sw_d1=%u\r\n",
                   (unsigned int)w0,
                   (unsigned int)w1,
                   (unsigned int)n0,
                   (unsigned int)n1,
                   (unsigned int)st,
                   (unsigned int)((w0 != n0) ? 1U : 0U),
                   (unsigned int)((w1 != n1) ? 1U : 0U));
    }

    PsAppConsole_PrintVramWhySnapshot(app);

    if ((dump_bundle != 0U) && (ctx->diag != NULL)) {
        u32 default_buf = 0U;
        if (ctx->video != NULL) {
            default_buf = PsAppVideo_DefaultCaptureBuffer(ctx->video) & 0x1U;
        }
        PsAppDiag_PrintDdrLogSnapshot(ctx->diag, "vram");
        PsAppDiag_PrintChainSnapshot(ctx->diag, "vram");
        PsAppDiag_PrintVdmaSnapshot(ctx->diag, "vram");
        PsAppDiag_PrintPixcapSummary(ctx->diag, default_buf);
    }
}

static void PsAppConsole_RunFpsTest(PsAppConsoleContext *ctx, u32 duration_ms, u32 sample_ms) {
    PsAppRuntimeContext *app;
    u32 start_status1;
    u32 end_status1;
    u32 start_ctrl;
    u32 end_ctrl;
    u32 start_miss;
    u32 end_miss;
    u32 start_vsync;
    u32 end_vsync;
    u32 start_cap_seq;
    u32 end_cap_seq;
    u32 delta_cap_seq;
    u32 start_blit_count;
    u32 end_blit_count;
    u32 delta_blit_count;
    u32 start_blit_total_us;
    u32 end_blit_total_us;
    u32 delta_blit_total_us;
    u32 start_fb_flip_count;
    u32 end_fb_flip_count;
    u32 delta_fb_flip_count;
    u32 start_blit_shadow_hash_change_count;
    u32 end_blit_shadow_hash_change_count;
    u32 delta_blit_shadow_hash_change_count;
    u32 blit_shadow_hash_change_hz_x100;
    u32 start_display_frame;
    u32 end_display_frame;
    u32 elapsed_ms;
    u32 xtime_elapsed_ms;
    u32 tick_delta;
    u32 duration_ticks;
    u32 sample_ticks;
    u32 effective_sample_ms;
    u32 fb_flip_fps_x100;
    u32 cap_fps_x100;
    u32 blit_fps_x100;
    u32 evip_input_sof_fps_x100;
    u32 start_evip_input_sof_count;
    u32 end_evip_input_sof_count;
    u32 delta_evip_input_sof_count;
    VideoOutIo evip_io;
    VideoOutStatus evip_status;
    u32 present_ratio_x10;
    u32 window_blit_avg_us;
    u64 rate_scale;
    TickType_t start_tick;
    TickType_t current_tick;
    TickType_t end_tick;
    XTime xtime_begin;
    XTime xtime_end;

    if ((ctx == NULL) || (ctx->runtime == NULL)) {
        return;
    }

    app = ctx->runtime;
    if (duration_ms == 0U) {
        duration_ms = 5000U;
    }
    if (sample_ms == 0U) {
        sample_ms = PsAppTime_TicksToMsFloor((TickType_t)1U);
    }
    if (sample_ms > duration_ms) {
        sample_ms = duration_ms;
    }
    if ((app->vdma == NULL) || (app->vdma->is_ready == 0U) || (app->vdma->frame_count == 0U)) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[FPS] hdmi vdma not ready\r\n");
        return;
    }

    PsGbaPerf first, last;
    static struct { u32 ms, miss, pc, dma, mem, addr, meta; } burst[24];
    u32 nburst = 0;
    u32 generation = app->rom->generation, game = app->rom->loaded;
    u32 mode = app->hdmi->video_mode_request_generation, hpd = app->hdmi->hpd_edge_generation;
    u32 start_dma_errors = app->video->vdma_err_count;
    u32 faults[7], cap_gap = 0U, submit_gap, prev_frame;
    TickType_t last_frame_tick;
    if (PsGbaRegs_Perf(app->regs, 1U, &first) != XST_SUCCESS) goto timeout;
    for (unsigned i = 0; i < 7; i++) faults[i] = app->video->blit_fault[i];
    start_status1 = PsGbaRegs_Read(app->regs, GBA_REG_STATUS1);
    start_miss = first.missing;
    start_vsync = (start_status1 >> 16) & 0xFFFFU;
    start_ctrl = PsGbaRegs_Read(app->regs, GBA_REG_CTRL);
    start_cap_seq = first.frame;
    start_blit_count = app->video->blit_count;
    start_blit_total_us = app->video->window_copy_us;
    /* EVIP FRAME_COUNT increments when it accepts a new input SOF. */
    evip_io = VideoOutXilinx_GetIo(&app->vdma->video_out);
    if (VideoOut_GetStatus(&evip_io, &evip_status) != 0) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[FPS] EVIP status unavailable; frame rate not measured\r\n");
        return;
    }
    start_evip_input_sof_count = evip_status.frame_count;
    start_fb_flip_count = app->video->display_frame_change_count;
    start_blit_shadow_hash_change_count = app->video->blit_shadow_hash_change_count;
    start_display_frame = PsAppConsole_ReadDisplayFrameIdx(app);
    start_tick = xTaskGetTickCount();
    prev_frame = first.frame;
    last_frame_tick = start_tick;
    app->video->blit_last_tick = start_tick;
    app->video->blit_consecutive = 0U;
    app->video->blit_peak_fail = 0U;
    app->video->blit_max_gap_ticks = 0U;
    app->video->perf_monitor = 1U;
    XTime_GetTime(&xtime_begin);

    duration_ticks = PsAppTime_MsToTicksCeil(duration_ms);
    if (duration_ticks == 0U) {
        duration_ticks = 1U;
    }
    sample_ticks = PsAppTime_MsToTicksCeil(sample_ms);
    if (sample_ticks == 0U) {
        sample_ticks = 1U;
    }
    if (sample_ticks > PsAppTime_MsToTicksCeil(10U)) sample_ticks = PsAppTime_MsToTicksCeil(10U);
    effective_sample_ms = PsAppTime_TicksToMsFloor(sample_ticks);
    if (effective_sample_ms == 0U) {
        effective_sample_ms = sample_ms;
    }

    PsLog_Printf("[FPS] test start mode=display window=%u ms sample_req=%u ms sample_eff=%u ms\r\n",
               (unsigned int)duration_ms,
               (unsigned int)sample_ms,
               (unsigned int)effective_sample_ms);

    do {
        vTaskDelay(sample_ticks);
        current_tick = xTaskGetTickCount();
        u32 seq = PsGbaRegs_Read(app->regs, GBA_REG_FB_CAP_SEQ);
        u32 gap = (u32)(current_tick - last_frame_tick);
        if (gap > cap_gap) cap_gap = gap;
        if (seq != prev_frame) {
            last_frame_tick = current_tick;
            prev_frame = seq;
        }
        if (game && nburst < 24U) {
            PsGbaPerf probe;
            if (PsGbaRegs_Perf(app->regs, 0U, &probe) != XST_SUCCESS) {
                app->video->perf_monitor = 0;
                goto timeout;
            }
            if (probe.missing != (nburst ? burst[nburst-1].miss : first.missing)) {
                burst[nburst].ms = PsAppTime_TicksToMsFloor(current_tick - start_tick);
                burst[nburst].miss = probe.missing;
                burst[nburst].pc = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_PC);
                burst[nburst].dma = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_DMA);
                burst[nburst].mem = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_MEM);
                burst[nburst].addr = PsGbaRegs_Read(app->regs, GBA_REG_DBG_DDR_LAST_ADDR);
                burst[nburst].meta = PsGbaRegs_Read(app->regs, GBA_REG_DBG_DDR_LAST_META);
                nburst++;
            }
        }
        if (generation != app->rom->generation || game != app->rom->loaded ||
            mode != app->hdmi->video_mode_request_generation || hpd != app->hdmi->hpd_edge_generation)
            goto invalid;
        /* Cast through TickType_t so subtraction remains correct across tick wrap. */
        tick_delta = (u32)(TickType_t)(current_tick - start_tick);

    } while (tick_delta < (u32)duration_ticks);

    app->video->perf_monitor = 0U;
    u32 peak_fail = app->video->blit_peak_fail;
    u32 dma_errors = app->video->vdma_err_count - start_dma_errors;
    submit_gap = current_tick - app->video->blit_last_tick;
    if (submit_gap < app->video->blit_max_gap_ticks) submit_gap = app->video->blit_max_gap_ticks;
    if (PsGbaRegs_Perf(app->regs, 0U, &last) != XST_SUCCESS) goto timeout;
    u32 target = last.target - first.target;
    u32 missing = last.missing - first.missing;
    if (last.epoch != first.epoch || last.rom_epoch != first.rom_epoch ||
        generation != app->rom->generation || game != app->rom->loaded ||
        mode != app->hdmi->video_mode_request_generation || hpd != app->hdmi->hpd_edge_generation ||
        (game && (!(first.status & last.status & 8U) || !target || missing > target))) goto invalid;
    for (unsigned i = 0; i < 7; i++) faults[i] = app->video->blit_fault[i] - faults[i];
    end_status1 = PsGbaRegs_Read(app->regs, GBA_REG_STATUS1);
    end_miss = last.missing;
    end_vsync = (end_status1 >> 16) & 0xFFFFU;
    end_ctrl = PsGbaRegs_Read(app->regs, GBA_REG_CTRL);
    end_cap_seq = last.frame;
    end_blit_count = app->video->blit_count;
    end_blit_total_us = app->video->window_copy_us;
    if (VideoOut_GetStatus(&evip_io, &evip_status) != 0) {
        PS_CMD_ERROR(PS_CMD_FAILED, "[FPS] EVIP status unavailable; frame rate not measured\r\n");
        return;
    }
    end_evip_input_sof_count = evip_status.frame_count;
    end_fb_flip_count = app->video->display_frame_change_count;
    end_blit_shadow_hash_change_count = app->video->blit_shadow_hash_change_count;
    end_display_frame = PsAppConsole_ReadDisplayFrameIdx(app);
    end_tick = xTaskGetTickCount();
    tick_delta = (u32)(TickType_t)(end_tick - start_tick);
    XTime_GetTime(&xtime_end);

    if (tick_delta == 0U) {
        tick_delta = 1U;
    }
    elapsed_ms = PsAppTime_TicksToMsFloor((TickType_t)tick_delta);
    if (elapsed_ms == 0U) {
        elapsed_ms = 1U;
    }
    xtime_elapsed_ms = PsAppConsole_TicksToMs((u64)(xtime_end - xtime_begin));

    delta_fb_flip_count = end_fb_flip_count - start_fb_flip_count;
    delta_cap_seq = end_cap_seq - start_cap_seq;
    delta_blit_count = end_blit_count - start_blit_count;
    delta_blit_total_us = end_blit_total_us - start_blit_total_us;
    delta_evip_input_sof_count =
        end_evip_input_sof_count - start_evip_input_sof_count;
    delta_blit_shadow_hash_change_count =
        end_blit_shadow_hash_change_count - start_blit_shadow_hash_change_count;

    /* The park index is sampled by the 100Hz video task; this rate can undercount
     * transitions between polls and is not a VDMA completion or HDMI refresh rate.
     * The ratio below is successful software blit requests per capture sequence. */
    rate_scale = (u64)configTICK_RATE_HZ * 100ULL;
    fb_flip_fps_x100 =
        (u32)(((u64)delta_fb_flip_count * rate_scale + (u64)(tick_delta / 2U)) / (u64)tick_delta);
    cap_fps_x100 =
        (u32)(((u64)delta_cap_seq * rate_scale + (u64)(tick_delta / 2U)) / (u64)tick_delta);
    blit_fps_x100 =
        (u32)(((u64)delta_blit_count * rate_scale + (u64)(tick_delta / 2U)) / (u64)tick_delta);
    evip_input_sof_fps_x100 =
        (u32)(((u64)delta_evip_input_sof_count * rate_scale + (u64)(tick_delta / 2U)) / (u64)tick_delta);
    blit_shadow_hash_change_hz_x100 =
        (u32)(((u64)delta_blit_shadow_hash_change_count * rate_scale + (u64)(tick_delta / 2U)) / (u64)tick_delta);
    present_ratio_x10 = (delta_cap_seq != 0U) ?
                        (u32)(((u64)delta_blit_count * 1000ULL + (u64)(delta_cap_seq / 2U)) / (u64)delta_cap_seq) :
                        0U;
    /* Calibrate accumulated XTime durations against this RTOS-tick window. */
    window_blit_avg_us = ((delta_blit_count != 0U) && (xtime_elapsed_ms != 0U)) ?
                         (u32)((((u64)delta_blit_total_us * (u64)elapsed_ms) +
                                (((u64)delta_blit_count * (u64)xtime_elapsed_ms) / 2ULL)) /
                               ((u64)delta_blit_count * (u64)xtime_elapsed_ms)) :
                         0U;

    PsLog_Printf("[FPS] elapsed=%u ms xtime_scaled=%u ms tick_delta=%u park_idx_poll_delta=%u frame_begin=%u frame_end=%u cap_delta=%u blit_delta=%u ctrl=0x%08x->0x%08x lock=%u->%u cputurbo=%u->%u cycles_vsync_speed=%u->%u cycles_missing=%u->%u cycles_missing_delta=%u\r\n",
               (unsigned int)elapsed_ms,
               (unsigned int)xtime_elapsed_ms,
               (unsigned int)tick_delta,
               (unsigned int)delta_fb_flip_count,
               (unsigned int)start_display_frame,
               (unsigned int)end_display_frame,
               (unsigned int)delta_cap_seq,
               (unsigned int)delta_blit_count,
               (unsigned int)start_ctrl,
               (unsigned int)end_ctrl,
               (unsigned int)((start_ctrl >> 1) & 0x1U),
               (unsigned int)((end_ctrl >> 1) & 0x1U),
               (unsigned int)((start_ctrl >> 2) & 0x1U),
               (unsigned int)((end_ctrl >> 2) & 0x1U),
               (unsigned int)start_vsync,
               (unsigned int)end_vsync,
               (unsigned int)start_miss,
               (unsigned int)end_miss,
               (unsigned int)missing);
    PsLog_Printf("[FPS] park_idx_poll_hz=%u.%02u capture_seq_fps=%u.%02u ps_frame_submit_fps=%u.%02u evip_input_sof_fps=%u.%02u blit_capture_ratio=%u.%1u%% source_copy_avg_us=%u seq_gap_max=%u\r\n",
               (unsigned int)(fb_flip_fps_x100 / 100U),
               (unsigned int)(fb_flip_fps_x100 % 100U),
               (unsigned int)(cap_fps_x100 / 100U),
               (unsigned int)(cap_fps_x100 % 100U),
               (unsigned int)(blit_fps_x100 / 100U),
               (unsigned int)(blit_fps_x100 % 100U),
               (unsigned int)(evip_input_sof_fps_x100 / 100U),
               (unsigned int)(evip_input_sof_fps_x100 % 100U),
               (unsigned int)(present_ratio_x10 / 10U),
               (unsigned int)(present_ratio_x10 % 10U),
               (unsigned int)window_blit_avg_us,
               (unsigned int)app->video->blit_seq_gap_max);
    PsLog_Printf("[FPS] source_frame_content_changes=%u source_frame_content_change_hz=%u.%02u\r\n",
               (unsigned int)delta_blit_shadow_hash_change_count,
               (unsigned int)(blit_shadow_hash_change_hz_x100 / 100U),
               (unsigned int)(blit_shadow_hash_change_hz_x100 % 100U));
    PsLog_Printf("[BLIT_WINDOW] unsafe=%u timeout=%u bank=%u rom=%u writer=%u descriptor=%u submit=%u consecutive=%u\r\n",
               faults[0], faults[1], faults[2], faults[3], faults[4], faults[5], faults[6],
               peak_fail);
    if (last.peak > 16666U || (game && !PsGbaPerf_WithinLimit(missing, target))) {
        for (unsigned i=0; i<nburst; i++)
            PsLog_Printf("[MISS] ms=%u total=%u pc=%08x dma=%08x mem=%08x addr=%08x meta=%08x\r\n",
                       burst[i].ms,burst[i].miss,burst[i].pc,burst[i].dma,burst[i].mem,burst[i].addr,burst[i].meta);
    }

    PsLog_Printf("\r\n[FPS_RESULT] valid=1 game=%u elapsed_ms=%u capture_seq_fps=%u.%02u ps_frame_submit_fps=%u.%02u evip_input_sof_fps=%u.%02u "
               "miss_start=%u miss_end=%u cycles_missing_delta=%u target_cycles_delta=%u cycles_missing_ppm=%u budget_ok=%u "
               "peak_miss=%u cap_gap_ms=%u submit_gap_ms=%u faults=%u ahead=%u dma_errors=%u consecutive=%u\r\n",
               game, elapsed_ms, cap_fps_x100/100U, cap_fps_x100%100U,
               blit_fps_x100/100U, blit_fps_x100%100U, evip_input_sof_fps_x100/100U, evip_input_sof_fps_x100%100U,
               start_miss, end_miss, missing, target, target ? (u32)((u64)missing*1000000ULL/target) : 0U,
               (unsigned)PsGbaPerf_WithinLimit(missing, target), last.peak,
               PsAppTime_TicksToMsFloor(cap_gap), PsAppTime_TicksToMsFloor(submit_gap),
               faults[1]+faults[5]+faults[6]+dma_errors, last.ahead, dma_errors, peak_fail);
    return;
invalid:
    app->video->perf_monitor = 0U;
    PS_CMD_ERROR(PS_CMD_FAILED, "\r\n[FPS_RESULT] valid=0 reason=runtime_changed\r\n");
    return;
timeout:
    PS_CMD_ERROR(PS_CMD_FAILED, "\r\n[FPS_RESULT] valid=0 reason=snapshot_timeout\r\n");
}

#define CACHEPROF_BITMAP_WORDS 256U  /* 256*32 = 8192 bits */

static void PsAppConsole_RunCacheProf(PsAppConsoleContext *ctx, u32 duration_ms) {
    PsAppRuntimeContext *app;
    u32 bitmap[CACHEPROF_BITMAP_WORDS];
    u32 rom_samples   = 0U;
    u32 other_samples = 0U;
    u32 unique_sets   = 0U;
    XTime tick_start;
    XTime tick_end;
    u64 elapsed_us;

    if ((ctx == NULL) || (ctx->runtime == NULL)) return;
    app = ctx->runtime;
    if ((duration_ms == 0U) || (duration_ms > 30000U)) duration_ms = 5000U;

    for (u32 i = 0U; i < CACHEPROF_BITMAP_WORDS; i++) bitmap[i] = 0U;

    PsLog_Printf("[CACHEPROF] sampling %ums (free-running read loop)\r\n",
               (unsigned)duration_ms);

    XTime_GetTime(&tick_start);
    tick_end = tick_start;

    do {
        u32 pc = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_PC);
        if ((pc >= 0x08000000U) && (pc < 0x0A000000U)) {
            u32 set = ((pc >> 2U) >> 1U) & 0x1FFFU;
            bitmap[set >> 5U] |= (1U << (set & 31U));
            rom_samples++;
        } else {
            other_samples++;
        }
        XTime_GetTime(&tick_end);
        elapsed_us = ((tick_end - tick_start) * 1000000ULL) / (u64)(COUNTS_PER_SECOND);
    } while (elapsed_us < (u64)duration_ms * 1000ULL);

    for (u32 i = 0U; i < CACHEPROF_BITMAP_WORDS; i++) {
        u32 w = bitmap[i];
        while (w != 0U) { w &= (w - 1U); unique_sets++; }
    }

    const unsigned permille = (unique_sets * 1000U + 4096U) / 8192U;
    PsLog_Printf("[CACHEPROF] elapsed=%llu us rom_samples=%u other=%u sets=%u/8192 coverage=%u.%u%%\r\n",
               elapsed_us, (unsigned)rom_samples, (unsigned)other_samples,
               (unsigned)unique_sets, permille / 10U, permille % 10U);
}
#undef CACHEPROF_BITMAP_WORDS

static void PsAppConsole_RunCpuSetProbe(PsAppConsoleContext *ctx, u32 samples, u32 interval_ms) {
    PsAppRuntimeContext *app;
    u32 idx;
    u32 first_count = 0U;
    u32 last_count = 0U;
    u32 sw_window_hits = 0U;
    u32 hw_window_hits = 0U;

    if ((ctx == NULL) || (ctx->runtime == NULL)) {
        return;
    }
    app = ctx->runtime;

    if (samples == 0U) {
        samples = 12U;
    }
    if (samples > PS_APP_TRACE_MAX_SAMPLES) {
        samples = PS_APP_TRACE_MAX_SAMPLES;
    }
    if (interval_ms > 5000U) {
        interval_ms = 5000U;
    }

    PsLog_Printf("[CPUSET] begin samples=%u interval_ms=%u range=0x%08x..0x%08x\r\n",
               (unsigned int)samples,
               (unsigned int)interval_ms,
               (unsigned int)PS_APP_CPUSET_PC_START,
               (unsigned int)PS_APP_CPUSET_PC_END);

    for (idx = 0U; idx < samples; ++idx) {
        u32 pc = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_PC);
        u32 r0 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_R0);
        u32 r1 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_R1);
        u32 r2 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_R2);
        u32 r4 = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_R4);
        u32 cs = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_CPUSET);
        u32 count = cs & 0xFFFFU;
        u32 seen = (cs >> 16) & 0x1U;
        u32 in_window = (cs >> 17) & 0x1U;
        u32 sw_in_window = ((pc >= PS_APP_CPUSET_PC_START) && (pc <= PS_APP_CPUSET_PC_END)) ? 1U : 0U;

        if (idx == 0U) {
            first_count = count;
        }
        last_count = count;
        if (sw_in_window != 0U) {
            sw_window_hits++;
        }
        if (in_window != 0U) {
            hw_window_hits++;
        }

        PsLog_Printf("[CPUSET] i=%u pc=0x%08x sw_win=%u hw_win=%u seen=%u cnt=%u r0=0x%08x r1=0x%08x r2=0x%08x r4=0x%08x\r\n",
                   (unsigned int)idx,
                   (unsigned int)pc,
                   (unsigned int)sw_in_window,
                   (unsigned int)in_window,
                   (unsigned int)seen,
                   (unsigned int)count,
                   (unsigned int)r0,
                   (unsigned int)r1,
                   (unsigned int)r2,
                   (unsigned int)r4);

        if ((idx + 1U) < samples) {
            vTaskDelay(PsAppTime_MsToTicksCeil(interval_ms));
        }
    }

    PsLog_Printf("[CPUSET] summary cnt_first=%u cnt_last=%u delta=%u sw_hits=%u hw_hits=%u\r\n",
               (unsigned int)first_count,
               (unsigned int)last_count,
               (unsigned int)((last_count - first_count) & 0xFFFFU),
               (unsigned int)sw_window_hits,
               (unsigned int)hw_window_hits);
}

static void PsAppConsole_RunDdrAtomProbe(PsAppConsoleContext *ctx, u32 samples, u32 interval_ms) {
    PsAppRuntimeContext *app;
    u32 idx;
    u32 last_stat = 0U;

    if ((ctx == NULL) || (ctx->runtime == NULL)) {
        return;
    }
    app = ctx->runtime;

    if (samples == 0U) {
        samples = 12U;
    }
    if (samples > PS_APP_TRACE_MAX_SAMPLES) {
        samples = PS_APP_TRACE_MAX_SAMPLES;
    }
    if (interval_ms > 5000U) {
        interval_ms = 5000U;
    }

    PsLog_Printf("[DDRATOM] begin samples=%u interval_ms=%u\r\n",
               (unsigned int)samples,
               (unsigned int)interval_ms);
    PsLog_Printf("[DDRATOM] stat bits: b0=last_drift0 b1=last_drift1 b2=last_any b3=pending cnt_cmp/cnt_d0/cnt_d1 in [15:8]/[23:16]/[31:24]\r\n");

    for (idx = 0U; idx < samples; ++idx) {
        u32 w0 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_WORD0);
        u32 w1 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_WORD1);
        u32 n0 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_NEXT0);
        u32 n1 = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_NEXT1);
        u32 st = PsGbaRegs_Read(app->regs, GBA_REG_DDR_ATOM_STAT);
        u32 sw_d0 = (w0 != n0) ? 1U : 0U;
        u32 sw_d1 = (w1 != n1) ? 1U : 0U;

        last_stat = st;
        PsLog_Printf("[DDRATOM] i=%u w0=0x%08x w1=0x%08x n0=0x%08x n1=0x%08x st=0x%08x sw_d0=%u sw_d1=%u\r\n",
                   (unsigned int)idx,
                   (unsigned int)w0,
                   (unsigned int)w1,
                   (unsigned int)n0,
                   (unsigned int)n1,
                   (unsigned int)st,
                   (unsigned int)sw_d0,
                   (unsigned int)sw_d1);

        if ((idx + 1U) < samples) {
            vTaskDelay(PsAppTime_MsToTicksCeil(interval_ms));
        }
    }

    PsLog_Printf("[DDRATOM] summary last_stat=0x%08x cmp=%u drift0=%u drift1=%u last(b0,b1,b2,b3)=(%u,%u,%u,%u)\r\n",
               (unsigned int)last_stat,
               (unsigned int)((last_stat >> 8) & 0xFFU),
               (unsigned int)((last_stat >> 16) & 0xFFU),
               (unsigned int)((last_stat >> 24) & 0xFFU),
               (unsigned int)(last_stat & 0x1U),
               (unsigned int)((last_stat >> 1) & 0x1U),
               (unsigned int)((last_stat >> 2) & 0x1U),
               (unsigned int)((last_stat >> 3) & 0x1U));
}

#define PCTRACE_MAX 4096U

static void PsAppConsole_RunPcTrace(PsAppConsoleContext *ctx, u32 samples) {
    PsAppRuntimeContext *app;
    static u32 pc_buf[PCTRACE_MAX];
    static u8  st_buf[PCTRACE_MAX];
    static u32 r0_buf[PCTRACE_MAX];
    static u32 r2_buf[PCTRACE_MAX];
    u32 i;

    if ((ctx == NULL) || (ctx->runtime == NULL)) return;
    app = ctx->runtime;
    if ((samples == 0U) || (samples > PCTRACE_MAX)) samples = 1024U;

    PsLog_Printf("[PCTRACE] capturing %u samples (pc+r0+r2)...\r\n", (unsigned)samples);

    for (i = 0U; i < samples; i++) {
        u32 mem = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_MEM);
        pc_buf[i] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_PC);
        st_buf[i] = (u8)(mem & 0xFFU);
        r0_buf[i] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_R0);
        r2_buf[i] = PsGbaRegs_Read(app->regs, GBA_REG_DEBUG_CPU_R2);
    }

    for (i = 0U; i < samples; i++) {
        u32 pc = pc_buf[i];
        const char *region;
        u8 st = st_buf[i];
        u32 r0 = r0_buf[i];
        u32 r2 = r2_buf[i];

        if (pc < 0x00004000U)      region = "BIOS";
        else if (pc >= 0x03000000U && pc <= 0x03007FFFU) region = "IWRAM";
        else if (pc >= 0x08000000U && pc <= 0x0DFFFFFFU) region = "ROM";
        else if (pc == 0U)         region = "NULL";
        else                       region = "OTHER";

        PsLog_Printf("%5u: 0x%08X %-5s st=0x%02X r0=0x%08X r2=0x%08X\r\n",
                   (unsigned)i, (unsigned)pc, region, (unsigned)st,
                   (unsigned)r0, (unsigned)r2);
    }
    PsLog_Printf("[PCTRACE] done %u samples\r\n", (unsigned)samples);
}
#undef PCTRACE_MAX

void PsAppConsole_PrintDiagnosticHelp(void) {
    PsLog_Printf("  status\r\n");
    PsLog_Printf("  diag\r\n");
    PsLog_Printf("  probe\r\n");
    PsLog_Printf("  chain\r\n");
    PsLog_Printf("  audit\r\n");
    PsLog_Printf("  fbscan\r\n");
    PsLog_Printf("  log input on|off\r\n");
    PsLog_Printf("  log fbscan on|off\r\n");
    PsLog_Printf("  log ddr on|off [interval_ticks]\r\n");
    PsLog_Printf("  log status\r\n");
    PsLog_Printf("  guard status|on|off|clear\r\n");
    PsLog_Printf("  ddrlog once\r\n");
    PsLog_Printf("  pixcap summary [buf]\r\n");
    PsLog_Printf("  pixcap row <y> [buf]\r\n");
    PsLog_Printf("  pixcap cmp <x> <y> [buf] [frame]\r\n");
    PsLog_Printf("  trace [samples] [interval_ms]\r\n");
    PsLog_Printf("  hangsnap [samples] [interval_ms]\r\n");
    PsLog_Printf("  cpusetprobe [samples] [interval_ms]\r\n");
    PsLog_Printf("  ddratomprobe [samples] [interval_ms]\r\n");
    PsLog_Printf("  vramonce\r\n");
    PsLog_Printf("  vramprobe [samples] [interval_ms]\r\n");
    PsLog_Printf("  vramdiag [samples] [interval_ms]\r\n");
    PsLog_Printf("  fps [seconds] [sample_ms]\r\n");
    PsLog_Printf("  power [seconds 1-600] [input_mV 4500-5500]\r\n");
    PsLog_Printf("  cacheprof [duration_ms]\r\n");
    PsLog_Printf("  pctrace [samples]\r\n");
}

u8 PsAppConsole_HandleDiagnosticCommands(PsAppConsoleContext *ctx, const char *cmd) {
    PsAppRuntimeContext *app;
    PsAppVideoContext *video;
    PsAppDiagContext *diag;
    char *arg1;
    char *arg2;
    char *arg3;
    char *arg4;
    char *arg5;
    u32 value;
    XStatus commit_status;

    if ((ctx == NULL) || (ctx->runtime == NULL) || (cmd == NULL)) {
        return 0U;
    }

    app = ctx->runtime;
    video = ctx->video;
    diag = ctx->diag;

    if (strcmp(cmd, "power") == 0) {
        PsAppConsole_RunPowerMeasurement();
        return 1U;
    }

    if (strcmp(cmd, "status") == 0) {
        PsAppDiag_PrintStatus(diag);
        return 1U;
    }
    if (strcmp(cmd, "diag") == 0) {
        PsAppDiag_PrintDiag(diag);
        return 1U;
    }
    if (strcmp(cmd, "probe") == 0) {
        PsAppDiag_PrintProbe(diag);
        return 1U;
    }
    if (strcmp(cmd, "chain") == 0) {
        PsAppDiag_PrintChainSnapshot(diag, "cmd");
        return 1U;
    }
    if (strcmp(cmd, "audit") == 0) {
        PsAppDiag_PrintConfigReadback(diag, "cmd");
        PsAppDiag_PrintDiag(diag);
        PsAppDiag_PrintChainSnapshot(diag, "cmd");
        PsAppDiag_PrintProbe(diag);
        return 1U;
    }
    if (strcmp(cmd, "fbscan") == 0) {
        PsAppDiag_ScanFramebufferForAnomaly(diag, "cmd", 1U);
        return 1U;
    }
    if (strcmp(cmd, "guard") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 == NULL) || (strcmp(arg1, "status") == 0)) {
            PsLog_Printf("[CMD] guard enable=%u active=%u cooldown=%u hold=%u recoveries=%u streak=%u last_bad_pc=0x%08x last_bad_mem=0x%08x last_bad_dma=0x%08x last_bad_status1=0x%08x\r\n",
                       (unsigned int)(app->diag->pc_guard_enable != 0U),
                       (unsigned int)(app->diag->pc_guard_recovery_active != 0U),
                       (unsigned int)app->diag->pc_guard_cooldown_ticks,
                       (unsigned int)app->diag->pc_guard_reset_hold_ticks,
                       (unsigned int)app->diag->pc_guard_recovery_count,
                       (unsigned int)app->diag->pc_guard_invalid_streak,
                       (unsigned int)app->diag->pc_guard_last_bad_pc,
                       (unsigned int)app->diag->pc_guard_last_bad_mem,
                       (unsigned int)app->diag->pc_guard_last_bad_dma,
                       (unsigned int)app->diag->pc_guard_last_bad_status1);
            return 1U;
        }

        if ((strcmp(arg1, "on") == 0) || (strcmp(arg1, "off") == 0)) {
            app->diag->pc_guard_enable = (u8)((strcmp(arg1, "on") == 0) ? 1U : 0U);
            if (app->diag->pc_guard_enable == 0U) {
                if (app->diag->pc_guard_recovery_active != 0U) {
                    PsGbaRegs_SetSwReset(app->regs, 0U);
                    app->config->ctrl |= (GBA_CTRL_CORE_ON | PS_APP_GBA_CTRL_BOOT_REQUIRED);
                    app->config->ctrl &= ~GBA_CTRL_ROM_LOADING;
                    commit_status = PsAppRuntime_ApplyShadowConfig(app);
                    if (commit_status != XST_SUCCESS) {
                        PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] guard config commit failed status=%d\r\n", commit_status);
                    }
                }
                if ((app->diag->pc_guard_audio_restore_pending != 0U) &&
                    (app->audio->guard_hold != 0U)) {
                    (void)PsAppRuntime_SetAudioGuard(app, 0U);
                }
                app->diag->pc_guard_recovery_active = 0U;
                app->diag->pc_guard_audio_restore_pending = 0U;
                app->diag->pc_guard_invalid_streak = 0U;
                app->diag->pc_guard_cooldown_ticks = 0U;
                app->diag->pc_guard_reset_hold_ticks = 0U;
            }
            PsLog_Printf("[CMD] guard=%s\r\n",
                       (app->diag->pc_guard_enable != 0U) ? "on" : "off");
            return 1U;
        }

        if (strcmp(arg1, "clear") == 0) {
            if (app->diag->pc_guard_recovery_active != 0U) {
                PsGbaRegs_SetSwReset(app->regs, 0U);
                app->config->ctrl |= (GBA_CTRL_CORE_ON | PS_APP_GBA_CTRL_BOOT_REQUIRED);
                app->config->ctrl &= ~GBA_CTRL_ROM_LOADING;
                commit_status = PsAppRuntime_ApplyShadowConfig(app);
                if (commit_status != XST_SUCCESS) {
                    PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] guard config commit failed status=%d\r\n", commit_status);
                }
            }
            if ((app->diag->pc_guard_audio_restore_pending != 0U) &&
                (app->audio->guard_hold != 0U)) {
                (void)PsAppRuntime_SetAudioGuard(app, 0U);
            }
            app->diag->pc_guard_recovery_active = 0U;
            app->diag->pc_guard_audio_restore_pending = 0U;
            app->diag->pc_guard_invalid_streak = 0U;
            app->diag->pc_guard_cooldown_ticks = 0U;
            app->diag->pc_guard_reset_hold_ticks = 0U;
            app->diag->pc_guard_last_bad_pc = 0U;
            app->diag->pc_guard_last_bad_status1 = 0U;
            app->diag->pc_guard_last_bad_mem = 0U;
            app->diag->pc_guard_last_bad_dma = 0U;
            app->diag->pc_guard_last_trigger_tick = 0U;
            PsLog_Printf("[CMD] guard counters cleared\r\n");
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: guard status|on|off|clear\r\n");
        return 1U;
    }

    if (strcmp(cmd, "log") == 0) {
        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");

        if (arg1 && !strcmp(arg1, "level")) {
            arg3 = strtok(NULL, " \t");
            const char *module = arg3 ? arg2 : "all";
            const char *level = arg3 ? arg3 : arg2;
            if (!level || strtok(NULL, " \t") || !PsLog_SetLevel(module, level)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: log level [module] <level>\r\n");
            } else {
                PsLog_Printf("[LOG] module=%s level=%s\r\n", module, level);
            }
            return 1U;
        }
        if (arg1 && !strcmp(arg1, "clear") && !arg2) {
            PsLog_Clear();
            PsLog_Printf("[LOG] counters cleared\r\n");
            return 1U;
        }
        if (arg1 && !strcmp(arg1, "stats") && !arg2) {
            PsLog_Status();
            PsConsole_RxStats();
            return 1U;
        }
        if ((arg1 == NULL) || (strcmp(arg1, "status") == 0)) {
            PsLog_Status();
            PsConsole_RxStats();
            PsLog_Printf("[CMD] log input=%s fbscan=%s ddr=%s interval_ticks=%u\r\n",
                       (app->diag->log_input_delta_enable != 0U) ? "on" : "off",
                       (app->diag->log_fbscan_auto_enable != 0U) ? "on" : "off",
                       (app->diag->log_ddr_enable != 0U) ? "on" : "off",
                       (unsigned int)app->diag->ddrlog_interval_ticks);
            return 1U;
        }

        if (strcmp(arg1, "input") == 0) {
            if (PsAppConsole_ParseOnOff(arg2, &value) != 0) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: log input on|off\r\n");
                return 1U;
            }
            app->diag->log_input_delta_enable = (u8)(value & 0x1U);
            PsLog_Printf("[CMD] log input=%s\r\n",
                       (app->diag->log_input_delta_enable != 0U) ? "on" : "off");
            return 1U;
        }

        if (strcmp(arg1, "fbscan") == 0) {
            if (PsAppConsole_ParseOnOff(arg2, &value) != 0) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: log fbscan on|off\r\n");
                return 1U;
            }
            app->diag->log_fbscan_auto_enable = (u8)(value & 0x1U);
            if (app->diag->log_fbscan_auto_enable == 0U) {
                app->diag->fbscan_tick = 0U;
            }
            PsLog_Printf("[CMD] log fbscan=%s\r\n",
                       (app->diag->log_fbscan_auto_enable != 0U) ? "on" : "off");
            return 1U;
        }

        if (strcmp(arg1, "ddr") == 0) {
            u32 interval_ticks;
            arg3 = strtok(NULL, " \t");
            if (PsAppConsole_ParseOnOff(arg2, &value) != 0) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: log ddr on|off [interval_ticks]\r\n");
                return 1U;
            }

            interval_ticks = app->diag->ddrlog_interval_ticks;
            if (arg3 != NULL) {
                if ((PsAppConsole_ParseU32Value(arg3, &interval_ticks) != 0) ||
                    (interval_ticks < PS_APP_DDRLOG_MIN_INTERVAL_TICKS) ||
                    (interval_ticks > PS_APP_DDRLOG_MAX_INTERVAL_TICKS)) {
                    PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: interval_ticks=%u..%u\r\n",
                               (unsigned int)PS_APP_DDRLOG_MIN_INTERVAL_TICKS,
                               (unsigned int)PS_APP_DDRLOG_MAX_INTERVAL_TICKS);
                    return 1U;
                }
            }
            if (interval_ticks < PS_APP_DDRLOG_MIN_INTERVAL_TICKS) {
                interval_ticks = PS_APP_DDRLOG_DEFAULT_INTERVAL_TICKS;
            }

            app->diag->log_ddr_enable = (u8)(value & 0x1U);
            app->diag->ddrlog_interval_ticks = interval_ticks;
            app->diag->ddrlog_tick = 0U;
            app->diag->ddrlog_last_status1 = 0U;
            app->diag->ddrlog_last_pc = 0U;
            app->diag->ddrlog_last_mem = 0U;
            app->diag->ddrlog_last_dma = 0U;
            app->diag->ddrlog_last_err = 0U;
            app->diag->ddrlog_last_counts0 = 0U;
            app->diag->ddrlog_last_counts1 = 0U;
            app->diag->ddrlog_same_sample_count = 0U;
            PsLog_Printf("[CMD] log ddr=%s interval_ticks=%u\r\n",
                       (app->diag->log_ddr_enable != 0U) ? "on" : "off",
                       (unsigned int)app->diag->ddrlog_interval_ticks);
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: log input on|off | log fbscan on|off | log ddr on|off [interval_ticks] | log status\r\n");
        return 1U;
    }

    if (strcmp(cmd, "ddrlog") == 0) {
        arg1 = strtok(NULL, " \t");
        if ((arg1 == NULL) || (strcmp(arg1, "once") == 0)) {
            PsAppDiag_PrintDdrLogSnapshot(diag, "cmd");
            return 1U;
        }
        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: ddrlog once\r\n");
        return 1U;
    }

    if (strcmp(cmd, "pixcap") == 0) {
        u32 buf_idx;
        u32 frame_idx;

        arg1 = strtok(NULL, " \t");
        if (arg1 == NULL) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap summary [buf] | row <y> [buf] | cmp <x> <y> [buf] [frame]\r\n");
            return 1U;
        }

        if (strcmp(arg1, "summary") == 0) {
            arg2 = strtok(NULL, " \t");
            buf_idx = PsAppVideo_DefaultCaptureBuffer(video);
            if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &buf_idx) != 0)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap summary [buf]\r\n");
                return 1U;
            }
            PsAppDiag_PrintPixcapSummary(diag, buf_idx & 0x1U);
            return 1U;
        }

        if (strcmp(arg1, "row") == 0) {
            arg2 = strtok(NULL, " \t");
            arg3 = strtok(NULL, " \t");
            if ((arg2 == NULL) || (PsAppConsole_ParseU32Value(arg2, &value) != 0) ||
                (value >= PS_APP_GBA_FRAME_HEIGHT)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap row <y> [buf]\r\n");
                return 1U;
            }
            buf_idx = PsAppVideo_DefaultCaptureBuffer(video);
            if ((arg3 != NULL) && (PsAppConsole_ParseU32Value(arg3, &buf_idx) != 0)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap row <y> [buf]\r\n");
                return 1U;
            }
            PsAppDiag_PrintPixcapRow(diag, buf_idx & 0x1U, value);
            return 1U;
        }

        if (strcmp(arg1, "cmp") == 0) {
            u32 x;
            u32 y;

            arg2 = strtok(NULL, " \t");
            arg3 = strtok(NULL, " \t");
            arg4 = strtok(NULL, " \t");
            arg5 = strtok(NULL, " \t");
            if ((arg2 == NULL) || (arg3 == NULL) ||
                (PsAppConsole_ParseU32Value(arg2, &x) != 0) ||
                (PsAppConsole_ParseU32Value(arg3, &y) != 0) ||
                (x >= PS_APP_GBA_FRAME_WIDTH) || (y >= PS_APP_GBA_FRAME_HEIGHT)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap cmp <x> <y> [buf] [frame]\r\n");
                return 1U;
            }
            buf_idx = PsAppVideo_DefaultCaptureBuffer(video);
            if ((arg4 != NULL) && (PsAppConsole_ParseU32Value(arg4, &buf_idx) != 0)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap cmp <x> <y> [buf] [frame]\r\n");
                return 1U;
            }
            frame_idx = PsAppVideo_DefaultFrameIndex(video);
            if ((arg5 != NULL) && (PsAppConsole_ParseU32Value(arg5, &frame_idx) != 0)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap cmp <x> <y> [buf] [frame]\r\n");
                return 1U;
            }
            if ((app->vdma->is_ready == 0U) || (frame_idx >= app->vdma->frame_count)) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] pixcap cmp: invalid frame idx\r\n");
                return 1U;
            }
            PsAppDiag_PrintPixcapCompare(diag, buf_idx & 0x1U, frame_idx, x, y);
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pixcap summary [buf] | row <y> [buf] | cmp <x> <y> [buf] [frame]\r\n");
        return 1U;
    }

    if (strcmp(cmd, "trace") == 0) {
        u32 samples = PS_APP_TRACE_DEFAULT_SAMPLES;
        u32 interval_ms = PS_APP_TRACE_DEFAULT_INTERVAL_MS;

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: trace [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &interval_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: trace [samples] [interval_ms]\r\n");
            return 1U;
        }
        PsAppDiag_PrintTrace(diag, samples, interval_ms);
        return 1U;
    }

    if (strcmp(cmd, "hangsnap") == 0) {
        u32 samples = 8U;
        u32 interval_ms = 20U;

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: hangsnap [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &interval_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: hangsnap [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((samples == 0U) || (samples > PS_APP_TRACE_MAX_SAMPLES) ||
            (interval_ms > 5000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: samples=1..%u interval_ms=0..5000\r\n",
                       (unsigned int)PS_APP_TRACE_MAX_SAMPLES);
            return 1U;
        }

        PsAppDiag_PrintHangSnapshot(diag, samples, interval_ms);
        return 1U;
    }

    if (strcmp(cmd, "cpusetprobe") == 0) {
        u32 samples = 12U;
        u32 interval_ms = 20U;

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: cpusetprobe [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &interval_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: cpusetprobe [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((samples == 0U) || (samples > PS_APP_TRACE_MAX_SAMPLES) || (interval_ms > 5000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: samples=1..%u interval_ms=0..5000\r\n",
                       (unsigned int)PS_APP_TRACE_MAX_SAMPLES);
            return 1U;
        }

        PsAppConsole_RunCpuSetProbe(ctx, samples, interval_ms);
        return 1U;
    }

    if (strcmp(cmd, "ddratomprobe") == 0) {
        u32 samples = 12U;
        u32 interval_ms = 20U;

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: ddratomprobe [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &interval_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: ddratomprobe [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((samples == 0U) || (samples > PS_APP_TRACE_MAX_SAMPLES) || (interval_ms > 5000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: samples=1..%u interval_ms=0..5000\r\n",
                       (unsigned int)PS_APP_TRACE_MAX_SAMPLES);
            return 1U;
        }

        PsAppConsole_RunDdrAtomProbe(ctx, samples, interval_ms);
        return 1U;
    }

    if (strcmp(cmd, "vramonce") == 0) {
        PsAppConsole_RunVramProbe(ctx, 1U, 0U, 0U);
        return 1U;
    }

    if (strcmp(cmd, "vramprobe") == 0) {
        u32 samples = 16U;
        u32 interval_ms = 20U;

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: vramprobe [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &interval_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: vramprobe [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((samples == 0U) || (samples > PS_APP_TRACE_MAX_SAMPLES) || (interval_ms > 5000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: samples=1..%u interval_ms=0..5000\r\n",
                       (unsigned int)PS_APP_TRACE_MAX_SAMPLES);
            return 1U;
        }

        PsAppConsole_RunVramProbe(ctx, samples, interval_ms, 0U);
        return 1U;
    }

    if (strcmp(cmd, "vramdiag") == 0) {
        u32 samples = 8U;
        u32 interval_ms = 20U;

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: vramdiag [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &interval_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: vramdiag [samples] [interval_ms]\r\n");
            return 1U;
        }
        if ((samples == 0U) || (samples > PS_APP_TRACE_MAX_SAMPLES) || (interval_ms > 5000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: samples=1..%u interval_ms=0..5000\r\n",
                       (unsigned int)PS_APP_TRACE_MAX_SAMPLES);
            return 1U;
        }

        PsAppConsole_RunVramProbe(ctx, samples, interval_ms, 1U);
        return 1U;
    }

    if (strcmp(cmd, "fps") == 0) {
        u32 seconds = 5U;
        u32 sample_ms = PsAppTime_TicksToMsFloor((TickType_t)1U);

        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (strcmp(arg1, "test") == 0)) {
            arg1 = arg2;
            arg2 = strtok(NULL, " \t");
        }

        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &seconds) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: fps [seconds] [sample_ms]\r\n");
            return 1U;
        }
        if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &sample_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: fps [seconds] [sample_ms]\r\n");
            return 1U;
        }
        if ((seconds == 0U) || (seconds > 120U) || (sample_ms == 0U) || (sample_ms > 5000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: seconds=1..120 sample_ms=1..5000\r\n");
            return 1U;
        }

        PsAppConsole_RunFpsTest(ctx, seconds * 1000U, sample_ms);
        return 1U;
    }

    if (strcmp(cmd, "cacheprof") == 0) {
        u32 duration_ms = 5000U;
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &duration_ms) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: cacheprof [duration_ms]\r\n");
            return 1U;
        }
        if ((duration_ms == 0U) || (duration_ms > 30000U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: duration_ms=1..30000\r\n");
            return 1U;
        }
        PsAppConsole_RunCacheProf(ctx, duration_ms);
        return 1U;
    }

    if (strcmp(cmd, "pctrace") == 0) {
        u32 samples = 1024U;
        arg1 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (PsAppConsole_ParseU32Value(arg1, &samples) != 0)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: pctrace [samples]\r\n");
            return 1U;
        }
        if ((samples == 0U) || (samples > 4096U)) {
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] range: samples=1..4096\r\n");
            return 1U;
        }
        PsAppConsole_RunPcTrace(ctx, samples);
        return 1U;
    }

    return 0U;
}
