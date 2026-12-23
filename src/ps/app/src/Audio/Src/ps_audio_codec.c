// SPDX-License-Identifier: Apache-2.0
#include "Audio/Inc/ps_audio_codec.h"
#include "Audio/Inc/ps_hp_sequence.h"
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
    PsLog_Printf("[AUDIO_GUARD] build=%u control=%u guard=%u ceiling=%u out=%u fault=%u\r\n",
        (unsigned)ea_read(ip,EA_BUILD), (unsigned)ea_read(ip,EA_CONTROL),
        (unsigned)ea_read(ip,EA_GUARD), (unsigned)ea_read(ip,EA_CEILING),
        (unsigned)ea_read(ip,EA_OUT_STATUS), (unsigned)ea_read(ip,EA_OUT_FAULT));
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
    ctx->hp_volume = 0U;
    ctx->prepared = 0U;
    ctx->holding = 0U;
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
        ea_read(ip,EA_BUILD)!=0x10001U || (ea_read(ip,EA_CAPS)&13U)!=13U ||
        ea_read(ip,EA_RATE)!=hz || ea_read(ip,EA_FORMAT)!=((32U<<8)|bits) ||
        ea_read(ip,EA_DEPTH)!=32U)
        return XST_FAILURE;
    ctx->prepared=0U;
    if (!(ea_read(ip,EA_CONTROL)&EA_TX) || ea_read(ip,EA_OUT_FAULT)) {
        if (ea_start_managed(ip,hz,bits,EA_MINUS_4_DB,0,2)) return XST_FAILURE;
    } else {
        // Keep EAIP clocked across codec reprogramming. HDMI has a separate feed.
        // Recover only through explicit reconfiguration after a hard inhibit.
        if (!(ea_read(ip,EA_CONTROL)&EA_SAFE))
            ea_write(ip,EA_CONTROL,EA_TX|EA_SAFE|EA_MUTE);
        ctx->is_muted=0U;
        if (PsAudioCodec_SetMute(ctx,1U)!=XST_SUCCESS) return XST_FAILURE;
        ea_write(ip,EA_CEILING,EA_MINUS_4_DB);
    }
    ea_write(ip,EA_GAIN,0);
    ctx->hp_volume=0U;
    ctx->holding=0U;
    ctx->swapped=0U;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (PsHp_Prepare(&bus)) return XST_FAILURE;
    ctx->sample_rate_hz=hz;
    ctx->bits_per_sample=bits;
    ctx->is_muted=1U;
    ctx->prepared=1U;
    return XST_SUCCESS;
}
// This path runs in the audio owner task. Other tasks submit requests.
// At 48 kHz allow 512 envelope frames, pipeline drain and 480 settle
// frames. The independent timer also bounds a missing external clock.
static int output_command(unsigned op) {
    EaRequest req;
    if(ea_request(ip,op,&req))return -1;
    for(unsigned i=0;i<400;i++){
        int rc=ea_poll(ip,&req);
        if(rc)return rc==1?0:-1;
        usleep(100);
    }
    return -1;
}
static XStatus inhibit(PsAudioCodec *ctx) {
    ea_write(ip,EA_CONTROL,EA_TX|EA_MUTE);
    ctx->is_muted=1U;
    ctx->holding=0U;
    ctx->prepared=0U;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    (void)ssm_mute(&bus,1);
    return XST_FAILURE;
}
XStatus PsAudioCodec_SetDigitalMute(PsAudioCodec *ctx,u8 mute) {
    if(!ctx || !ctx->is_ready || !ctx->prepared)return XST_FAILURE;
    if(ctx->is_muted==!!mute)return XST_SUCCESS;
    if(!mute && !ctx->holding)return PsAudioCodec_SetMute(ctx,0);
    if(output_command(mute?EA_HOLD:EA_OPEN))return inhibit(ctx);
    ctx->holding=!!mute;
    ctx->is_muted=!!mute;
    return XST_SUCCESS;
}
XStatus PsAudioCodec_SetMute(PsAudioCodec *ctx,u8 mute) {
    if (!ctx || !ctx->is_ready) return XST_FAILURE;
    if (!mute && !ctx->prepared) return XST_FAILURE;
    if (ctx->is_muted==!!mute && !ctx->holding) return XST_SUCCESS;
    if (!mute && ctx->holding) return PsAudioCodec_SetDigitalMute(ctx,0);
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (mute) {
        if (!(ea_read(ip,EA_OUT_STATUS)&EA_CLOSED) && output_command(EA_CLOSE))
            return inhibit(ctx);
        if (ea_soft_mute(ip,1))return inhibit(ctx);
        ctx->holding=0U;
        ctx->is_muted=1U;
        if (ssm_mute(&bus,1)) return XST_FAILURE;
    } else {
        if (!(ea_read(ip,EA_STATUS)&1U) || ea_read(ip,EA_CEILING)!=EA_MINUS_4_DB ||
            (ea_read(ip,EA_CONTROL)&(EA_SAFE|EA_TX))!=(EA_SAFE|EA_TX))
            return XST_FAILURE;
        if (!ctx->hp_volume) {
            if (PsHp_Enable(&bus)) {
                (void)ssm_volume(&bus,0);
                (void)ssm_set(&bus,6,0x77);
                return XST_FAILURE;
            }
            ctx->hp_volume=PS_HP_FIXED;
        }
        if (ssm_mute(&bus,0)) return XST_FAILURE;
        if (output_command(EA_OPEN))return inhibit(ctx);
    }
    ctx->is_muted=!!mute;
    return XST_SUCCESS;
}
XStatus PsAudioCodec_SetSwap(PsAudioCodec *ctx,u8 swap) {
    if (!ctx || !ctx->is_ready || ctx->bits_per_sample!=24U || swap>1U)
        return XST_INVALID_PARAM;
    if (ctx->swapped==swap) return XST_SUCCESS;
    u8 restore=!ctx->is_muted;
    if ((restore || ctx->holding) && PsAudioCodec_SetMute(ctx,1U)!=XST_SUCCESS) return XST_FAILURE;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    // SSM2603 R7, I2S, 24-bit, DAC channel exchange only.
    if (ssm_set(&bus,7,0x0aU | ((unsigned)swap<<5))) return XST_FAILURE;
    ctx->swapped=swap;
    return restore ? PsAudioCodec_SetMute(ctx,0U) : XST_SUCCESS;
}
XStatus PsAudioCodec_SetHeadphoneVolume(PsAudioCodec *ctx,u8 percent) {
    if (!ctx || !ctx->is_ready || !ctx->prepared || percent>100U ||
        ea_read(ip,EA_CEILING)!=EA_MINUS_4_DB ||
        (ea_read(ip,EA_CONTROL)&(EA_SAFE|EA_TX))!=(EA_SAFE|EA_TX))
        return XST_FAILURE;
    unsigned gain=PsHp_Gain(percent);
    ea_write(ip,EA_GAIN,gain);
    return ea_read(ip,EA_GAIN)==gain ? XST_SUCCESS : XST_FAILURE;
}
