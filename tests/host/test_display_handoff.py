"""Exercise native geometry and ownership checks from the production UI."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class Handoff(unittest.TestCase):
    def test_boot_resize_and_paused_scanout(self):
        source=(Path(__file__).resolve().parents[2]/"src/ps/app/src/Ui/Src/ps_app_ui.c").read_text()
        start=source.index("static void PsAppUi_RefreshNative(void) {")
        refresh=source[start:source.index("\n}",start)+2]
        start=source.index("    u8 mode_changed = mode !=")
        geometry=source[start:source.index(";",start)+1]
        code=r"""
#include <stddef.h>
#include <assert.h>
#include <stdint.h>
typedef unsigned u32,u8;
typedef struct {unsigned width,height;} PsHdmiVdma,lv_display_t;
typedef struct {int result;} PsAppRomLoadProgressSnapshot;
typedef struct {struct {int paused;} play;} Input;
typedef struct {int loaded;} Rom;
typedef struct {Input *input_ctx; Rom *rom;} Runtime;
typedef struct {PsHdmiVdma *vdma;} Video;
typedef struct {Runtime *runtime; Video *video;} PsAppUiContext;
static struct {
    PsAppUiContext *ctx; lv_display_t *display;
    unsigned present_pending,pause_panel,ui_video_mode,last_frame_us,max_draw_us,missed_deadlines;
} s_ps_app_ui_runtime;
static int owned,locked,frames,submitted;
#define lv_display_get_horizontal_resolution(d) ((d)->width)
#define lv_display_get_vertical_resolution(d) ((d)->height)
#define PsAppUi_GameSourceOwnsScanout(c) owned
#define PsAppUi_OutputCanPresent(c) 1
#define PsAppVideo_SetSourceMode(v,m) 0
#define PsAppVideo_BeginUiRender() (locked++,0)
#define PsAppVideo_EndUiRender() locked--
#define PsAppRomLoadProgress_GetSnapshot(r,p) ((p)->result=1)
#define PS_APP_ROM_LOAD_RESULT_SUCCESS 1
#define PS_APP_VIDEO_MODE_1080P30 2
#define PsAppVideo_GameFrameSubmittedLocked(v) submitted
#define PsAppTime_GetMetUs() 0
#define lv_refr_now(d) frames++
#define PsAppUi_WaitFlush(d) ((void)0)
#define XST_SUCCESS 0
""" + refresh + r"""
static int changed(PsAppUiContext *ctx,lv_display_t *display,u8 mode){
""" + geometry + r"""
    return mode_changed;
}
int main(void){
    Input input={0}; Rom rom={0}; Runtime run={&input,&rom};
    PsHdmiVdma vdma={1920,1080}; Video v={&vdma};
    PsAppUiContext ctx={&run,&v}; lv_display_t display={640,480};
    s_ps_app_ui_runtime.ctx=&ctx;
    s_ps_app_ui_runtime.display=&display;
    s_ps_app_ui_runtime.ui_video_mode=3;
    assert(changed(&ctx,&display,3));
    PsAppUi_RefreshNative(); assert(!frames && !locked);
    display=vdma;
    assert(!changed(&ctx,&display,3) && changed(&ctx,&display,2));
    PsAppUi_RefreshNative(); assert(frames==1 && !locked);
    rom.loaded=1; submitted=1;
    PsAppUi_RefreshNative(); assert(frames==1 && !locked);
    s_ps_app_ui_runtime.pause_panel=1;
    input.play.paused=1; owned=1;
    PsAppUi_RefreshNative(); assert(frames==1 && !locked);
    owned=0;
    PsAppUi_RefreshNative(); assert(frames==2 && !locked);
    input.play.paused=0;
    PsAppUi_RefreshNative(); assert(frames==2 && !locked);
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            exe=Path(tmp)/"handoff"
            subprocess.run(["gcc","-std=c11","-Wall","-Werror","-x","c","-","-o",exe],
                           input=code,text=True,check=True)
            subprocess.run([exe],check=True,timeout=5)
