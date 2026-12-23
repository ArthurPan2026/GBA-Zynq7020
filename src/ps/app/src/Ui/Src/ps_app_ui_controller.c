#include "Ui/Inc/ps_app_ui_controller.h"
#include "Ui/Inc/ps_app_ui_locale.h"

#include <stdio.h>
#include <string.h>

#include "Gamepad/pad_service.h"
#include "Input/Inc/ps_xinput_xbox360.h"

enum { ROW_LAYOUT, ROW_LEARN, ROW_TEST, ROW_ZONE, ROW_LOSS, ROW_RUMBLE, ROW_RESET, ROW_INFO, ROW_CAL, ROW_PROFILE, ROW_DIAG, ROW_COUNT };
enum { OPTIONS, TEST, RESET_CHECK, INFO, CAL, EXPORT_CHECK, EXPORT_RESULT };

static struct {
    PsUiControllerPage page;
    unsigned row;
    unsigned mode;
    const char *notice;
    uint32_t last_update, generation;
    uint16_t vid, pid;
    uint8_t connected, learning, step;
} panel;

static void RenderOptions(PsUiControllerPage *page, const PadView *pad)
{
    const char *const layouts[] = { UI_TEXT("Classic", "经典"), UI_TEXT("Letters", "字母"), UI_TEXT("Custom", "自定义") };
    const char *const titles[] = {
        UI_TEXT("Layout", "按键布局"), UI_TEXT("Map buttons", "按键学习"), UI_TEXT("Input test", "输入测试"), UI_TEXT("Stick dead zone", "摇杆死区"),
        UI_TEXT("Confirm resume", "重连后确认继续"), UI_TEXT("Rumble", "震动"), UI_TEXT("Restore defaults", "恢复默认设置"),
        UI_TEXT("Device details", "设备信息"), UI_TEXT("Calibrate stick", "摇杆校准"),
        UI_TEXT("Export profile", "导出配置"), UI_TEXT("Export diagnostics", "导出诊断数据")
    };
    const char *const help[] = {
        UI_TEXT("Left/Right or A Change layout", "左右或 A 切换布局"), UI_TEXT("A Map buttons", "A 开始学习"), UI_TEXT("A View live inputs", "A 查看实时输入"),
        UI_TEXT("Left/Right Adjust by 5%", "左右调节 5%"), UI_TEXT("A Require A after reconnect", "重连后按 A 并松开继续"),
        UI_TEXT("A Toggle rumble", "A 切换震动"), UI_TEXT("A Review reset", "A 查看重置选项"),
        UI_TEXT("A View USB details", "A 查看 USB 信息"), UI_TEXT("A Calibrate left stick", "A 校准左摇杆"),
        UI_TEXT("A Export settings", "A 导出按键配置"), UI_TEXT("A Review data", "A 查看导出内容")
    };
    char zone[12];
    (void)snprintf(zone, sizeof(zone), "%u%%", (unsigned)pad->deadzone);
    const char *const values[] = {
        pad->layout < 3U ? layouts[pad->layout] : UI_TEXT("Auto", "自动"), "", "", zone,
        pad->pause ? UI_TEXT("On", "开") : UI_TEXT("Off", "关"), pad->capable ? (pad->rumble ? UI_TEXT("On", "开") : UI_TEXT("Off", "关")) : UI_TEXT("N/A", "不可用"), "", "",
        pad->calibrated ? UI_TEXT("Set", "已校准") : "", "", ""
    };
    /* Five lines fit the low-resolution panel at the font's native line height. */
    unsigned first = panel.row < 5U ? 0U : panel.row - 4U;
    (void)snprintf(page->title, sizeof(page->title), UI_TEXT("Controller    %u / %u", "手柄    %u / %u"),
                   panel.row + 1U, (unsigned)ROW_COUNT);
    for (unsigned i = first; i < first + 5U; ++i) {
        size_t used = strlen(page->body);
        /* Fusion Pixel takes two Latin cells per CJK glyph. printf counts
         * its three UTF-8 bytes, so add one byte per translated character. */
        int width = 17;
        for (const unsigned char *p = (const unsigned char *)titles[i]; *p; ++p)
            if ((*p & 0xF0U) == 0xE0U) ++width;
        (void)snprintf(page->body + used, sizeof(page->body) - used,
                       "%s%c %-*s %s", i == first ? "" : "\n",
                       i == panel.row ? '>' : ' ', width, titles[i], values[i]);
    }
    /* USB-supplied text must not inject controls or wrap over the footer. */
    char name[21] = {0};
    for (size_t i = 0U; i < sizeof(name) - 1U && pad->name[i]; ++i) {
        unsigned char c = (unsigned char)pad->name[i];
        name[i] = (c >= 32U && c <= 126U) ? (char)c : '?';
    }
    const char *display = name;
    if (!strncmp(name, "switch-hid-", 11)) display = "Switch HID";
    else if (!strncmp(name, "8bitdo-xinput", 13)) display = "8BitDo XInput";
    else if (!strncmp(name, "8bitdo-hid", 10)) display = "8BitDo HID";
    else if (!strcmp(name, "generic-xinput")) display = "XInput";
    else if (!name[0] || !strcmp(name, "Legacy")) display = UI_TEXT("USB gamepad", "USB 手柄");
    (void)snprintf(page->side, sizeof(page->side), "%s\n%04X / %04X\n\n%s",
                   display, (unsigned)pad->vid, (unsigned)pad->pid,
                   pad->dirty ? UI_TEXT("Not saved", "待保存") : (pad->saved ? UI_TEXT("Saved", "已保存") : UI_TEXT("Default", "默认设置")));
    const char *tip = panel.notice ? panel.notice : help[panel.row];
    if (panel.row == ROW_RUMBLE && !pad->capable) tip = UI_TEXT("Rumble unavailable", "此手柄不支持震动");
    (void)snprintf(page->hint, sizeof(page->hint), UI_TEXT("Up/Down Select   %s   B Back", "上下选择   %s   B 返回"), tip);
}

