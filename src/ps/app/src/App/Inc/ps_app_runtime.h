#ifndef PS_APP_RUNTIME_H
#define PS_APP_RUNTIME_H

#include "xstatus.h"

#include "App/Inc/ps_app_runtime_context.h"
#include "App/Inc/ps_app_runtime_command.h"

#ifdef __cplusplus
extern "C" {
#endif

XStatus PsAppRuntime_ApplyShadowConfig(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_InitUart(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_InitPsGpio(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_InitSystem(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_LoadRomFromSd(PsAppRuntimeContext *ctx, const char *requested_path);
/* Launch policy travels with each queued request. A manual slot never
 * changes the quick-save cursor or the cartridge save selection. */
enum {
    PS_LAUNCH_DEFAULT, PS_LAUNCH_FRESH, PS_LAUNCH_CONTINUE,
    PS_LAUNCH_CHECKPOINT, PS_LAUNCH_EXIT, PS_LAUNCH_SLOT0,
    PS_LAUNCH_LIMIT = PS_LAUNCH_SLOT0 + 4,
    PS_LAUNCH_PROFILE1 = PS_LAUNCH_LIMIT,
    PS_LAUNCH_POLICY_END = PS_LAUNCH_PROFILE1 + 4
};
XStatus PsAppRuntimeFeature_ManageState(PsAppRuntimeContext *ctx, const char *path,
                                       u32 policy, u8 remove_file);
XStatus PsAppRuntimeFeature_PrepareLaunch(PsAppRuntimeContext *ctx, u32 *policy);
void PsAppRuntimeFeature_SaveExit(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_LoadRomWithPolicy(PsAppRuntimeContext *ctx, const char *requested_path, u32 policy);
XStatus PsAppRuntime_UnloadRom(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_ProgramAudio(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_ApplyAudioOutputState(PsAppRuntimeContext *ctx);
XStatus PsAppRuntime_SetAudioVolume(PsAppRuntimeContext *ctx, u32 volume_percent);
XStatus PsAppRuntime_SetAudioTarget(PsAppRuntimeContext *ctx, u8 target);
XStatus PsAppRuntime_EditEndpoint(PsAppRuntimeContext *ctx, u8 path, u8 edit_mute, u8 value);
XStatus PsAppRuntime_SetAudioGuard(PsAppRuntimeContext *ctx, u8 hold);
XStatus PsAppRuntime_SetAudioMute(PsAppRuntimeContext *ctx, u8 mute);
XStatus PsAppRuntime_SetAudioFormat(PsAppRuntimeContext *ctx, u32 sample_rate_hz, u16 bits_per_sample);
XStatus PsAppRuntime_RequestAudioOutputPath(PsAppRuntimeContext *ctx, u8 path);
void PsAppRuntime_GetAudioRouteSnapshot(PsAppRuntimeContext *ctx, PsAppAudioRouteState *route_out);
void PsAppRuntime_ProcessAudioOutputPathRequest(PsAppRuntimeContext *ctx);
void PsAppRuntime_ReadPsButtonRawLevels(PsAppRuntimeContext *ctx,
                                        u32 *btn4_level,
                                        u32 *btn5_level,
                                        u32 *bank1_data,
                                        u32 *bank1_dir,
                                        u32 *bank1_outen,
                                        u32 *mio50_cfg,
                                        u32 *mio51_cfg);
u32 PsAppRuntime_ReadPsButtonMask(PsAppRuntimeContext *ctx);
void PsAppRuntimeFeature_InitDefaults(PsAppRuntimeContext *ctx);
XStatus PsAppRuntimeFeature_BindRomId(PsAppRuntimeContext *ctx,u32 crc32,const u8 *raw,u32 length,u32 selection);
XStatus PsAppRuntimeFeature_OnRomLoaded(PsAppRuntimeContext *ctx, u32 policy);
XStatus PsAppRuntimeFeature_OnRomPreUnload(PsAppRuntimeContext *ctx);
XStatus PsAppRuntimeFeature_RunStateCommand(PsAppRuntimeContext *ctx, u8 load, u8 slot);
XStatus PsAppRuntimeFeature_SetStateSlotCommand(PsAppRuntimeContext *ctx, u8 slot);
void PsAppRuntimeFeature_ServiceFast(PsAppRuntimeContext *ctx);
void PsAppRuntimeFeature_ServiceSlow(PsAppRuntimeContext *ctx);
u8 PsAppRuntimeFeature_HandleConsole(PsAppRuntimeContext *ctx, const char *cmd);
void PsAppRuntime_Service(PsAppRuntimeContext *ctx);
void PsAppMonitorTask(void *arg);
void PsAppSaveTask(void *arg);
void PsAppVideoPresentTask(void *arg);

#ifdef __cplusplus
}
#endif

#endif
