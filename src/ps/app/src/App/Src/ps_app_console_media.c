#include "App/Src/ps_app_console_internal.h"

#include <string.h>
#include "Common/Inc/ps_settings.h"
#include "App/Inc/ps_app_runtime_command.h"

#include "App/Inc/ps_log.h"
#include "xil_io.h"

#include "Audio/Inc/ps_audio_codec.h"
#include "Diagnostics/Inc/ps_app_diag.h"
#include "Gba/Inc/ps_gba_regs.h"
#include "Hdmi/Inc/ps_app_hdmi_link.h"
#include "Video/Inc/ps_app_video.h"
#include "Ui/Inc/ps_app_ui.h"
#include "Vdma/Inc/ps_hdmi_vdma.h"

void PsAppConsole_PrintMediaHelp(void) {
    PsLog_Printf("  audio swap on|off (I2S DAC)\r\n");
    PsLog_Printf("  audio status\r\n");
    PsLog_Printf("  audio path i2s|hdmi|both\r\n");
    PsLog_Printf("  audio keys i2s|hdmi (both)\r\n");
    PsLog_Printf("  audio reinit\r\n");
    PsLog_Printf("  audio mute on|off\r\n");
    PsLog_Printf("  audio vol <0-100>\r\n");
    PsLog_Printf("  audio fmt <sample_rate_hz> <bits>\r\n");
    PsLog_Printf("  rom status\r\n");
    PsLog_Printf("  rom probe\r\n");
    PsLog_Printf("  rom list [start] | find [text] | rom load [path] | rom fresh <path> | rom index <n>\r\n");
    PsLog_Printf("  rom resume <path> | rom checkpoint <path> | rom slot 0..3 <path>\r\n");
    PsLog_Printf("  video mode list|status|set auto|480p60|720p60|1080p30|1080p60\r\n");
    PsLog_Printf("  hdmi diag\r\n");
    PsLog_Printf("  hdmi park <0|1|2>\r\n");
    PsLog_Printf("  hdmi fill <idx|all> <hex>\r\n");
}

