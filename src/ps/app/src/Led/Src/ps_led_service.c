#include "FreeRTOS.h"
#include "task.h"
#include "App/Inc/ps_app_runtime_context.h"
#include "Common/Inc/ps_app_time.h"
#include "Gba/Inc/ps_gba_regs.h"
#include "Storage/Inc/ps_fatfs_storage.h"
#include "Led/Inc/ps_led_policy.h"
#include "Hdmi/Inc/ps_app_hdmi_link.h"
#include "Led/Inc/ps_volume_keys.h"
#include "Led/Inc/ps_game_feedback.h"
#include "Led/Lib/led_controller.h"
#include "App/Inc/ps_log.h"
#include <string.h>
#include <stddef.h>

#define BASE 0x43030000U
#define SETTINGS_PATH "0:/GBA/config/system.bin"
typedef struct {
    uint8_t magic[4], mode, brightness, display, volume, audio_flags, reserved[3];
    uint32_t checksum;
} Settings;
static Settings prefs = {{'G','B','A',2}, PS_LED_CLASSIC, 25, 255, 45, 1, {0,45,0xa7}, 0};
static const char *const names[] = {"classic", "music", "minimal", "diagnostic", "off"};
static unsigned dirty, config_fault, test_active, cart;
static TickType_t changed_at, test_start, save_done, save_started;
static TaskHandle_t owner;
static uint32_t control;
static PsDisplayLed display_status;
static const char *const phase_names[] = {
    "ready", "offline", "detect", "configure", "wait_frame", "failed"
};

static PsDisplayPhase display_phase(const PsAppHdmiLinkState *h) {
    if (!h->hpd_level) return DISPLAY_OFFLINE;
    if (h->video_mode_apply_pending)
        return h->video_mode_commit_sent ? DISPLAY_WAIT_FRAME : DISPLAY_CONFIG;
    if (h->video_frame_confirmed && h->present_enable &&
        h->video_mode_request_generation == h->sink_generation) return DISPLAY_READY;
    if (h->dvi_recovery_failed || h->last_error == PS_APP_HDMI_ERR_NO_COMMON_MODE ||
        h->last_error == PS_APP_HDMI_ERR_VIDEO_MODE_FAILED) return DISPLAY_FAILED;
    return DISPLAY_DETECT;
}
static unsigned intro, intro_seen, intro_changes;
static TickType_t intro_start;
static unsigned volume_events;

static unsigned hud_target,hud_volume,hud_active,exit_progress;
static TickType_t hud_tick,exit_tick;
static uint32_t hud_volume_frames,hud_exit_frames;

void PsHud_Exit(unsigned progress) {
    taskENTER_CRITICAL();
    exit_progress=progress;
    exit_tick=xTaskGetTickCount();
    if(progress) hud_active=0;
    taskEXIT_CRITICAL();
}

void PsHud_Game(uint32_t *frame,unsigned stride_bytes) {
    taskENTER_CRITICAL();
    TickType_t now=xTaskGetTickCount();
    unsigned age=PsAppTime_TicksToMsFloor(now-hud_tick);
    if(age>=1000) hud_active=0;
    /* At the hold threshold the UI task waits for safe unload. Keep the
     * completed hold visible until the task clears it, including on error. */
    unsigned progress=(exit_progress == 100 ||
                       (now-exit_tick)<PsAppTime_MsToTicksCeil(180)) ? exit_progress : 0;
    unsigned active=hud_active,level=hud_volume,target=hud_target;
    if(progress) ++hud_exit_frames;
    else if(active) ++hud_volume_frames;
    taskEXIT_CRITICAL();
    if(!active && !progress) return;
    unsigned stride=stride_bytes/4;
    unsigned alpha=progress||age<840 ? 16 : (1000-age+9)/10;
    if(progress) PsHud_Paint(frame+6*stride+80,stride,progress,progress,alpha);
    else {
        uint32_t *panel=frame+6*stride+70;
        PsHud_Target(panel,stride,target,alpha);
        PsHud_Paint(panel+20,stride,level,0,alpha);
    }
}

