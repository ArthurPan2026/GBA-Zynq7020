"""Run the production SD settings loader against a 16-byte in-memory card."""
from pathlib import Path
import subprocess
import tempfile
import unittest

APP=Path(__file__).resolve().parents[2]/"src/ps/app/src"


class DualSettings(unittest.TestCase):
    def test_legacy_and_round_trip(self):
        source=(APP/"Led/Src/ps_led_service.c").read_text()
        record=source[source.index("typedef struct {"):source.index("static const char *const names")]
        functions=source[source.index("static uint32_t checksum"):source.index("const char *PsLed_ModeName")]
        code=r"""
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "Common/Inc/ps_settings.h"
#include "Common/Inc/ps_app_audio_route_logic.h"
#define taskENTER_CRITICAL()
#define taskEXIT_CRITICAL()
#define xTaskGetTickCount() 1
#define SETTINGS_PATH "card"
#define XST_SUCCESS 0
#define FR_NO_FILE 1
#define PsLog_Event(...) ((void)0)
#define led_write(...) ((void)0)
typedef uintptr_t UINTPTR;
typedef struct { unsigned bytes_loaded,fs_result; } PsFatFsStorageReadResult;
static unsigned changed_at,dirty,config_fault;
""" + record + r"""
static Settings card;
static int PsFatFsStorage_ReadFileToMemory(const char *path,UINTPTR dest,
        unsigned n,PsFatFsStorageReadResult *out) {
    (void)path;
    assert(n==16);
    memcpy((void *)dest,&card,n);
    out->bytes_loaded=n;
    return 0;
}
""" + functions + r"""
static void reboot(void) {
    card=prefs;card.checksum=checksum(&card);
    memset(&prefs,0,sizeof prefs);
    memcpy(prefs.magic,card.magic,4);
    PsSettings_Init();
    assert(!config_fault);
}
int main(void) {
    for(unsigned old=0;old<=1;old++) {
        prefs.audio_flags=old;prefs.volume=60;
        prefs.reserved[0]=1;prefs.reserved[1]=0;prefs.reserved[2]=0xa7;
        reboot();
        assert(PsSettings_Output()==old && PsSettings_Target(old)==old);
        assert(PsSettings_Target(2)==0 && !PsSettings_Mute(0) && !PsSettings_Mute(1));
        assert(PsSettings_Volume(0)==60 && PsSettings_Volume(1)==0);
        PsSettings_AudioPath(2);PsSettings_SetTarget(1);PsSettings_SetMute(0,1);
        PsSettings_SetVolume(1,100);PsSettings_AudioPath(0);
        assert(PsSettings_Target(0)==0);
        PsSettings_SetVolume(0,55);PsSettings_AudioPath(2);
        reboot();
        assert(PsSettings_Output()==2 && PsSettings_Target(2)==1);
        assert(PsSettings_Volume(0)==55 && PsSettings_Volume(1)==100);
        assert(PsSettings_Mute(0) && !PsSettings_Mute(1));
        assert(PsSettings_Language()==1 && PsSettings_AutoResume());
        PsSettings_SetMute(0,0);PsSettings_SetMute(1,1);
        reboot();
        assert(!PsSettings_Mute(0) && PsSettings_Mute(1));
    }
    prefs.reserved[2]=0;reboot();
    assert(PsSettings_Volume(1)==55 && !PsSettings_AutoResume());
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            exe=Path(tmp)/"check"
            subprocess.run(["cc","-std=c11","-Wall","-Werror","-I",APP,"-x","c","-","-o",exe],
                           input=code,text=True,check=True)
            subprocess.run([exe],check=True)