u8 PsAppConsole_HandleMediaCommands(PsAppConsoleContext *ctx, const char *cmd) {
    PsAppRuntimeContext *app;
    PsAppVideoContext *video;
    PsAppDiagContext *diag;
    char *arg1;
    char *arg2;
    char *arg3;
    u32 value;

    if ((ctx == NULL) || (ctx->runtime == NULL) || (cmd == NULL)) {
        return 0U;
    }

    app = ctx->runtime;
    video = ctx->video;
    diag = ctx->diag;

    if (!strcmp(cmd,"find")) {
        char *term=strtok(NULL,"\r\n");
        if (PsAppUi_Search(term ? term : "")!=XST_SUCCESS) {
            PS_CMD_ERROR(PS_CMD_INVALID,"[CMD] search too long\r\n");
        } else PsLog_Printf("[CMD] search queued\r\n");
        return 1U;
    }
    if (strcmp(cmd, "video") == 0) {
        static const char *const names[] = {"480p60", "720p60", "1080p30", "1080p60"};
        PsAppHdmiLinkContext *link = app->hdmi_ctx;
        unsigned int mode;
        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");
        if ((arg1 != NULL) && (strcmp(arg1, "ui") == 0)) {
            PsAppUi_PrintDiagnostics();
            return 1U;
        }
        if ((arg1 == NULL) || (strcmp(arg1, "mode") != 0)) {
            return 0U;
        }
        if ((arg2 != NULL) && (strcmp(arg2, "list") == 0)) {
            for (mode = 0U; mode < sizeof(names) / sizeof(names[0]); ++mode) {
                if (PsAppHdmiLink_ModeSupported(link, (u8)mode) != 0U) {
                    PsLog_Printf("[VIDEO] %s\r\n", names[mode]);
                }
            }
        } else if ((arg2 != NULL) && (strcmp(arg2, "status") == 0) &&
                   (link != NULL) && (link->state != NULL)) {
            mode = link->state->video_mode_active;
            PsLog_Printf("[VIDEO] active=%s confirmed=%u pending=%u dvi_recovery=%u recovery_failed=%u error=%u\r\n",
                       (mode < sizeof(names) / sizeof(names[0])) ? names[mode] : "unknown",
                       (unsigned int)link->state->video_mode_confirmed,
                       (unsigned int)link->state->video_mode_apply_pending,
                       (unsigned int)link->state->dvi_recovery_latched,
                       (unsigned int)link->state->dvi_recovery_failed,
                       (unsigned int)link->state->last_error);
        } else if ((arg2 != NULL) && (strcmp(arg2, "keep") == 0) &&
                   (link != NULL) && (link->state != NULL)) {
            PsAppHdmiLink_ConfirmMode(link);
            PsLog_Printf("[VIDEO] confirmed=%u dvi_recovery=%u\r\n",
                       (unsigned int)link->state->video_mode_confirmed,
                       (unsigned int)link->state->dvi_recovery_latched);
        } else if ((arg2 != NULL) && (strcmp(arg2, "safe") == 0)) {
            int result = (int)PsAppHdmiLink_RequestMode(link, PS_APP_HDMI_MODE_SAFE);
            if (result != XST_SUCCESS) PsConsole_Fail(PS_CMD_FAILED);
            PsLog_Printf("[VIDEO] safe result=%d\r\n", result);
        } else if ((arg2 != NULL) && (strcmp(arg2, "set") == 0)) {
            arg3 = strtok(NULL, " \t");
            if ((app->ui == NULL) || (app->ui->mode != PS_APP_UI_MODE_MENU)) {
                PS_CMD_ERROR(PS_CMD_BUSY, "[VIDEO] switch requires main menu\r\n");
                return 1U;
            }
            for (mode = 0U; mode < sizeof(names) / sizeof(names[0]); ++mode) {
                if ((arg3 != NULL) && (strcmp(arg3, names[mode]) == 0)) {
                    break;
                }
            }
            if ((arg3 != NULL) && (strcmp(arg3, "auto") == 0)) {
                mode = PS_APP_HDMI_MODE_AUTO;
            } else if (mode >= sizeof(names) / sizeof(names[0])) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[VIDEO] invalid mode\r\n");
                return 1U;
            }
            int result = (int)PsAppHdmiLink_RequestMode(link, (u8)mode);
            if (result != XST_SUCCESS) PsConsole_Fail(PS_CMD_FAILED);
            PsLog_Printf("[VIDEO] request result=%d\r\n", result);
        } else {
            PS_CMD_ERROR(PS_CMD_INVALID, "[VIDEO] usage: video mode list|status|set <mode>|keep\r\n");
        }
        return 1U;
    }

    if (strcmp(cmd, "audio") == 0) {
        arg1 = strtok(NULL, " \t");

        if ((arg1 != NULL) && (strcmp(arg1, "status") == 0)) {
            PsAppAudioRouteState route;
            PsAppRuntime_GetAudioRouteSnapshot(app, &route);
            PsLog_Printf("[CMD] audio rate=%u bits=%u mute=%u vol=%u path=%s route=%s requested=%s err=%u pcm_overflow=%u\r\n",
                       (unsigned int)app->audio->sample_rate_hz,
                       (unsigned int)app->audio->bits_per_sample,
                       (unsigned int)((app->audio->mute != 0U) || (app->audio->volume == 0U)),
                       (unsigned int)app->audio->volume,
                       PsAppAudioRouteLogic_PathName(route.active_path),
                       PsAppAudioRouteLogic_StatusName(route.status),
                       PsAppAudioRouteLogic_PathName(route.requested_path),
                       (unsigned int)route.last_error,
                       (unsigned int)app->audio->pcm_source_overflow);
            PsAudioCodec_PrintStats();
            PsLog_Printf("[OUTPUT] keys=%s hp=%u hp_mute=%u hdmi=%u hdmi_mute=%u live=%u guard_hold=%u pref=%u\r\n",
                PsAppAudioRouteLogic_PathName(app->audio->target),PsSettings_Volume(0),PsSettings_Mute(0),
                PsSettings_Volume(1),PsSettings_Mute(1),app->audio->hdmi_live,app->audio->guard_hold,PsSettings_Target(PS_APP_AUDIO_PATH_BOTH));
            if (app->codec) PsLog_Printf("[DAC] swap=%u hp_code=%u ready=%u hold=%u user_mute=%u\r\n",
                (unsigned)app->codec->swapped, (unsigned)app->codec->hp_volume,
                (unsigned)app->codec->prepared,(unsigned)app->audio->boot_hold,
                (unsigned)app->audio->mute);
            return 1U;
        }
        if (arg1 && strcmp(arg1, "swap") == 0) {
            arg2 = strtok(NULL, " \t");
            if (!arg2 || PsAppConsole_ParseOnOff(arg2, &value) != 0) {
                PsLog_Printf("[CMD] audio swap on|off\r\n");
            } else {
                XStatus st = PsAppRuntimeCommand_Submit(app,
                    PS_APP_RUNTIME_COMMAND_AUDIO_SWAP, NULL, value);
                PsLog_Printf("[CMD] audio swap=%u st=%d\r\n", (unsigned)value, (int)st);
            }
            return 1U;
        }

        if (arg1 && !strcmp(arg1,"keys")) {
            arg2=strtok(NULL," \t");
            if (!arg2 || (strcmp(arg2,"hdmi") && strcmp(arg2,"i2s")) ||
                PsAppRuntime_SetAudioTarget(app,!strcmp(arg2,"hdmi"))!=XST_SUCCESS) {
                PS_CMD_ERROR(PS_CMD_INVALID,"[CMD] audio keys i2s|hdmi requires both\r\n");
            } else PsLog_Printf("[CMD] keys=%s\r\n",arg2);
            return 1U;
        }
        if ((arg1 != NULL) && (strcmp(arg1, "path") == 0)) {
            PsAppAudioRouteState route;
            XStatus status;
            arg2 = strtok(NULL, " \t");
            if (arg2 == NULL) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: audio path i2s|hdmi|both\r\n");
                return 1U;
            }
            if (!strcmp(arg2,"both")) {
                status = PsAppRuntime_RequestAudioOutputPath(app,PS_APP_AUDIO_PATH_BOTH);
            } else if (strcmp(arg2, "i2s") == 0) {
                status = PsAppRuntime_RequestAudioOutputPath(app,
                    (u8)PS_APP_AUDIO_PATH_I2S_CODEC);
            } else if (strcmp(arg2, "hdmi") == 0) {
                status = PsAppRuntime_RequestAudioOutputPath(app,
                    (u8)PS_APP_AUDIO_PATH_HDMI);
            } else {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: audio path i2s|hdmi|both\r\n");
                return 1U;
            }
            if (status == XST_SUCCESS) {
                PsAppRuntime_GetAudioRouteSnapshot(app, &route);
                PsLog_Printf("[CMD] audio path request=%s state=%s\r\n",
                           PsAppAudioRouteLogic_PathName(route.requested_path),
                           PsAppAudioRouteLogic_StatusName(route.status));
            } else {
                PS_CMD_ERROR(PS_CMD_BUSY, "[CMD] audio path request rejected st=%d\r\n", (int)status);
            }
            return 1U;
        }

        if ((arg1 != NULL) && (strcmp(arg1, "reinit") == 0)) {
            if (PsAppRuntime_ProgramAudio(app) == XST_SUCCESS) {
                PsLog_Printf("[CMD] audio reinit ok\r\n");
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] audio reinit failed\r\n");
            }
            return 1U;
        }

        if ((arg1 != NULL) && (strcmp(arg1, "mute") == 0)) {
            arg2 = strtok(NULL, " \t");
            if (PsAppConsole_ParseOnOff(arg2, &value) == 0) {
                if (PsAppRuntime_SetAudioMute(app, (u8)value) == XST_SUCCESS) {
                    PsLog_Printf("[CMD] audio mute=%u\r\n", (unsigned int)value);
                } else {
                    PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] audio mute failed\r\n");
                }
                return 1U;
            }
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: audio mute on|off\r\n");
            return 1U;
        }

        if ((arg1 != NULL) && (strcmp(arg1, "vol") == 0)) {
            arg2 = strtok(NULL, " \t");
            if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &value) == 0)) {
                if (PsAppRuntime_SetAudioVolume(app, value) == XST_SUCCESS) {
                    PsLog_Printf("[CMD] audio vol=%u\r\n", (unsigned int)app->audio->volume);
                } else {
                    PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] audio vol failed\r\n");
                }
                return 1U;
            }
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: audio vol <0-100>\r\n");
            return 1U;
        }

        if ((arg1 != NULL) && (strcmp(arg1, "fmt") == 0)) {
            u32 bits_u32;
            u16 bits;

            arg2 = strtok(NULL, " \t");
            arg3 = strtok(NULL, " \t");
            if ((arg2 != NULL) && (arg3 != NULL) &&
                (PsAppConsole_ParseU32Value(arg2, &value) == 0) &&
                (PsAppConsole_ParseU32Value(arg3, &bits_u32) == 0) &&
                (bits_u32 <= 0xFFFFU)) {
                bits = (u16)bits_u32;
                if (PsAppRuntime_SetAudioFormat(app, value, bits) == XST_SUCCESS) {
                    PsLog_Printf("[CMD] audio fmt=%uHz/%u-bit\r\n",
                               (unsigned int)app->audio->sample_rate_hz,
                               (unsigned int)app->audio->bits_per_sample);
                } else {
                    PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] unsupported/apply failed audio fmt\r\n");
                }
                return 1U;
            }
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: audio fmt <sample_rate_hz> <bits>\r\n");
            return 1U;
        }
    }

    if (strcmp(cmd, "rom") == 0) {
        arg1 = strtok(NULL, " \t");
        arg2 = strtok(NULL, " \t");

        if ((arg1 != NULL) && (strcmp(arg1, "status") == 0)) {
            PsLog_Printf("[CMD] rom loaded=%u busy=%u bytes=%u aligned=%u maxpak=0x%08x\r\n",
                       (unsigned int)app->rom->loaded,
                       (unsigned int)(PsGbaRegs_Read(app->regs, GBA_REG_ROM_STATUS) & 0x1U),
                       (unsigned int)app->rom->size_bytes,
                       (unsigned int)app->rom->size_aligned,
                       (unsigned int)app->config->max_pak_addr);
            PsLog_Printf("[CMD] bios mode=%s ext=%u load_ok=%u bytes=%u\r\n",
                       PsAppConsole_BiosModeName(app->rom->bios_mode),
                       (unsigned int)app->rom->bios_external_present,
                       (unsigned int)app->rom->bios_load_ok,
                       (unsigned int)app->rom->bios_bytes_loaded);
            PsLog_Printf("[CMD] rom path=%s\r\n",
                       app->rom->path[0] != '\0' ? app->rom->path : "(none)");
            return 1U;
        }

        if ((arg1 != NULL) && (strcmp(arg1, "probe") == 0)) {
            PsAppDiag_PrintRomProbe(diag);
            return 1U;
        }

        if (arg1 && !strcmp(arg1, "list")) {
            char path[PS_APP_ROM_PATH_MAX_CHARS];
            u32 first=0;
            if (arg2 && (PsAppConsole_ParseU32Value(arg2,&first) || first>=PS_APP_UI_MAX_GAMES)) {
                PS_CMD_ERROR(PS_CMD_INVALID,"[CMD] rom list [start 0..9999]\r\n");
                return 1U;
            }
            u32 i=first;
            while (i-first<64 && PsAppUi_GamePath(i, path, sizeof(path)) == XST_SUCCESS) {
                PsLog_Printf("[ROM_FILE] index=%u path=%s\r\n", i, path);
                i++;
            }
            PsLog_Printf("[ROM_LIST] count=%u next=%u\r\n",i-first,
                PsAppUi_GamePath(i,path,sizeof path)==XST_SUCCESS ? i : 0U);
            return 1U;
        }
        if (arg1 && !strcmp(arg1, "index")) {
            char path[PS_APP_ROM_PATH_MAX_CHARS];
            u32 idx;
            if (arg2 && !PsAppConsole_ParseU32Value(arg2, &idx) &&
                PsAppUi_GamePath(idx, path, sizeof(path)) == XST_SUCCESS &&
                PsAppRuntime_LoadRomFromSd(app, path) == XST_SUCCESS)
                PsLog_Printf("[CMD] rom load ok\r\n[ROM] ready bytes=%u\r\n", (unsigned)app->rom->size_bytes);
            else PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] rom load failed\r\n");
            return 1U;
        }

        if (arg1 && (!strcmp(arg1, "load") || !strcmp(arg1, "fresh") ||
                     !strcmp(arg1, "resume") || !strcmp(arg1, "checkpoint") ||
                     !strcmp(arg1, "slot"))) {
            u32 policy = PS_LAUNCH_DEFAULT;
            if (!strcmp(arg1, "fresh")) policy = PS_LAUNCH_FRESH;
            if (!strcmp(arg1, "resume")) policy = PS_LAUNCH_CONTINUE;
            if (!strcmp(arg1, "checkpoint")) policy = PS_LAUNCH_CHECKPOINT;
            if (!strcmp(arg1, "slot")) {
                if (!arg2 || arg2[0]<'0' || arg2[0]>'3' || arg2[1]) {
                    PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: rom slot 0..3 <path>\r\n");
                    return 1U;
                }
                policy = PS_LAUNCH_SLOT0 + (u32)(arg2[0]-'0');
                arg2 = strtok(NULL, " \t");
            }
            if (policy != PS_LAUNCH_DEFAULT && (!arg2 || strtok(NULL, " \t"))) {
                PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] expected one ROM path\r\n");
                return 1U;
            }
            if (PsAppRuntime_LoadRomWithPolicy(app, arg2, policy) == XST_SUCCESS) {
                if (policy == PS_LAUNCH_FRESH) PsLog_Printf("[ROM] checkpoint_restore=skipped\r\n");
                PsLog_Printf("[CMD] rom load ok\r\n[ROM] ready bytes=%u\r\n", (unsigned)app->rom->size_bytes);
            } else {
                PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] rom load failed\r\n");
            }
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] rom status | probe | load | fresh | resume | checkpoint | slot 0..3 <path>\r\n");
        return 1U;
    }

    if ((strcmp(cmd, "hdmi") == 0) || (strcmp(cmd, "vdma") == 0)) {
        arg1 = strtok(NULL, " \t");
        if ((strcmp(cmd, "hdmi") == 0) && (arg1 != NULL) &&
            (strcmp(arg1, "diag") == 0)) {
            if ((app->vdma == NULL) || (app->vdma->is_ready == 0U)) {
                PS_CMD_ERROR(PS_CMD_FAILED, "[HDMI-DIAG] VDMA/video output is not initialized\r\n");
                return 1U;
            }
            {
                VideoOutIo io = VideoOutXilinx_GetIo(&app->vdma->video_out);
                UINTPTR core_base = app->vdma->video_out.core_register_base;
                u32 fclk0 = Xil_In32((UINTPTR)0xF8000170U);
                u32 ctrl = io.read_reg(io.context, 0x00U);
                u32 size = io.read_reg(io.context, 0x04U);
                u32 status = io.read_reg(io.context, 0x08U);
                u32 frame_count = io.read_reg(io.context, 0x0CU);
                u32 frame_errors = io.read_reg(io.context, 0x10U);
                u32 audio_gain = io.read_reg(io.context, 0x14U);
                u32 audio_status = io.read_reg(io.context, 0x18U);
                u32 engine=io.read_reg(io.context,0x24U);
                PsLog_Printf("[EVIP] build=0x%08x cfg=0x%08x run=%u valid=%u ref=%u local=%u fill=%u rate=%u\r\n",
                    io.read_reg(io.context,0x28U),io.read_reg(io.context,0x20U),
                    (engine>>16)&1U,(engine>>15)&1U,(engine>>14)&1U,
                    (engine>>12)&1U,(engine>>3)&31U,engine&7U);
                VideoOutStatus tx;
                if (VideoOut_GetStatus(&io, &tx) != 0) {
                    PS_CMD_ERROR(PS_CMD_FAILED, "[HDMI-DIAG] unable to read TX status\r\n");
                    return 1U;
                }
                u32 active_mode = tx.active_mode;
                u32 output_size = (active_mode == 0U) ? ((480U << 16) | 640U) :
                                  (active_mode == 1U) ? ((720U << 16) | 1280U) :
                                                        ((1080U << 16) | 1920U);
                u32 tx_diag = (status >> 13) & 0x3fU;
                PsLog_Printf("[HDMI-DIAG] base=0x%08x fclk0=0x%08x ctrl=0x%08x status=0x%08x\r\n",
                           (unsigned int)core_base, (unsigned int)fclk0,
                           (unsigned int)ctrl, (unsigned int)status);
                PsLog_Printf("[HDMI-MODE] enabled=%u busy=%u error=%u active=%u output_size=0x%08x ready=%u mask=0x%x dvi_only=%u link_hdmi=%u audio_cap=%u rate_id=%u\r\n",
                           (unsigned int)(status & 1U),
                           (unsigned int)((status >> 1) & 1U),
                           (unsigned int)((status >> 2) & 1U),
                           (unsigned int)active_mode,
                           (unsigned int)output_size,
                           (unsigned int)((status >> 5) & 1U),
                           (unsigned int)tx.output_mode_mask,
                           (unsigned int)((status >> 10) & 1U),
                           (unsigned int)((status >> 11) & 1U),
                           (unsigned int)((status >> 21) & 1U),
                           (unsigned int)((status >> 22) & 7U));
                PsLog_Printf("[HDMI-AXIS] input=%ux%u frames=%u frame_errors=0x%08x\r\n",
                           (unsigned int)(size & 0xffffU),
                           (unsigned int)((size >> 16) & 0xffffU),
                           (unsigned int)frame_count,
                           (unsigned int)frame_errors);
                PsLog_Printf("[HDMI-TX] pixel_reset_released=%u serial_seen=%u vsync_seen=%u mmcm_locked=%u pixel_clk_seen=%u pixel_ext_reset=%u\r\n",
                           (unsigned int)(tx_diag & 1U),
                           (unsigned int)((tx_diag >> 1) & 1U),
                           (unsigned int)((tx_diag >> 2) & 1U),
                           (unsigned int)((tx_diag >> 3) & 1U),
                           (unsigned int)((tx_diag >> 4) & 1U),
                           (unsigned int)((tx_diag >> 5) & 1U));
                PsLog_Printf("[HDMI-AUDIO] audio_status=0x%08x enabled=%u underflow=%u overflow=%u phy_errors=0x%x gain_q15=%u fclk2=0x%08x\r\n",
                           (unsigned int)audio_status,
                           (unsigned int)(audio_status & 1U),
                           (unsigned int)((audio_status >> 1) & 1U),
                           (unsigned int)((audio_status >> 2) & 1U),
                           (unsigned int)((audio_status >> 3) & 3U),
                           (unsigned int)audio_gain,
                           (unsigned int)Xil_In32((UINTPTR)0xF8000180U));
                if (app->hdmi != NULL) {
                    u32 sad_idx;
                    u32 extensions = (app->hdmi->edid.block_count > 0U) ?
                                    (u32)(app->hdmi->edid.block_count - 1U) : 0U;
                    u32 read_extensions = (app->hdmi->edid_block_read_count > 0U) ?
                                         (u32)(app->hdmi->edid_block_read_count - 1U) : 0U;
                    PsLog_Printf("[HDMI-DIAG] hpd=%u edid_valid=%u sink=%s link_mode_requested=%s request_written=%u vsdb=%u cea_v3=%u cea_block=%u extensions=%u read_extensions=%u degraded=%u optional_errors=%u optional_truncated=%u\r\n",
                               (unsigned int)app->hdmi->hpd_level,
                               (unsigned int)PsAppHdmiEdid_IsValid(&app->hdmi->edid),
                               PsAppHdmiEdid_SinkName(PsAppHdmiEdid_SinkType(&app->hdmi->edid)),
                               PsAppHdmiEdid_LinkModeName(app->hdmi->link_mode_requested),
                               (unsigned int)app->hdmi->link_mode_request_written,
                               (unsigned int)app->hdmi->edid.hdmi_vsdb_present,
                               (unsigned int)app->hdmi->edid.required_cea_valid,
                               (unsigned int)app->hdmi->edid.required_cea_block_index,
                               (unsigned int)extensions,
                               (unsigned int)read_extensions,
                               (unsigned int)app->hdmi->edid.degraded,
                               (unsigned int)app->hdmi->edid.optional_extension_error_count,
                               (unsigned int)app->hdmi->edid.optional_extensions_truncated);
                    PsLog_Printf("[HDMI-EDID-MODE] selected_vic=%u selected_profile=%u active_profile=%u confirmed=%u pending=%u reason=%u\r\n",
                               (unsigned int)app->hdmi->selected_vic,
                               (unsigned int)app->hdmi->video_mode_request,
                               (unsigned int)app->hdmi->video_mode_active,
                               (unsigned int)app->hdmi->video_mode_confirmed,
                               (unsigned int)app->hdmi->video_mode_apply_pending,
                               (unsigned int)app->hdmi->edid_selection_reason);
                    PsLog_Printf("[HDMI-EDID-AUDIO] sad_count=%u lpcm_channels=%u lpcm_rates=0x%02x lpcm_sizes=0x%02x speaker_valid=%u speaker=0x%02x,0x%02x,0x%02x sink_has_48k24=%u\r\n",
                               (unsigned int)app->hdmi->edid.audio_sad_count,
                               (unsigned int)PsAppHdmiEdid_LpcmMaxChannels(&app->hdmi->edid),
                               (unsigned int)PsAppHdmiEdid_LpcmSampleRates(&app->hdmi->edid),
                               (unsigned int)PsAppHdmiEdid_LpcmSampleSizes(&app->hdmi->edid),
                               (unsigned int)app->hdmi->edid.speaker_allocation_valid,
                               (unsigned int)app->hdmi->edid.speaker_allocation_bitmap[0],
                               (unsigned int)app->hdmi->edid.speaker_allocation_bitmap[1],
                               (unsigned int)app->hdmi->edid.speaker_allocation_bitmap[2],
                               (unsigned int)app->hdmi->edid_audio_48k_24bit_supported);
                    for (sad_idx = 0U; sad_idx < (u32)app->hdmi->edid.audio_sad_count; ++sad_idx) {
                        const PsAppEdidAudioSad *sad = &app->hdmi->edid.audio_sads[sad_idx];
                        PsLog_Printf("[HDMI-EDID-SAD] i=%u format=%u channels=%u rates=0x%02x detail=0x%02x\r\n",
                                   (unsigned int)sad_idx,
                                   (unsigned int)sad->format_code,
                                   (unsigned int)sad->channels,
                                   (unsigned int)sad->sample_rates,
                                   (unsigned int)sad->format_specific);
                    }
                }
            }
            return 1U;
        }
        if ((arg1 != NULL) && (strcmp(arg1, "park") == 0)) {
            arg2 = strtok(NULL, " \t");
            if ((arg2 != NULL) && (PsAppConsole_ParseU32Value(arg2, &value) == 0)) {
                value %= app->vdma->frame_count;
                if (PsAppVideo_RequestFrame(video, value) == XST_SUCCESS) {
                    PsAppVideo_SyncDisplayFrame(video);
                    PsLog_Printf("[CMD] %s park=%u\r\n", cmd, (unsigned int)value);
                } else {
                    PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] %s park failed\r\n", cmd);
                }
                return 1U;
            }
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: %s park <0|1|2>\r\n", cmd);
            return 1U;
        }

        if ((strcmp(cmd, "hdmi") == 0) && (arg1 != NULL) && (strcmp(arg1, "fill") == 0)) {
            arg2 = strtok(NULL, " \t");
            arg3 = strtok(NULL, " \t");
            if ((arg2 != NULL) && (arg3 != NULL) && (PsAppConsole_ParseU32Value(arg3, &value) == 0)) {
                if (strcmp(arg2, "all") == 0) {
                    if (PsAppVideo_FillAllFrames(video, value) == XST_SUCCESS) {
                        PsLog_Printf("[CMD] hdmi fill all color=0x%08x\r\n", (unsigned int)value);
                    } else {
                        PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] hdmi fill all failed\r\n");
                    }
                } else {
                    u32 idx;
                    if (PsAppConsole_ParseU32Value(arg2, &idx) == 0) {
                        idx %= app->vdma->frame_count;
                        if (PsAppVideo_FillFrame(video, idx, value) == XST_SUCCESS) {
                            PsLog_Printf("[CMD] hdmi fill frame=%u color=0x%08x\r\n",
                                       (unsigned int)idx,
                                       (unsigned int)value);
                        } else {
                            PS_CMD_ERROR(PS_CMD_FAILED, "[CMD] hdmi fill failed\r\n");
                        }
                    } else {
                        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: hdmi fill <idx|all> <hex>\r\n");
                    }
                }
                return 1U;
            }
            PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: hdmi fill <idx|all> <hex>\r\n");
            return 1U;
        }

        PS_CMD_ERROR(PS_CMD_INVALID, "[CMD] usage: %s park <0|1|2>\r\n", cmd);
        return 1U;
    }

    return 0U;
}
