"""Exercise production frame stop logic against asynchronous MM2S and sink events."""
from pathlib import Path
import subprocess
import tempfile
import unittest


SOURCE = Path(__file__).resolve().parents[2] / "src/ps/app/src/Video/Src/ps_app_video.c"

MODEL = r"""
#include <stdio.h>
#include <assert.h>
#include <limits.h>
typedef unsigned u32, u8, TickType_t, UINTPTR;
typedef int XStatus;
typedef struct { unsigned BaseAddr; } Dma;
typedef struct { int is_ready, stream_enabled, video_cfg_gpio_ready, video_cfg_gpio; Dma vdma; } Device;
typedef struct { Device *vdma; } PsAppVideoContext;
enum { XST_SUCCESS, XST_INVALID_PARAM, XST_FAILURE, XST_TIMEOUT };
enum { XAXIVDMA_TX_OFFSET=0, XAXIVDMA_CR_OFFSET=0, XAXIVDMA_READ=0,
       XAXIVDMA_CR_RUNSTOP_MASK=1, XAXIVDMA_SR_HALTED_MASK=1,
       taskSCHEDULER_RUNNING=1 };
enum { NORMAL, NO_SYNC, NO_IRQ, NO_EOL, NO_DRAIN, NO_HALT, LATE_WAKE };
static unsigned period, tail, us, ticks, cr, halt_at, end_at, fault, scaled, critical, restarted;
static volatile u32 s_ps_app_video_vdma_frame_irq_count;
#define PsAppVideo_IsCoreContextValid(c) ((c) != NULL)
#define xTaskGetSchedulerState() 1
#define xTaskGetTickCount() (ticks - 4U) /* include wrap */
#define PsAppTime_MsToTicksCeil(ms) (((ms)+9)/10)
#define taskENTER_CRITICAL() assert(++critical==1)
#define taskEXIT_CRITICAL() assert(critical--==1)
#define PsLog_Event(...) assert(!critical)
#define XAxiVdma_IntrClear(...) assert(critical)
#define XAxiVdma_ReadReg(...) cr
#define XAxiVdma_WriteReg(base,off,value) set_control(value)
#define XAxiVdma_GetStatus(...) (!(cr & 1))
#define XAxiVdma_CurrFrameStore(...) 0U
#define XGpio_DiscreteRead(...) route()
static int PsAppVideo_RestartCurrentFrameLocked(PsAppVideoContext *ctx) {
    ++restarted;
    return XST_SUCCESS;
}
static void set_control(unsigned value) {
    cr=value;
    if (value & PS_APP_VDMA_FRAME_COUNT_ENABLE_MASK) {
        assert(critical && halt_at==UINT_MAX);
        end_at=((us+tail)/period+1)*period;
        halt_at=end_at-tail;
    }
}
static void vTaskDelay(unsigned n) {
    assert(!critical && n==1 && ticks<25);
    if (fault==LATE_WAKE && !ticks) n=3;
    ticks+=n;
    us+=n*10000;
    if (us>=halt_at && (cr&1) && fault!=NO_HALT) {
        cr&=~1U;
        if (fault!=NO_IRQ) ++s_ps_app_video_vdma_frame_irq_count;
    }
}
static unsigned route(void) {
    unsigned accepted=us;
    if (us>=end_at) accepted=end_at-(fault==NO_EOL);
    if (fault==NO_SYNC) accepted=0;
    return (scaled ? PS_APP_VIDEO_ROUTE_GAME_ACTIVE : 0) |
           ((accepted/period&1) ? PS_APP_VIDEO_ROUTE_FRAME_DONE_TOGGLE_MASK : 0) |
           (us<end_at || fault==NO_DRAIN ? PS_APP_VIDEO_ROUTE_DRAIN_MASK : 0);
}
"""

SWEEP = r"""
static int run(unsigned phase, unsigned align, unsigned injection) {
    Device d={1,1,1,0,{0}};
    PsAppVideoContext c={&d};
    ticks=restarted=0;
    cr=1; halt_at=end_at=UINT_MAX; us=phase;
    scaled=align; fault=injection;
    int result=PsAppVideo_StopAtFrameBoundaryLocked(&c);
    assert(!critical && !(cr & PS_APP_VDMA_FRAME_COUNT_ENABLE_MASK));
    if (result==XST_SUCCESS) {
        assert(!restarted && !(cr&1) && end_at!=UINT_MAX && us>=end_at+10000);
    }
    return result;
}
int main(void) {
    unsigned cases=0, aliases=0;
    for (period=16667; period<=33334; period*=2) {
        for (tail=1000;tail<=2400;tail+=700) {
            for (unsigned phase=0;phase<period;phase++) {
                /* Same physical tail, bypass only the alignment as a negative control. */
                int old=run(phase,0,NORMAL);
                if (phase>=period-tail) {
                    assert(old==XST_TIMEOUT && restarted==1);
                    aliases++;
                } else assert(old==XST_SUCCESS);
                assert(run(phase,1,NORMAL)==XST_SUCCESS);
                assert(run(phase,1,LATE_WAKE)==XST_SUCCESS);
                cases++;
            }
        }
    }
    period=16667; tail=1300;
    for (unsigned f=NO_SYNC;f<=NO_HALT;f++) {
        assert(run(0,1,f)==XST_TIMEOUT);
        assert(restarted==(f==NO_EOL || f==NO_DRAIN));
        if (f==NO_SYNC) assert(halt_at==UINT_MAX);
    }
    printf("phases=%u legacy_aliases=%u aligned_failures=0 delayed_failures=0 faults=5\n", cases, aliases);
}
"""


class FrameClose(unittest.TestCase):
    def test_output_boundary(self):
        src = SOURCE.read_text(encoding="utf-8")
        masks = src[src.index("#define PS_APP_VIDEO_FRAME_BOUNDARY_TIMEOUT_MS"):
                    src.index("static u16 s_ps_app_video_capture_shadow")]
        prototypes = src[src.index("static XStatus PsAppVideo_StopAtFrameBoundaryLocked"):
                         src.index("static XStatus PsAppVideo_SetSourceModeLocked")]
        begin = src.index("static XStatus PsAppVideo_StopAtFrameBoundaryLocked(PsAppVideoContext *ctx) {")
        end = src.index("static XStatus PsAppVideo_RestartCurrentFrameLocked(", begin)
        with tempfile.TemporaryDirectory() as work:
            model = Path(work) / "model.c"
            model.write_text(masks + MODEL + prototypes + src[begin:end] + SWEEP, encoding="utf-8")
            exe = model.with_suffix(".exe")
            subprocess.run(["gcc", "-std=c11", "-O2", str(model), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True, timeout=10)