static void RenderLearning(PsUiControllerPage *page, const PadView *pad)
{
    const char *const names[] = {
        UI_TEXT("Up", "上"), UI_TEXT("Down", "下"), UI_TEXT("Left", "左"), UI_TEXT("Right", "右"), "A", "B", "L", "R", "START", "SELECT"
    };
    (void)snprintf(page->title, sizeof(page->title), UI_TEXT("Controller / Map buttons", "手柄 / 按键学习"));
    if (pad->step < 10U) {
        (void)snprintf(page->body, sizeof(page->body),
                       UI_TEXT("Step %u / 10\n\nPress and release   [ %s ]", "第 %u 步，共 10 步\n\n请按下并松开   [ %s ]"),
                       (unsigned)pad->step + 1U, names[pad->step]);
        (void)snprintf(page->side, sizeof(page->side), UI_TEXT("GBA buttons\n\nOne input\nat a time", "GBA 按键\n\n每次只按一个键"));
        (void)snprintf(page->hint, sizeof(page->hint), UI_TEXT("%sBTN3 Cancel", "%sBTN3 取消"),
                       pad->step >= 6U ? UI_TEXT("BTN2 Skip    ", "BTN2 跳过    ") : "");
    } else {
        (void)snprintf(page->body, sizeof(page->body),
                       UI_TEXT("Mapping complete\n\nSTART or BTN0   Save\nSELECT or BTN3  Cancel", "按键学习完成\n\nSTART 或 BTN0   保存\nSELECT 或 BTN3  取消"));
        (void)snprintf(page->side, sizeof(page->side), UI_TEXT("Board buttons\n\nBTN0  Save\nBTN3  Cancel", "板载按键\n\nBTN0  保存\nBTN3  取消"));
        (void)snprintf(page->hint, sizeof(page->hint), UI_TEXT("Release all buttons before confirming", "确认前请先松开所有按键"));
    }
}

