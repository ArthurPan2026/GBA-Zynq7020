/* Exercise real controller panel navigation with deterministic service snapshots. */
#include "Ui/Inc/ps_app_ui_controller.h"
#include "Ui/Inc/ps_app_ui_locale.h"
#include "Gamepad/pad_service.h"
#include "Input/Inc/ps_xinput_xbox360.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static PadView pad;
static unsigned commands, ticks;
static int chinese;
int PsAppUi_InChinese(void) { return chinese; }

void PadService_Get(PadView *out) { *out = pad; }

int PadService_Command(int cmd, int arg) {
    ++commands;
    switch (cmd) {
    case PAD_LATER:
    case PAD_ACCEPT_DEFAULT:
        assert((uint32_t)arg==pad.generation);
        pad.first_use=0;
        break;
    case PAD_LEARN:
        pad.needs_setup = 0;
        pad.learning = 1;
        pad.step = 0;
        break;
    case PAD_SKIP:
        assert(pad.learning && pad.step >= 6 && pad.step < 10);
        ++pad.step;
        break;
    case PAD_CANCEL:
        pad.learning = 0;
        break;
    case PAD_CONFIRM:
        assert(pad.step == 10);
        pad.learning = 0;
        pad.layout = 2;
        pad.has_custom = 1;
        break;
    case PAD_LAYOUT:
        assert(arg < 2 || pad.has_custom);
        pad.layout = arg;
        break;
    case PAD_RUMBLE: pad.rumble = arg; break;
    case PAD_PAUSE: pad.pause = arg; break;
    case PAD_DEADZONE: pad.deadzone = arg; break;
    case PAD_RESET: pad.layout = pad.pause = 0; break;
    case PAD_CENTER: pad.calibrating=1;break;
    case PAD_RANGE_SAVE: pad.calibrating=0;pad.calibrated=1;break;
    case PAD_EXPORT_PROFILE: case PAD_EXPORT_DIAG: pad.export_state=2;pad.export_kind=cmd;break;
    default: assert(0);
    }
    return 1;
}

/* Text budget only. Actual font metrics need a separate rendering check. */
static void check_text(const char *text, unsigned width, unsigned height) {
    unsigned row = 1, column = 0;
    for (; *text; ++text) {
        if (*text == '\n') {
            ++row;
            column = 0;
        } else if ((unsigned char)*text >= 0x80U) {
            /* UI strings use ASCII and three-byte UTF-8 CJK glyphs. */
            assert(((unsigned char)*text & 0xf0U) == 0xe0U);
            assert(((unsigned char)text[1] & 0xc0U) == 0x80U);
            assert(((unsigned char)text[2] & 0xc0U) == 0x80U);
            assert(chinese);
            text += 2;
            column += 2;
        } else {
            ++column;
        }
        assert(row <= height && column <= width);
    }
}

static int tick(uint16_t pressed, uint16_t board) {
    int ret = PsUiController_Tick(pressed | board, board, 250U * ++ticks);
    const PsUiControllerPage *page = PsUiController_Page();
    check_text(page->body, 38, 5);
    check_text(page->side, 20, 5);
    check_text(page->hint, 61, 1);
    check_text(page->title, 52, 1);
    return ret;
}

