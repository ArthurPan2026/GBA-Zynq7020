"""Controller panel navigation and long-press exits, without LVGL or USB hardware."""

from pathlib import Path
import subprocess
import tempfile
import unittest


HOST = Path(__file__).resolve().parent
SRC = HOST.parents[1] / "src/ps/app/src"


class PadUi(unittest.TestCase):
    def compile_and_run(self, work, *sources):
        exe = work / "test_pad_ui.exe"
        subprocess.run([
            "gcc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-O2",
            "-I", str(HOST / "ps/stubs"), "-I", str(SRC),
            *(str(path) for path in sources), "-o", str(exe)
        ], check=True, timeout=30)
        subprocess.run([str(exe)], check=True, timeout=10)

    def test_controller(self):
        with tempfile.TemporaryDirectory() as work:
            self.compile_and_run(Path(work), HOST / "ps/test_pad_ui.c",
                                 SRC / "Ui/Src/ps_app_ui_controller.c")

    def test_game_exit(self):
        # Compile the actual menu-exit routine and production thresholds. Stub
        # only the clock, board register, runtime storage and unload callback.
        ui = (SRC / "Ui/Src/ps_app_ui.c").read_text(encoding="utf-8")
        start = ui.index("static void PsAppUi_ProcessGameInput(PsAppUiContext *ctx) {")
        end = ui.index("static void PsAppUi_SyncModeWithRuntime(", start)
        config = (SRC / "Common/Inc/ps_project_config.h").read_text(encoding="utf-8")
        masks = "\n".join(line for line in config.splitlines() if line.startswith(
            ("#define PS_APP_BTN", "#define PS_APP_UI_BOARD_EXIT", "#define PS_APP_UI_PAD_EXIT")))
        with tempfile.TemporaryDirectory() as work:
            source = Path(work) / "exit.c"
            source.write_text(masks + STUBS + ui[start:end] + HOLD_TESTS, encoding="utf-8")
            self.compile_and_run(Path(work), source)


STUBS = r"""
#include "Input/Inc/ps_xinput_xbox360.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    u32 lt_hold_ms, lt_exit_latched, board_exit_hold_ms, board_exit_latched;
} PsAppUiState;
typedef struct { u16 buttons; u8 lt; u32 device_generation,shortcut,shortcut_epoch; } TestInput;
static unsigned progress;
static void PsHud_Exit(unsigned p) {progress=p;}
#include "App/Inc/ps_play_control.h"
#define taskENTER_CRITICAL()
#define taskEXIT_CRITICAL()
#define PsAppTime_GetNowMs() ((u32)milliseconds)
typedef struct { VirtualPad serial_pad; u32 serial_epoch; } Virtual;
typedef struct { TestInput *input; Virtual *input_ctx; } PsAppRuntimeContext;
typedef struct { PsAppRuntimeContext *runtime; PsAppUiState *state; } PsAppUiContext;

static struct {
    u32 exit_source, exit_generation, exit_started_ms, board_exit_started_ms, exit_epoch;
} s_ps_app_ui_runtime;
static u32 board, exits;
static uint64_t milliseconds;
static const char *label;

#define PsAppTime_GetMetUs() (milliseconds * 1000ULL)
#define PsAppRuntime_ReadPsButtonMask(rt) board
#define PsAppUi_ExitGameToMenu(ctx, msg) do { ++exits; label = msg; } while (0)
"""

HOLD_TESTS = r"""
int main(void) {
    TestInput input = {0};
    Virtual serial={0};
    PsAppRuntimeContext runtime = {&input,&serial};
    PsAppUiState state = {0};
    PsAppUiContext ctx = {&runtime, &state};
    u16 chord = PS_XINPUT_BUTTON_MASK_START | PS_XINPUT_BUTTON_MASK_BACK;
    milliseconds = UINT32_MAX - 1000U;
#define TICK(ms) do { milliseconds += (ms); PsAppUi_ProcessGameInput(&ctx); } while (0)
    input.buttons = chord;
    input.shortcut = 8;
    TICK(0);
    TICK(4999);
    assert(!exits && input.buttons == chord);
    TICK(1);
    assert(exits == 1 && !strcmp(label, "Start+Select hold"));
    TICK(5000);
    assert(exits == 1);

    /* Releasing a key, changing source or replacing the device restarts the hold. */
    input.buttons = PS_XINPUT_BUTTON_MASK_START;
    input.shortcut=0;
    TICK(1);
    input.buttons = chord;
    input.shortcut=8;
    TICK(1);
    TICK(4999);
    input.shortcut=0;
    input.lt = 255;
    TICK(2);
    TICK(6000);
    assert(!progress && exits==1);
    input.shortcut=4;
    TICK(2);
    TICK(1499);
    assert(progress==99);
    input.shortcut_epoch+=2;
    TICK(1);
    TICK(1499);
    assert(exits == 1);
    ++input.device_generation;
    TICK(1);
    TICK(1499);
    assert(exits == 1);
    TICK(1);
    assert(exits == 2 && !strcmp(label, "Y+Start hold"));

    runtime.input = NULL;
    TICK(500);
    board = PS_APP_BTN4_MASK;
    TICK(2000);
    board |= PS_APP_BTN5_MASK;
    TICK(1);
    TICK(1999);
    assert(exits == 2);
    TICK(1);
    assert(exits == 3 && !strcmp(label, "BTN4+BTN5 hold"));
    board=0;
    TICK(1);
    serial.serial_pad=(VirtualPad){.session=1,.keys=12,.heartbeat=(u32)milliseconds};
    TICK(1);
    TICK(5000);
    assert(exits==3); /* expired heartbeat cannot finish a hold */
    for (unsigned i=0;i<=50;i++) {
        serial.serial_pad.heartbeat=(u32)milliseconds;
        TICK(100);
    }
    assert(exits==4);
    puts("EXIT_HOLD_PASS rollover release source-change device-change board");
    return 0;
}
"""
