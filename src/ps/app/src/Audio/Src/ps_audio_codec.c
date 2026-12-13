// SPDX-License-Identifier: Apache-2.0
#include "Audio/Inc/ps_audio_codec.h"
#include "Audio/Lib/ea.h"
#include "Audio/Lib/ea_zynq.h"
#include "xparameters.h"
#include "xil_printf.h"

#if XPAR_EMBEDDED_AUDIO_IP_0_BASEADDR != 0x43020000U
#error "Rebuild the Vitis platform from the audio-enabled GBA design"
#endif
static const AudioIP ip = {XPAR_EMBEDDED_AUDIO_IP_0_BASEADDR};

void PsAudioCodec_PrintStats(void) {
    AudioStats snap;
    if (ea_snapshot(ip, &snap)) {
        xil_printf("[AUDIO_IP] valid=0\r\n");
        return;
    }
    xil_printf("[AUDIO_IP] valid=1 epoch=%u status=%u flags=%u fill=%u",
        (unsigned)snap.epoch, (unsigned)ea_read(ip,EA_STATUS),
        (unsigned)ea_read(ip,EA_IRQ_STATUS), (unsigned)ea_read(ip,EA_TX_FILL));
    xil_printf(" frames_lo=%u played_lo=%u underrun_lo=%u monitor_drop_lo=%u max_gap_lo=%u\r\n",
        (unsigned)snap.value[0], (unsigned)snap.value[1], (unsigned)snap.value[3],
        (unsigned)snap.value[5], (unsigned)snap.value[9]);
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
    ctx->bits_per_sample = 16U;
    ctx->sample_rate_hz = 48000U;

    return XST_SUCCESS;
}

XStatus PsAudioCodec_ResolveSampleRateReg(u32 hz, u16 *value) {
    return hz == 48000U && !ssm_rate(hz,value) ? XST_SUCCESS : XST_FAILURE;
}
XStatus PsAudioCodec_ResolveWordLengthBits(u16 bits, u16 *value) {
    return bits == 16U && !ssm_word(bits,value) ? XST_SUCCESS : XST_FAILURE;
}
XStatus PsAudioCodec_ProgramPlayback(PsAudioCodec *ctx, u32 hz, u16 bits) {
    if (!ctx || !ctx->is_ready || hz != 48000U || bits != 16U)
        return XST_INVALID_PARAM;
    if (!(ea_read(ip,EA_CONTROL)&EA_TX) && ea_configure(ip,hz,bits)) return XST_FAILURE;
    // Keep the PCM monitor running when the analog DAC is muted.
    ea_write(ip,EA_CONTROL,EA_TX|EA_MUTE);
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (ssm_init(&bus,hz,bits,0)) return XST_FAILURE;
    ctx->sample_rate_hz=hz;
    ctx->bits_per_sample=bits;
    ctx->is_muted=1U;
    ctx->hp_volume=0x60U;
    return XST_SUCCESS;
}
XStatus PsAudioCodec_ProgramPlayback48k16b(PsAudioCodec *ctx) {
    return PsAudioCodec_ProgramPlayback(ctx,48000U,16U);
}
XStatus PsAudioCodec_SetMute(PsAudioCodec *ctx,u8 mute) {
    if (!ctx || !ctx->is_ready) return XST_FAILURE;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (mute) ea_write(ip,EA_CONTROL,EA_TX|EA_MUTE);
    if (ssm_mute(&bus,mute)) return XST_FAILURE;
    if (!mute) ea_write(ip,EA_CONTROL,EA_TX|EA_ALLOW_OUTPUT);
    ctx->is_muted=!!mute;
    return XST_SUCCESS;
}
XStatus PsAudioCodec_SetHeadphoneVolume(PsAudioCodec *ctx,u8 code) {
    if (!ctx || !ctx->is_ready) return XST_FAILURE;
    SsmBus bus=ea_bus(&ctx->i2c,ctx->slave_addr);
    if (ssm_volume(&bus,code)) return XST_FAILURE;
    ctx->hp_volume=code;
    return XST_SUCCESS;
}
