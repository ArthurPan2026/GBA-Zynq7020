// SPDX-License-Identifier: Apache-2.0
#include "Audio/Inc/ps_audio_codec.h"
#include "Audio/Lib/ea.h"
#include "Audio/Lib/ea_zynq.h"
#include "xparameters.h"
#include "ps_log.h"

#if XPAR_EMBEDDED_AUDIO_IP_0_BASEADDR != 0x43020000U
#error "Rebuild the Vitis platform from the audio-enabled GBA design"
#endif
static const AudioIP ip = {XPAR_EMBEDDED_AUDIO_IP_0_BASEADDR};

void PsAudioCodec_PrintStats(void) {
    AudioStats snap;
    if (ea_snapshot(ip, &snap)) {
        PsLog_Printf("[AUDIO_IP] valid=0\r\n");
        return;
    }
    PsLog_Printf("[AUDIO_IP] valid=1 epoch=%u status=%u flags=%u fill=%u",
        (unsigned)snap.epoch, (unsigned)ea_read(ip,EA_STATUS),
        (unsigned)ea_read(ip,EA_IRQ_STATUS), (unsigned)ea_read(ip,EA_TX_FILL));
    PsLog_Printf(" frames_lo=%u played_lo=%u underrun_lo=%u monitor_drop_lo=%u max_gap_lo=%u\r\n",
        (unsigned)snap.value[0], (unsigned)snap.value[1], (unsigned)snap.value[3],
        (unsigned)snap.value[5], (unsigned)snap.value[9]);
    AudioMeter m;
    PsLog_Printf("[AUDIO_GUARD] build=%u control=%u guard=%u ceiling=%u\r\n",
        (unsigned)ea_read(ip,EA_BUILD), (unsigned)ea_read(ip,EA_CONTROL),
        (unsigned)ea_read(ip,EA_GUARD), (unsigned)ea_read(ip,EA_CEILING));
    if (!ea_meter_read(ip,&m)) {
        PsLog_Printf("[AUDIO_METER] block=%u peak_l=%u peak_r=%u ms_l=%u ms_r=%u rails=%u\r\n",
            (unsigned)m.block, (unsigned)m.peak_l, (unsigned)m.peak_r,
            (unsigned)m.ms_l, (unsigned)m.ms_r, (unsigned)m.rail_frames);
    }
}

XStatus PsAudioCodec_Init(PsAudioCodec *ctx, u32 i2c_base_addr, u16 slave_addr, u32 scl_hz) {
    XIicPs_Config *cfg;
    XStatus status;

    if (ctx == 0) {
        return XST_FAILURE;
    }

    cfg = XIicPs_LookupConfig(i2c_base_addr);
    if (cfg == 0) {
        return XST_FAILURE;
    }

    status = XIicPs_CfgInitialize(&ctx->i2c, cfg, cfg->BaseAddress);
    if (status != XST_SUCCESS) {
        return status;
    }

    if (scl_hz == 0U) {
        scl_hz = 100000U;
    }

    status = XIicPs_SetSClk(&ctx->i2c, scl_hz);
    if (status != XST_SUCCESS) {
        return status;
    }

    ctx->slave_addr = slave_addr;
    ctx->is_ready = 1U;
    ctx->is_muted = 1U;
    ctx->hp_volume = 0x79U;
    ctx->bits_per_sample = 24U;
    ctx->sample_rate_hz = 48000U;

    return XST_SUCCESS;
}