static void RenderTest(PsUiControllerPage *page, const PadView *pad)
{
    const struct { uint16_t mask; const char *label; } keys[] = {
        { PS_XINPUT_BUTTON_MASK_UP, UI_TEXT("Up", "上") }, { PS_XINPUT_BUTTON_MASK_DOWN, UI_TEXT("Down", "下") },
        { PS_XINPUT_BUTTON_MASK_LEFT, UI_TEXT("Left", "左") }, { PS_XINPUT_BUTTON_MASK_RIGHT, UI_TEXT("Right", "右") },
        { PS_XINPUT_BUTTON_MASK_A, "A" }, { PS_XINPUT_BUTTON_MASK_B, "B" },
        { PS_XINPUT_BUTTON_MASK_X, "X" }, { PS_XINPUT_BUTTON_MASK_Y, "Y" },
        { PS_XINPUT_BUTTON_MASK_LB, "LB" }, { PS_XINPUT_BUTTON_MASK_RB, "RB" },
        { PS_XINPUT_BUTTON_MASK_L3, "L3" }, { PS_XINPUT_BUTTON_MASK_R3, "R3" },
        { PS_XINPUT_BUTTON_MASK_BACK, "SELECT" }, { PS_XINPUT_BUTTON_MASK_START, "START" },
        { PS_XINPUT_BUTTON_MASK_GUIDE, "HOME" }
    };
    (void)snprintf(page->title, sizeof(page->title), UI_TEXT("Controller / Input test", "手柄 / 输入测试"));
    for (unsigned i = 0U; i < sizeof(keys) / sizeof(keys[0]); ++i) {
        size_t used = strlen(page->body);
        (void)snprintf(page->body + used, sizeof(page->body) - used, "%s%c%s  ",
                       (i && i % 4U == 0U) ? "\n" : "",
                       (pad->buttons & keys[i].mask) ? '*' : ' ', keys[i].label);
    }
    (void)snprintf(page->side, sizeof(page->side),
                   "LX %6d\nLY %6d\nRX %6d\nRY %6d\nLT %3u   RT %3u",
                   (int)pad->lx, (int)pad->ly, (int)pad->rx, (int)pad->ry,
                   (unsigned)pad->lt, (unsigned)pad->rt);
    (void)snprintf(page->hint, sizeof(page->hint), UI_TEXT("* Pressed     START + SELECT or BTN3 Back", "* 已按下     START + SELECT 或 BTN3 返回"));
}

