/* Exercise the real report parser, conditioner and frame publisher. */
#include <assert.h>
#include <string.h>
#include "Input/Inc/ps_app_input.h"
typedef int BaseType_t;
#define pdFALSE 0
#define pdTRUE 1
#define XST_DEVICE_BUSY 21
#define XST_NO_FEATURE 19
#define XST_BUFFER_TOO_SMALL 4
#define XST_NO_DATA 7
#define xSemaphoreCreateMutex() ((void*)1)
#define xQueueCreate(a,b) ((void*)1)
#define xQueueReset(q) 1
#define xSemaphoreGive(x) 1
#define xSemaphoreTake(x,t) 1
#define xQueueSend(q,x,t) 1
#define xQueueSendFromISR(q,x,t) 1
static PsAppInputEvent events[16];
static unsigned head, tail;
static int xQueueReceive(void *q, PsAppInputEvent *out, int t) {
    if (head==tail) return 0;
    *out=events[head++ % 16];
    return 1;
}
#include "Input/Src/ps_app_input.c"
#include "Gamepad/pad_profile.h"
void PadStorage_Start(void) {}
int PadStorage_Post(const PadJob *job) {(void)job;return 0;}
int PadStorage_Result(PadJob *job) {(void)job;return 0;}
TickType_t PsAppTime_MsToTicksCeil(uint32_t ms) { return (ms+9)/10; }
static PsAppInputState state;
static PsAppInputContext ctx={.state=&state};

static void queue_pad(unsigned buttons) {
    assert(tail-head < 16);
    PsAppInputEvent *e=&events[tail++ % 16];
    memset(e,0,sizeof(*e));
    e->type=PS_APP_INPUT_EVENT_INJECT_REPORT;
    e->report_len=20;
    e->data.report[1]=20;
    e->data.report[2]=buttons;
    e->data.report[3]=buttons>>8;
}
static void tick(unsigned n, unsigned frame, unsigned keys) {
    while(n--) PsAppInput_Service(&ctx);
    PsAppInput_PublishFrame(&ctx,frame);
    assert(PsAppInput_GetMappedKeys(&ctx)==keys);
}
int main(void) {
    const unsigned a=PS_XINPUT_BUTTON_MASK_A, b=PS_XINPUT_BUTTON_MASK_B;
    PsAppInput_Init(&ctx);
    queue_pad(0); tick(10,0,0);
    queue_pad(PS_XINPUT_BUTTON_MASK_DOWN); tick(5,0,0);
    queue_pad(0); tick(20,0,0);
    queue_pad(a); tick(5,0,0);
    assert(state.buttons==a && state.frame_press_keys==0);
    queue_pad(0); tick(100,0,0);
    PsAppInput_BeginGame(&ctx);
    tick(1,1,0); tick(1,2,0);

    /* Loading burst and held A must not swallow a new independent B. */
    PsAppInput_EndGame(&ctx);
    queue_pad(b); queue_pad(0); queue_pad(a);
    PsAppInput_BeginGame(&ctx);
    tick(100,1,0);
    queue_pad(a|b); tick(5,2,2);
    queue_pad(a); tick(20,3,0);
    queue_pad(0); queue_pad(a); tick(5,4,1);
    tick(10,5,1);
    queue_pad(0); tick(20,6,0);
    /* An entire press and release between two publications lasts one frame. */
    queue_pad(a); queue_pad(0); tick(1,6,0);
    tick(1,7,1); tick(1,8,0);
    queue_pad(b); tick(4,8,0);
    PsAppInput_EndGame(&ctx);
    tick(1,0,0);
    queue_pad(0); tick(1,0,0);
    PsAppInput_BeginGame(&ctx); tick(1,1,0);

    /* Held stick and trigger do not block an unrelated D-pad direction. */
    queue_pad(0);
    events[(tail-1)%16].data.report[4]=255;
    events[(tail-1)%16].data.report[7]=100;
    PsAppInput_BeginGame(&ctx); tick(20,1,0);
    queue_pad(PS_XINPUT_BUTTON_MASK_DOWN);
    events[(tail-1)%16].data.report[4]=255;
    events[(tail-1)%16].data.report[7]=100;
    tick(4,2,128);
    queue_pad(0); tick(20,3,0);
    const unsigned y=PS_XINPUT_BUTTON_MASK_Y, start=PS_XINPUT_BUTTON_MASK_START;
    queue_pad(y|1); tick(12,4,0); assert(state.shortcut==1);
    queue_pad(1); tick(12,5,0); assert(!state.shortcut);
    queue_pad(0);queue_pad(y|2);tick(10,6,0);assert(state.shortcut==2);
    queue_pad(y);tick(4,7,0);assert(!state.shortcut);
    queue_pad(y|start);tick(4,8,0);assert(state.shortcut==4);
    unsigned epoch=state.shortcut_epoch;
    queue_pad(y);queue_pad(y|start);tick(4,9,0);
    assert(state.shortcut==4 && state.shortcut_epoch!=epoch);
    queue_pad(start);tick(5,10,0);assert(!state.shortcut);
    queue_pad(0);queue_pad(start);tick(5,11,8);
    queue_pad(0);tick(20,12,0);
    queue_pad(y);events[(tail-1)%16].data.report[9]=100;
    tick(2,13,0);assert(state.shortcut==1);
    queue_pad(0);tick(5,14,0);
    queue_pad(start|PS_XINPUT_BUTTON_MASK_BACK);tick(5,15,12);
    assert(state.shortcut==8);
    queue_pad(0);tick(20,16,0);

    PsAppInput_EndGame(&ctx);
    PsAppInput_ApplyUsbDetached(&ctx,ctx.active_device_generation);
    /* Three test sessions must not consume any physical USB generations. */
    for(int i=0;i<2;i++) {
        queue_pad(0);tick(1,0,0);
        PsAppInput_ApplyUsbDetached(&ctx,ctx.active_device_generation);
    }
    assert(ctx.active_device_generation==3 && !ctx.physical_generation);
    PsAppInputUsbDeviceInfo sw={.vendor_id=0x057e,.product_id=0x2009,.device_generation=1,
        .interface_class=3,.ep_in_addr=0x81,.ep_out_addr=1};
    assert(PsAppInput_ApplyUsbAttached(&ctx,&sw)==XST_SUCCESS);
    assert(PsAppInput_ApplyUsbAttached(&ctx,&sw)==XST_FAILURE);
    assert(ctx.active_device_generation==1 && state.active);
    queue_pad(b);tick(1,0,0);
    assert(!state.buttons && !ctx.active_device.synthetic);
    u8 report[13]={0x30,0,0,8,0,0,0,8,128,0,8,128,0};
    assert(PsAppInput_UpdateFromReport(&ctx,ctx.active_device_generation,report,sizeof report)==XST_SUCCESS);
    assert(state.buttons==a);
    PsAppInput_BeginGame(&ctx); tick(20,1,0);
    report[3]=0;
    assert(PsAppInput_UpdateFromReport(&ctx,ctx.active_device_generation,report,sizeof report)==XST_SUCCESS);
    report[3]=8;
    assert(PsAppInput_UpdateFromReport(&ctx,ctx.active_device_generation,report,sizeof report)==XST_SUCCESS);
    tick(4,2,1);
    PsAppInput_ApplyUsbDetached(&ctx,ctx.active_device_generation);
    tick(1,3,0);
    assert(!ctx.blocked_sources);
    return 0;
}