void PsLed_ShowVolume(unsigned volume) {
    taskENTER_CRITICAL();
    hud_active=1;
    hud_tick=xTaskGetTickCount();
    hud_volume=volume;
    hud_target=PsSettings_Target(PsSettings_Output());
    ++volume_events;
    taskEXIT_CRITICAL();
    if(owner) xTaskNotifyGive(owner);
}

static uint32_t checksum(const Settings *p) {
    const uint8_t *bytes = (const uint8_t *)p;
    uint32_t hash = 2166136261U;
    for (unsigned i = 0; i < offsetof(Settings, checksum); ++i)
        hash = (hash ^ bytes[i]) * 16777619U;
    return hash;
}

static void change(uint8_t *field, unsigned value) {
    taskENTER_CRITICAL();
    if (*field != value) {
        *field = value;
        dirty = 1;
        changed_at = xTaskGetTickCount();
    }
    taskEXIT_CRITICAL();
}

static unsigned loaded, pending_apply, conflict;
static Settings from_card;

unsigned PsSettings_Conflict(void) {
    return conflict && loaded==PsMedia_Epoch() && PsMedia_Present();
}
void PsSettings_Resolve(unsigned use_card) {
    taskENTER_CRITICAL();
    if (PsSettings_Conflict()) {
        if (use_card) {
            prefs=from_card;
            dirty=0;
            pending_apply=1;
        } else changed_at=xTaskGetTickCount();
        conflict=0;
    }
    taskEXIT_CRITICAL();
}
unsigned PsSettings_TakeUpdate(void) {
    taskENTER_CRITICAL();
    unsigned changed=pending_apply;
    pending_apply=0;
    taskEXIT_CRITICAL();
    return changed;
}

unsigned PsSettings_Init(void) {
    unsigned epoch=PsMedia_Epoch();
    if (loaded==epoch) return prefs.volume;
    Settings s;
    PsFatFsStorageReadResult out = {0};
    if (PsFatFsStorage_ReadFileToMemory(SETTINGS_PATH, (UINTPTR)&s, sizeof(s), &out) == XST_SUCCESS &&
        out.bytes_loaded == sizeof(s) && !memcmp(s.magic, prefs.magic, 4) &&
        s.checksum == checksum(&s) && s.mode < PS_LED_COUNT &&
        s.brightness >= 25 && s.brightness <= 100 && !(s.brightness % 25) &&
        (s.display < 4 || s.display == 255) && s.volume <= 100 && PsAudioFlagsValid(s.audio_flags) &&
        s.reserved[0]<=1 && s.reserved[1]<=100 &&
        (s.reserved[2]==0xa6 || s.reserved[2]==0xa7)) {
        taskENTER_CRITICAL();
        if (epoch==PsMedia_Epoch()) {
            loaded=epoch;
            config_fault=0;
            conflict=dirty && memcmp(&prefs,&s,offsetof(Settings,checksum));
            if (conflict) from_card=s;
            else {
                prefs=s;
                pending_apply=1;
                dirty=0;
            }
        }
        taskEXIT_CRITICAL();
    } else if (out.fs_result==FR_NO_FILE || out.fs_result==FR_NO_PATH) {
        taskENTER_CRITICAL();
        loaded=epoch;
        conflict=config_fault=0;
        taskEXIT_CRITICAL();
    } else {
        config_fault=1;
        PsLog_Event("led", PS_LOG_WARN, "[SETTINGS] using volatile defaults\r\n");
    }
    if (prefs.mode != PS_LED_OFF)
        led_write(BASE, (1U << 15) | 1U);
    return prefs.volume;
}