static int Refresh(const PadView *pad)
{
    PsUiControllerPage next = {0};
    if (!pad->connected) {
        (void)snprintf(next.title, sizeof(next.title), UI_TEXT("Controller", "手柄"));
        (void)snprintf(next.body, sizeof(next.body), UI_TEXT("No controller\n\nConnect a USB gamepad", "未连接手柄\n\n请连接 USB 手柄"));
        (void)snprintf(next.side, sizeof(next.side), UI_TEXT("USB host\n\nWaiting", "USB 主机\n\n等待连接"));
        (void)snprintf(next.hint, sizeof(next.hint), UI_TEXT("B or BTN3 Back", "B 或 BTN3 返回"));
    } else if (pad->first_use) {
        snprintf(next.title,sizeof next.title,UI_TEXT("New controller","发现新手柄"));
        snprintf(next.body,sizeof next.body,UI_TEXT("USB %04X:%04X\n\nUse the detected layout?","USB %04X:%04X\n\n使用识别到的按键布局吗？"),pad->vid,pad->pid);
        snprintf(next.side,sizeof next.side,UI_TEXT("No SD?\nSession only","没有 SD 卡时\n仅本次有效"));
        snprintf(next.hint,sizeof next.hint,UI_TEXT("A Use   X Map buttons   B Later","A 使用   X 配置按键   B 稍后"));
    } else if (pad->learning) {
        RenderLearning(&next, pad);
    } else if (panel.mode == TEST) {
        RenderTest(&next, pad);
    } else if (panel.mode == INFO) {
        const char *sources[]={UI_TEXT("Default","默认"),UI_TEXT("User","用户配置"),
                               UI_TEXT("SD database","SD 数据库"),UI_TEXT("Built-in","内置数据库")};
        snprintf(next.title,sizeof next.title,UI_TEXT("Controller / Device details","手柄 / 设备信息"));
        snprintf(next.body,sizeof next.body,
                 UI_TEXT("USB %04X:%04X   IF %u\nCRC %08X\nOK %u  Err %u\nCenter %d / %d\nProfile  %s",
                         "USB %04X:%04X   接口 %u\nCRC %08X\n报告 %u   错误 %u\n中心 %d / %d\n来源  %s"),
                 pad->vid,pad->pid,pad->interface_number,(unsigned)pad->crc,
                 (unsigned)pad->reports,(unsigned)pad->rejected,pad->center[0],pad->center[1],
                 sources[pad->source<4?pad->source:0]);
        snprintf(next.side,sizeof next.side,UI_TEXT("In game\nY + Up / Down\nVolume\nY + START  1.5 s\nReturn to menu",
                 "游戏内\nY + 上下调音量\nY + START\n按住 1.5 秒\n返回菜单"));
        snprintf(next.hint,sizeof next.hint,UI_TEXT("B Back","B 返回"));
    } else if (panel.mode == CAL) {
        snprintf(next.title,sizeof next.title,UI_TEXT("Controller / Left stick","手柄 / 左摇杆"));
        if(!pad->calibrating) {
            snprintf(next.body,sizeof next.body,UI_TEXT("Release the left stick.\n\nA  Set center\nX  Clear calibration",
                "请松开左摇杆。\n\nA  记录中心\nX  清除校准"));
        } else {
            snprintf(next.body,sizeof next.body,UI_TEXT("Rotate to the outer edge.\nReturn to center.\n\nLeft %c  Right %c  Up %c  Down %c",
                "请沿外圈转动一周，再松开摇杆。\n\n左 %c  右 %c  上 %c  下 %c"),
                pad->range_mask&1?'*':'-',pad->range_mask&2?'*':'-',pad->range_mask&4?'*':'-',pad->range_mask&8?'*':'-');
        }
        snprintf(next.side,sizeof next.side,"X  %d\nY  %d",pad->lx,pad->ly);
        snprintf(next.hint,sizeof next.hint,"%s",panel.notice ? panel.notice :
            (pad->calibrating?UI_TEXT("A or BTN0 Save    B or BTN3 Cancel","A 或 BTN0 保存    B 或 BTN3 取消"):
            UI_TEXT("A Start    B Back","A 开始    B 返回")));
    } else if (panel.mode == EXPORT_CHECK || panel.mode == EXPORT_RESULT) {
        snprintf(next.title,sizeof next.title,UI_TEXT("Controller / Export","手柄 / 导出"));
        const char *msg;
        if(panel.mode==EXPORT_CHECK)
            msg=panel.row==ROW_DIAG?
                UI_TEXT("Include USB descriptor, mapping\nand up to 8 input samples?\nReplaces previous export.",
                        "包含 USB 描述符、配置和最多\n8 份输入样本。将覆盖上次导出。"):
                UI_TEXT("Export this mapping to SD?\nReplaces previous export.","导出当前按键配置到 SD 卡？\n将覆盖上次导出。");
        else msg=pad->export_state==2?UI_TEXT("Saved and verified","已保存并校验"):
                 pad->export_state==3?UI_TEXT("Write failed. Check the SD card.","写入失败，请检查 SD 卡。"):
                 UI_TEXT("Writing to SD...","正在写入 SD 卡...");
        snprintf(next.body,sizeof next.body,"%s\n\n0:/controllers/export/",msg);
        snprintf(next.side,sizeof next.side,"%04X:%04X\n%s",pad->vid,pad->pid,
                 panel.row==ROW_DIAG?"*_diag.toml":"*_profile.toml");
        snprintf(next.hint,sizeof next.hint,"%s",panel.notice?panel.notice:
                 (panel.mode==EXPORT_CHECK?UI_TEXT("A Export    B Cancel","A 导出    B 取消"):UI_TEXT("B Back","B 返回")));
    } else if (panel.mode == RESET_CHECK) {
        (void)snprintf(next.title, sizeof(next.title), UI_TEXT("Controller / Reset", "手柄 / 重置"));
        (void)snprintf(next.body, sizeof(next.body), UI_TEXT("Restore default settings?\n\nCustom mapping will be lost.", "恢复默认设置？\n\n自定义按键配置将被清除。"));
        (void)snprintf(next.side, sizeof(next.side), UI_TEXT("Current pad\n%04X / %04X", "当前手柄\n%04X / %04X"),
                       (unsigned)pad->vid, (unsigned)pad->pid);
        (void)snprintf(next.hint, sizeof(next.hint), UI_TEXT("A Reset    B Cancel", "A 重置    B 取消"));
    } else {
        RenderOptions(&next, pad);
    }
    panel.vid = pad->vid;
    panel.pid = pad->pid;
    panel.generation = pad->generation;
    panel.connected = pad->connected;
    panel.learning = pad->learning;
    panel.step = pad->step;
    if (memcmp(&panel.page, &next, sizeof(next)) == 0) return PS_PAD_STAY;
    panel.page = next;
    return PS_PAD_REDRAW;
}