static void exercise(void) {
    memset(&pad, 0, sizeof(pad));
    commands = ticks = 0;
    const uint16_t a = PS_XINPUT_BUTTON_MASK_A, b = PS_XINPUT_BUTTON_MASK_B;
    const uint16_t up = PS_XINPUT_BUTTON_MASK_UP, down = PS_XINPUT_BUTTON_MASK_DOWN;
    const uint16_t left = PS_XINPUT_BUTTON_MASK_LEFT, right = PS_XINPUT_BUTTON_MASK_RIGHT;
    const PsUiControllerPage *view = PsUiController_Page();
    PsUiController_Open();
    assert(strstr(view->body, UI_TEXT("No controller", "未连接手柄")));
    assert(tick(0, left) == PS_PAD_CLOSE);
    assert(!PsUiController_AutoSetup());

    pad.connected = 1;
    pad.vid = 0xffff;
    pad.pid = 1;
    pad.first_use=1;
    assert(!PsUiController_AutoSetup());
    pad.reports=1;
    assert(PsUiController_AutoSetup());
    PsUiController_Open();
    assert(strstr(view->title,UI_TEXT("New controller","发现新手柄")));
    assert(tick(a,0)==PS_PAD_DISMISS && !PsUiController_AutoSetup());
    pad.first_use=1;
    PsUiController_Open();
    assert(tick(b,0)==PS_PAD_DISMISS && !PsUiController_AutoSetup());
    commands=0;
    pad.needs_setup = 1;
    memset(pad.name, 'x', sizeof(pad.name));
    pad.name[1] = '\n';
    assert(PsUiController_AutoSetup());
    PsUiController_Open();
    assert(strstr(view->body, UI_TEXT("Step 1", "第 1 步")));
    for (pad.step = 0; pad.step < 6; ++pad.step) {
        tick(b | a | left | right | up, 0);
        /* Raw gamepad presses cannot navigate the UI during learning. */
        assert(pad.learning && commands == 1);
        tick(0, up);
        assert(commands == 1);
    }
    for (int i = 6; i <= 9; ++i) {
        tick(0, up);
        assert(pad.step == i + 1);
    }
    assert(strstr(view->body, UI_TEXT("Mapping complete", "按键学习完成")));
    tick(0, right);
    assert(pad.layout == 2 && !pad.learning);
    tick(a, 0);
    assert(!pad.layout && strstr(view->side, "x?"));
    tick(down, 0);
    tick(a, 0);
    assert(pad.learning);
    tick(0, left);
    assert(!pad.learning);
    tick(down, 0);
    tick(a, 0);
    assert(strstr(view->title, UI_TEXT("Input test", "输入测试")));
    pad.lx = -32768;
    pad.ly = 32767;
    pad.lt = 255;
    pad.rt = 254;
    pad.buttons = b | a | up | down | left | right;
    tick(pad.buttons, 0);
    assert(strstr(view->body, "*B") && strstr(view->side, "-32768"));
    pad.buttons = PS_XINPUT_BUTTON_MASK_START | PS_XINPUT_BUTTON_MASK_BACK;
    tick(pad.buttons, 0);
    assert(strstr(view->body, UI_TEXT("Stick dead zone", "摇杆死区")));
    pad.buttons = 0;
    tick(down, 0);
    for (int i = 0; i < 14; ++i) tick(right, 0);
    assert(pad.deadzone == 50);
    for (int i = 0; i < 14; ++i) tick(left, 0);
    assert(pad.deadzone == 5);
    tick(down, 0);
    tick(a, 0);
    assert(pad.pause);
    tick(down, 0);
    tick(a, 0);
    assert(!pad.rumble);
    pad.capable = 1;
    tick(a, 0);
    assert(pad.rumble);
    tick(down, 0);
    tick(a, 0);
    assert(strstr(view->body, UI_TEXT("Restore default settings", "恢复默认设置")));
    tick(b, 0);
    assert(pad.pause);
    tick(a, 0);
    tick(a, 0);
    assert(!pad.pause);
    tick(down,0);tick(a,0);
    assert(strstr(view->body,"CRC"));
    tick(b,0);
    pad.can_calibrate=1;
    tick(down,0);tick(a,0);tick(a,0);
    assert(pad.calibrating);
    tick(0,right);
    assert(pad.calibrated);
    tick(down,0);tick(a,0);tick(a,0);
    assert(pad.export_kind==PAD_EXPORT_PROFILE && strstr(view->body,"0:/controllers"));
    tick(b,0);tick(down,0);tick(a,0);tick(a,0);
    assert(pad.export_kind==PAD_EXPORT_DIAG && strstr(view->side,"diag.toml"));
    tick(b,0);
    for(int i=0;i<4;i++) tick(up,0);

    /* A replacement with the same IDs cannot inherit a pending reset. */
    tick(a, 0);
    ++pad.generation;
    unsigned previous_commands = commands;
    tick(a, 0);
    assert(commands == previous_commands);
    pad.has_custom = 0;
    pad.layout = 1;
    tick(a, 0);
    assert(pad.layout == 0);
    tick(left, 0);
    assert(pad.layout == 1);
    pad.connected = 0;
    tick(a, 0);
    assert(strstr(view->body, UI_TEXT("No controller", "未连接手柄")));
    printf("PAD_UI_HOST_PASS language=%s ticks=%u commands=%u\n", UI_TEXT("en", "zh"), ticks, commands);
}

int main(void) {
    exercise();
    chinese = 1;
    exercise();
    return 0;
}