/* Auto-resume is the default for new v2 settings. */
unsigned PsSettings_AutoResume(void) { return prefs.reserved[2]==0xa7; }
void PsSettings_SetAutoResume(unsigned enabled) {
    if (enabled<=1U) change(&prefs.reserved[2], enabled ? 0xa7 : 0xa6);
}
unsigned PsSettings_Display(void) { return prefs.display; }
/* The first reserved byte was zero in English-default settings files.
 * Keep the existing checksum, record size and SD writer. */
unsigned PsSettings_Language(void) { return prefs.reserved[0]; }
void PsSettings_SetLanguage(unsigned zh) {
    if (zh <= 1) change(&prefs.reserved[0], zh);
}
void PsSettings_SetDisplay(unsigned mode) {
    if (mode < 4 || mode == 255) change(&prefs.display, mode);
}
unsigned PsSettings_Output(void) { return prefs.audio_flags & 3U; }
unsigned PsSettings_Target(unsigned route) { return PsAudioKeys(route,prefs.audio_flags); }
void PsSettings_SetTarget(unsigned path) {
    if(path<2) change(&prefs.audio_flags,(prefs.audio_flags & ~4U) | (path<<2));
}
unsigned PsSettings_Mute(unsigned path) {
    return path<2 ? (prefs.audio_flags >> (3+path)) & 1U : 1U;
}
void PsSettings_SetMute(unsigned path,unsigned mute) {
    if(path<2 && mute<2) change(&prefs.audio_flags,
        (prefs.audio_flags & ~(8U<<path)) | (mute<<(3+path)));
}
unsigned PsSettings_Volume(unsigned path) {
    return path==PS_APP_AUDIO_PATH_HDMI ? prefs.reserved[1] : prefs.volume;
}
void PsSettings_SetVolume(unsigned path, unsigned percent) {
    if(percent<=100)
        change(path==PS_APP_AUDIO_PATH_HDMI ? &prefs.reserved[1] : &prefs.volume,percent);
}
void PsSettings_AudioPath(unsigned path) { if(path<=2) change(&prefs.audio_flags,(prefs.audio_flags & ~3U) | path); }
const char *PsLed_ModeName(void) { return names[prefs.mode]; }
unsigned PsLed_Brightness(void) { return prefs.brightness; }
void PsLed_NextMode(void) { change(&prefs.mode, (prefs.mode + 1U) % PS_LED_COUNT); }
void PsLed_Adjust(int direction) {
    int level = prefs.brightness + direction * 25;
    if (level >= 25 && level <= 100) change(&prefs.brightness, level);
}

void PsLed_SaveBegin(void) {
    taskENTER_CRITICAL();
    save_started = xTaskGetTickCount();
    cart = CART_WRITE;
    test_active = 0;
    taskEXIT_CRITICAL();
    if (owner) xTaskNotifyGive(owner);
}
void PsLed_SaveEnd(unsigned ok) {
    taskENTER_CRITICAL();
    save_done = xTaskGetTickCount();
    cart = ok ? CART_OK : CART_FAILURE;
    taskEXIT_CRITICAL();
    if (owner) xTaskNotifyGive(owner);
}