const PsUiControllerPage *PsUiController_Page(void)
{
    return &panel.page;
}

int PsUiController_AutoSetup(void)
{
    PadView pad;
    PadService_Get(&pad);
    return pad.connected && ((pad.first_use && pad.reports) || pad.learning ||
           (pad.needs_setup && PadService_Command(PAD_LEARN, 0)));
}

void PsUiController_Open(void)
{
    PadView pad;
    memset(&panel, 0, sizeof(panel));
    PadService_Get(&pad);
    (void)Refresh(&pad);
}

static void Command(int cmd, int arg)
{
    panel.notice = PadService_Command(cmd, arg) ? NULL : UI_TEXT("Action unavailable", "暂时无法操作");
}

static void Edit(const PadView *pad, uint16_t pressed)
{
    int left = (pressed & PS_XINPUT_BUTTON_MASK_LEFT) != 0U;
    int accept = (pressed & PS_XINPUT_BUTTON_MASK_A) != 0U;
    if (pressed & (PS_XINPUT_BUTTON_MASK_UP | PS_XINPUT_BUTTON_MASK_DOWN)) {
        panel.row = (panel.row + ((pressed & PS_XINPUT_BUTTON_MASK_UP) ?
                     ROW_COUNT - 1U : 1U)) % ROW_COUNT;
        panel.notice = NULL;
    } else if (accept || left || (pressed & PS_XINPUT_BUTTON_MASK_RIGHT)) {
        switch (panel.row) {
        case ROW_LAYOUT: {
            int count = pad->has_custom ? 3 : 2;
            Command(PAD_LAYOUT, (pad->layout + (left ? count - 1 : 1)) % count);
            break;
        }
        case ROW_LEARN:
            if (accept) Command(PAD_LEARN, 0);
            break;
        case ROW_TEST:
            if (accept) panel.mode = TEST;
            break;
        case ROW_ZONE: {
            int value = pad->deadzone + (left ? -5 : 5);
            Command(PAD_DEADZONE, value < 5 ? 5 : value > 50 ? 50 : value);
            break;
        }
        case ROW_LOSS:
            Command(PAD_PAUSE, !pad->pause);
            break;
        case ROW_RUMBLE:
            if (pad->capable) Command(PAD_RUMBLE, !pad->rumble);
            break;
        case ROW_INFO:
            if (accept) panel.mode=INFO;
            break;
        case ROW_CAL:
            if (accept && pad->can_calibrate) panel.mode=CAL;
            else if(accept) panel.notice=UI_TEXT("No X/Y axes","缺少 X/Y 轴");
            break;
        case ROW_PROFILE: case ROW_DIAG:
            if (accept) panel.mode=EXPORT_CHECK;
            break;
        case ROW_RESET:
            if (accept) panel.mode = RESET_CHECK;
            break;
        }
    }
}