XStatus PsAudioCodec_ResolveSampleRateReg(u32 hz, u16 *value) {
    return hz == 48000U && !ssm_rate(hz,value) ? XST_SUCCESS : XST_FAILURE;
}
XStatus PsAudioCodec_ResolveWordLengthBits(u16 bits, u16 *value) {
    return bits == 24U && !ssm_word(bits,value) ? XST_SUCCESS : XST_FAILURE;
}
XStatus PsAudioCodec_ProgramPlayback(PsAudioCodec *ctx, u32 hz, u16 bits) {
    if (!ctx || !ctx->is_ready || hz != 48000U || bits != 24U)
        return XST_INVALID_PARAM;
    if (ea_read(ip,EA_ID)!=0x45414950U || ea_read(ip,EA_ABI)!=0x10000U ||
        ea_read(ip,EA_BUILD)!=0x10000U || (ea_read(ip,EA_CAPS)&5U)!=5U ||
        ea_read(ip,EA_RATE)!=hz || ea_read(ip,EA_FORMAT)!=((32U<<8)|bits) ||
        ea_read(ip,EA_DEPTH)!=32U)
        return XST_FAILURE;
    if (!(ea_read(ip,EA_CONTROL)&EA_TX)) {
        if (ea_start_safe(ip,hz,bits,EA_MINUS_4_DB,0)) return XST_FAILURE;
    } else {
        // Reprogramming the SSM2603 must not reset the HDMI monitor.
        // Recover only through explicit reconfiguration after a hard inhibit.
        if (!(ea_read(ip,EA_CONTROL)&EA_SAFE))
            ea_write(ip,EA_CONTROL,EA_TX|EA_SAFE|EA_MUTE);
        ctx->is_muted=0U;
        if (PsAudioCodec_SetMute(ctx,1U)!=XST_SUCCESS) return XST_FAILURE;
        ea_write(ip,EA_CEILING,EA_MINUS_4_DB);
        ea_write(ip,EA_GAIN,EA_UNITY);
    }
    ctx->swapped=0U;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (ssm_init(&bus,hz,bits,0)) return XST_FAILURE;
    ctx->sample_rate_hz=hz;
    ctx->bits_per_sample=bits;
    ctx->is_muted=1U;
    ctx->hp_volume=0x60U;
    return XST_SUCCESS;
}
XStatus PsAudioCodec_SetMute(PsAudioCodec *ctx,u8 mute) {
    if (!ctx || !ctx->is_ready) return XST_FAILURE;
    if (ctx->is_muted==!!mute) return XST_SUCCESS;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (mute) {
        int failed=ea_soft_mute(ip,1);
        // At most 512 frames plus serializer latency. Bound a stopped clock.
        for (unsigned i=0; !failed && i<200U && !ea_quiet(ip); ++i)
            usleep(100);
        if (failed || !ea_quiet(ip)) {
            // Force the output inhibit without stopping monitor consumption.
            ea_write(ip,EA_CONTROL,EA_TX|EA_MUTE);
            failed=1;
        }
        ctx->is_muted=1U;
        if (ssm_mute(&bus,1) || failed) return XST_FAILURE;
    } else {
        if (!(ea_read(ip,EA_STATUS)&1U) || ea_read(ip,EA_CEILING)!=EA_MINUS_4_DB ||
            (ea_read(ip,EA_CONTROL)&(EA_SAFE|EA_TX))!=(EA_SAFE|EA_TX))
            return XST_FAILURE;
        if (ssm_mute(&bus,0)) return XST_FAILURE;
        if (ea_soft_mute(ip,0)) {
            (void)ssm_mute(&bus,1);
            return XST_FAILURE;
        }
    }
    ctx->is_muted=!!mute;
    return XST_SUCCESS;
}
XStatus PsAudioCodec_SetSwap(PsAudioCodec *ctx,u8 swap) {
    if (!ctx || !ctx->is_ready || ctx->bits_per_sample!=24U || swap>1U)
        return XST_INVALID_PARAM;
    if (ctx->swapped==swap) return XST_SUCCESS;
    u8 restore=!ctx->is_muted;
    if (restore && PsAudioCodec_SetMute(ctx,1U)!=XST_SUCCESS) return XST_FAILURE;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    // SSM2603 R7, I2S, 24-bit, DAC channel exchange only.
    if (ssm_set(&bus,7,0x0aU | ((unsigned)swap<<5))) return XST_FAILURE;
    ctx->swapped=swap;
    return restore ? PsAudioCodec_SetMute(ctx,0U) : XST_SUCCESS;
}
XStatus PsAudioCodec_SetHeadphoneVolume(PsAudioCodec *ctx,u8 code) {
    if (!ctx || !ctx->is_ready) return XST_FAILURE;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (ctx->hp_volume==code) return XST_SUCCESS;
    if (ssm_volume(&bus,code)) return XST_FAILURE;
    ctx->hp_volume=code;
    return XST_SUCCESS;
}