unsigned PsLed_Command(const char *cmd) {
    if (strcmp(cmd, "led") && strncmp(cmd, "led ", 4)) return 0;
    unsigned ok = !strcmp(cmd, "led status") || !strcmp(cmd, "led");
    if (!strcmp(cmd,"led intro")) {
        taskENTER_CRITICAL();
        ok=owner && prefs.mode!=PS_LED_OFF && !test_active && cart==CART_IDLE && !config_fault;
        if(ok) {
            intro_start=xTaskGetTickCount();
            intro=1;
            intro_seen=intro_changes=0;
        }
        taskEXIT_CRITICAL();
    } else if (!strcmp(cmd, "led test") || !strcmp(cmd, "led auto")) {
        taskENTER_CRITICAL();
        intro=0;
        test_start = xTaskGetTickCount();
        test_active = !strcmp(cmd, "led test") && cart == CART_IDLE && !config_fault;
        ok = test_active || !strcmp(cmd, "led auto");
        taskEXIT_CRITICAL();
    } else if (!strncmp(cmd, "led mode ", 9)) {
        for (unsigned i = 0; i < PS_LED_COUNT; ++i)
            if (!strcmp(cmd + 9, names[i])) {
                change(&prefs.mode, i);
                test_active = 0;
                ok = 1;
            }
    } else if (!strncmp(cmd, "led brightness ", 15)) {
        const char *levels[] = {"25", "50", "75", "100"};
        for (unsigned i = 0; i < 4; ++i)
            if (!strcmp(cmd + 15, levels[i])) {
                change(&prefs.brightness, 25 * (i + 1));
                ok = 1;
            }
    }
    PsLog_Printf("[LED] %s mode=%s brightness=%u cart=%u cfg_error=%u test=%u control=%08x status=%08x\r\n",
        ok ? "OK" : "INVALID_OR_BUSY", PsLed_ModeName(), PsLed_Brightness(), cart,
        config_fault, test_active, control, led_status(BASE));
    if (!strcmp(cmd,"led intro") || !strcmp(cmd,"led status"))
        PsLog_Printf("[INTRO] active=%u duration_ms=%u changes=%u channels=%03x\r\n",
                     intro,PS_LED_INTRO_MS,intro_changes,intro_seen);
    if (!strcmp(cmd,"led status"))
        PsLog_Printf("[VOLUME] events=%u percent=%u hud=%u exit=%u\r\n",
                     volume_events,prefs.volume,(unsigned)hud_volume_frames,(unsigned)hud_exit_frames);
    if (!strcmp(cmd,"led status")) {
        taskENTER_CRITICAL();
        PsDisplayLed d = display_status;
        taskEXIT_CRITICAL();
        PsLog_Printf("[DISPLAY] state=%s generation=%u event=%u\r\n",
            d.initialized ? phase_names[d.phase] : "init", d.generation, d.event);
    }
    return ok ? 1U : 2U;
}

/* Serialize settings through the existing FatFs owner. Never call it inside a
 * critical section or the input, video presentation or save service loop. */
static void persist(void) {
    Settings copy;
    PsFatFsStorageWriteResult out = {0};
    taskENTER_CRITICAL();
    if (!dirty || conflict || !PsMedia_Present() || loaded!=PsMedia_Epoch() || cart == CART_WRITE ||
        (xTaskGetTickCount() - changed_at) < PsAppTime_MsToTicksCeil(2000)) {
        taskEXIT_CRITICAL();
        return;
    }
    unsigned save_epoch=loaded;
    copy = prefs;
    dirty = 0;
    taskEXIT_CRITICAL();
    copy.checksum = checksum(&copy);
    if (copy.mode != PS_LED_OFF) led_write(BASE, (control & 0x1fffffU) | (2U << 21) | (1U << 24));
    config_fault = PsFatFsStorage_EnsureDirectory("0:/GBA")!=XST_SUCCESS ||
        PsFatFsStorage_EnsureDirectory("0:/GBA/config")!=XST_SUCCESS ||
        save_epoch!=PsMedia_Epoch() ||
        PsFatFsStorage_WriteMemoryToFile(SETTINGS_PATH, (UINTPTR)&copy,
        sizeof(copy), &out) != XST_SUCCESS;
    if (config_fault) {
        taskENTER_CRITICAL();
        dirty=1;
        loaded=0;
        taskEXIT_CRITICAL();
    }
    if (config_fault) PsLog_Event("led", PS_LOG_WARN, "[SETTINGS] update failed\r\n");
    control = ~0U;
}