int PsUiController_Tick(uint16_t pressed, uint16_t board_pressed, uint32_t now_ms)
{
    PadView pad;
    PadService_Get(&pad);
    uint16_t combo = PS_XINPUT_BUTTON_MASK_START | PS_XINPUT_BUTTON_MASK_BACK;
    if (panel.connected != pad.connected || panel.generation != pad.generation ||
        panel.vid != pad.vid || panel.pid != pad.pid ||
        panel.learning != pad.learning) {
        /* Never let the command that saved a mapping operate the next screen. */
        PsUiController_Open();
        return PS_PAD_REDRAW;
    }
    if (pad.first_use) {
        if (pressed==PS_XINPUT_BUTTON_MASK_X) {
            if (PadService_Command(PAD_LEARN,0)) PsUiController_Open();
            return PS_PAD_REDRAW;
        }
        const int yes=pressed==PS_XINPUT_BUTTON_MASK_A || board_pressed==PS_XINPUT_BUTTON_MASK_RIGHT;
        const int later=pressed==PS_XINPUT_BUTTON_MASK_B || board_pressed==PS_XINPUT_BUTTON_MASK_LEFT;
        if (yes!=later && PadService_Command(yes?PAD_ACCEPT_DEFAULT:PAD_LATER,(int)pad.generation))
            return PS_PAD_DISMISS;
        return PS_PAD_STAY;
    }
    if (pad.learning) {
        /* Only PL buttons may drive wizard actions. The input service consumes
         * learned START/SELECT after all ten steps. */
        if (board_pressed & PS_XINPUT_BUTTON_MASK_LEFT) Command(PAD_CANCEL, 0);
        else if (pad.step == 10U && (board_pressed & PS_XINPUT_BUTTON_MASK_RIGHT))
            Command(PAD_CONFIRM, 0);
        else if (pad.step >= 6U && pad.step < 10U && (board_pressed & PS_XINPUT_BUTTON_MASK_UP))
            Command(PAD_SKIP, 0);
    } else if (panel.mode == TEST) {
        if ((board_pressed & PS_XINPUT_BUTTON_MASK_LEFT) || (pad.buttons & combo) == combo) {
            panel.mode = OPTIONS;
            return Refresh(&pad);
        }
    } else if (panel.mode == CAL) {
        int confirm=(pressed & PS_XINPUT_BUTTON_MASK_A) || (board_pressed & PS_XINPUT_BUTTON_MASK_RIGHT);
        if((pressed & PS_XINPUT_BUTTON_MASK_B) || (board_pressed & PS_XINPUT_BUTTON_MASK_LEFT)) {
            if(pad.calibrating) Command(PAD_CAL_CANCEL,0);
            panel.mode=OPTIONS;
            panel.notice=NULL;
        } else if(confirm) {
            if(PadService_Command(pad.calibrating ? PAD_RANGE_SAVE : PAD_CENTER,0)) {
                if(pad.calibrating) panel.mode=OPTIONS;
                panel.notice=NULL;
            } else panel.notice=UI_TEXT("Check range and center, then retry","请检查行程并回中后重试");
        } else if(!pad.calibrating && (pressed & PS_XINPUT_BUTTON_MASK_X)) {
            Command(PAD_CLEAR_CAL,0);
            panel.mode=OPTIONS;
        }
    } else if (pressed & PS_XINPUT_BUTTON_MASK_B) {
        panel.notice=NULL;
        if (panel.mode == OPTIONS) return PS_PAD_CLOSE;
        panel.mode = OPTIONS;
    } else if (!pad.connected) {
        if (board_pressed & PS_XINPUT_BUTTON_MASK_LEFT) return PS_PAD_CLOSE;
    } else if (panel.mode == RESET_CHECK) {
        if (pressed & PS_XINPUT_BUTTON_MASK_A) {
            Command(PAD_RESET, 0);
            panel.mode = OPTIONS;
        }
    } else if (panel.mode == EXPORT_CHECK && (pressed & PS_XINPUT_BUTTON_MASK_A)) {
        Command(panel.row==ROW_DIAG?PAD_EXPORT_DIAG:PAD_EXPORT_PROFILE,0);
        if(!panel.notice) panel.mode=EXPORT_RESULT;
    } else if (panel.mode == OPTIONS && pressed) {
        Edit(&pad, pressed);
    }
    /* Redraw live axes at most 20 Hz while idle. No LVGL invalidation for
     * unchanged strings, including device jitter outside the test screen. */
    if (!pressed && !board_pressed && panel.step == pad.step &&
        now_ms - panel.last_update < (panel.mode == TEST ? 50U : 200U))
        return PS_PAD_STAY;
    panel.last_update = now_ms;
    if (pressed || board_pressed) PadService_Get(&pad);
    return Refresh(&pad);
}