void PsLed_Task(void *arg) {
    PsAppRuntimeContext *ctx = arg;
    PsLedView v = {0};
    TickType_t volume_tick = 0;
    unsigned previous = prefs.volume, show = 0, seen = 0;
    owner = xTaskGetCurrentTaskHandle();
    intro_start=xTaskGetTickCount();
    intro=prefs.mode!=PS_LED_OFF && !config_fault;
    control = ~0U;
    for (;;) {
        taskENTER_CRITICAL();
        TickType_t now = xTaskGetTickCount();
        unsigned volume = ctx->audio->volume;
        unsigned events = volume_events;
        v.exit_progress=(now-exit_tick)<PsAppTime_MsToTicksCeil(180)?exit_progress:0;
        unsigned muted = ctx->audio->mute;
        v.mode = prefs.mode;
        v.brightness = prefs.brightness;
        v.ms = PsAppTime_TicksToMsFloor(now);
        v.frames = ctx->video->display_frame_change_count;
        PsDisplayPhase phase = display_phase(ctx->hdmi);
        v.video_ok = phase == DISPLAY_READY;
        v.loading = ctx->rom->is_loading || ctx->ui->mode == PS_APP_UI_MODE_LOADING;
        v.game = ctx->ui->mode == PS_APP_UI_MODE_GAME;
        unsigned done = ctx->rom->load_bytes_done, total = ctx->rom->load_total_bytes;
        if (cart == CART_OK && now - save_done >= PsAppTime_MsToTicksCeil(400)) cart = CART_IDLE;
        v.cart = config_fault && cart != CART_WRITE ? CART_FAILURE : cart;
        /* Stretch fast transactions so the amber pulse remains visible.
         * Errors bypass this hold and are latched until a successful retry. */
        if (v.cart == CART_OK && now - save_started < PsAppTime_MsToTicksCeil(120))
            v.cart = CART_WRITE;
        v.test = test_active ? PsAppTime_TicksToMsFloor(now - test_start) / 300 : 10;
        if (v.test >= 10 || v.loading) { test_active = 0; v.test = 10; }
        unsigned age=PsAppTime_TicksToMsFloor(now-intro_start);
        if (age>=PS_LED_INTRO_MS || v.test<10 || v.game || v.loading ||
            v.mode==PS_LED_OFF || v.cart!=CART_IDLE) intro=0;
        unsigned animate = v.mode != PS_LED_OFF && v.mode != PS_LED_DIAGNOSTIC &&
            v.test >= 10 && (!intro || ctx->hdmi->hpd_fall_count);
        PsLed_UpdateDisplay(&v.display, v.ms, ctx->hdmi->sink_generation, phase, animate);
        display_status = v.display;
        if (v.display.event || phase == DISPLAY_FAILED) intro = 0;
        taskEXIT_CRITICAL();
        v.progress = total && done <= total ? (unsigned)((uint64_t)done * 100 / total) : 101;
        if (previous != volume || seen != events) {
            seen = events;
            previous = volume;
            volume_tick = now;
            show = 1;
            // The audio owner saves the correct output before signalling us.
        }
        if (now - volume_tick >= PsAppTime_MsToTicksCeil(1500)) show = 0;
        v.volume_bar = show;
        v.volume = muted ? 0 : volume;
        unsigned sample = PsGbaRegs_Read(ctx->regs, GBA_REG_DEBUG_AUDIO_STATUS);
        v.audio_ok = !(sample & 31);
        v.level = !v.volume || !v.game ? 0 :
            PsLed_Envelope(v.level, (sample >> 16) * v.volume / 100);
        if(show) intro=0;
        uint32_t word = intro ? PsLed_Intro(&v,age) : PsLed_Render(&v);
        if (word != control) {
            led_write(BASE, word);
            if (intro) {
                intro_changes++;
                for(unsigned i=0;i<10;i++)
                    if((word>>(3*i))&7) intro_seen|=1U<<i;
            }
            control = word;
        }
        if (!v.loading) persist();
        (void)ulTaskNotifyTake(pdTRUE, PsAppTime_MsToTicksCeil(20));
    }
}
