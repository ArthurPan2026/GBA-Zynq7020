#include "App/Src/ps_app_console_internal.h"
#include "Common/Inc/ps_settings.h"
#include "App/Inc/ps_app_console_line.h"

#include <stdlib.h>
#include <string.h>

#include "FreeRTOS.h"
#include "task.h"
#include "xuartps_hw.h"
#include "xinterrupt_wrap.h"

/* The 100 Hz scheduler cannot poll a 64-byte FIFO fast enough at 115200.
 * Single CPU, single ISR producer, single console consumer. Reserve enough
 * space for two full lines. Only the consumer parses or formats text. */
enum { RX_SIZE = 512, RX_MASK = RX_SIZE - 1 };
#define RX_BAD (XUARTPS_IXR_PARITY | XUARTPS_IXR_FRAMING | XUARTPS_IXR_OVER)
static u8 rx_data[RX_SIZE];
static unsigned rx_read, rx_write, rx_errors, rx_full, rx_high;

static void rx_isr(void *arg) {
    XUartPs *uart = arg;
    const UINTPTR base = uart->Config.BaseAddress;
    const u32 flags = XUartPs_ReadReg(base, XUARTPS_ISR_OFFSET);
    XUartPs_WriteReg(base, XUARTPS_ISR_OFFSET, flags & (RX_BAD | XUARTPS_IXR_RXOVR));
    if (flags & RX_BAD) ++rx_errors;
    unsigned in = rx_write;
    unsigned out = __atomic_load_n(&rx_read, __ATOMIC_ACQUIRE);
    for (unsigned n = 0; n < 64U && XUartPs_IsReceiveData(base); ++n) {
        u8 byte = (u8)XUartPs_ReadReg(base, XUARTPS_FIFO_OFFSET);
        if (in - out >= RX_SIZE) {
            ++rx_full;
            ++rx_errors;
        } else {
            rx_data[in++ & RX_MASK] = byte;
        }
    }
    if (in - out > rx_high) rx_high = in - out;
    __atomic_store_n(&rx_write, in, __ATOMIC_RELEASE);
}

static int start_rx(XUartPs *uart) {
    XUartPs_SetInterruptMask(uart, 0);
    XUartPs_SetFifoThreshold(uart, 1);
    if (XSetupInterruptSystem(uart, (void *)rx_isr, uart->Config.IntrId,
                              uart->Config.IntrParent, XINTERRUPT_DEFAULT_PRIORITY) != XST_SUCCESS)
        return 0;
    XUartPs_SetInterruptMask(uart, RX_BAD | XUARTPS_IXR_RXOVR);
    return 1;
}

void PsConsole_RxStats(void) {
    PsLog_Printf("[RX] capacity=%u high=%u errors=%u dropped=%u\r\n", RX_SIZE,
                 __atomic_load_n(&rx_high, __ATOMIC_RELAXED),
                 __atomic_load_n(&rx_errors, __ATOMIC_RELAXED),
                 __atomic_load_n(&rx_full, __ATOMIC_RELAXED));
}
static unsigned command_error;
static unsigned last_id;
static int machine_mode;

void PsConsole_Fail(unsigned code) {
    if (!command_error) command_error = code;
}

#include "Common/Inc/ps_app_time.h"
int PsAppConsole_ParseOnOff(const char *s, u32 *value_out) {
    if ((s == NULL) || (value_out == NULL)) {
        return -1;
    }
    if ((strcmp(s, "on") == 0) || (strcmp(s, "1") == 0)) {
        *value_out = 1U;
        return 0;
    }
    if ((strcmp(s, "off") == 0) || (strcmp(s, "0") == 0)) {
        *value_out = 0U;
        return 0;
    }
    return -1;
}

int PsAppConsole_ParseU32Value(const char *s, u32 *value_out) {
    char *end_ptr;
    unsigned long value;

    if ((s == NULL) || (value_out == NULL)) {
        return -1;
    }

    value = strtoul(s, &end_ptr, 0);
    if ((end_ptr == s) || ((end_ptr != NULL) && (*end_ptr != '\0'))) {
        return -1;
    }

    *value_out = (u32)value;
    return 0;
}

const char *PsAppConsole_BiosModeName(u8 bios_mode) {
    switch ((PsAppBiosMode)bios_mode) {
        case PS_APP_BIOS_MODE_EXTERNAL:
            return "external";
        case PS_APP_BIOS_MODE_FALLBACK:
            return "fallback";
        case PS_APP_BIOS_MODE_INTERNAL:
        default:
            return "internal";
    }
}

static int PsAppConsole_HexNibble(char ch) {
    if ((ch >= '0') && (ch <= '9')) {
        return (int)(ch - '0');
    }
    if ((ch >= 'a') && (ch <= 'f')) {
        return 10 + (int)(ch - 'a');
    }
    if ((ch >= 'A') && (ch <= 'F')) {
        return 10 + (int)(ch - 'A');
    }
    return -1;
}

int PsAppConsole_ParseHexBytes(const char *text,
                               u8 *out_buf,
                               u32 out_buf_size,
                               u32 *out_len) {
    int high_nibble;
    int nibble;
    u32 count;
    char ch;

    if ((text == NULL) || (out_buf == NULL) || (out_len == NULL)) {
        return -1;
    }

    high_nibble = -1;
    count = 0U;
    while ((ch = *text++) != '\0') {
        if ((ch == ' ') || (ch == ':') || (ch == '-') || (ch == '_')) {
            continue;
        }

        nibble = PsAppConsole_HexNibble(ch);
        if (nibble < 0) {
            return -1;
        }

        if (high_nibble < 0) {
            high_nibble = nibble;
        } else {
            if (count >= out_buf_size) {
                return -1;
            }
            out_buf[count++] = (u8)(((u8)high_nibble << 4) | (u8)nibble);
            high_nibble = -1;
        }
    }

    if (high_nibble >= 0) {
        return -1;
    }
    if (count == 0U) {
        return -1;
    }

    *out_len = count;
    return 0;
}

static void PsAppConsole_PrintHelp(void) {
    PsLog_Printf("Commands:\r\n");
    PsLog_Printf("  help\r\n");

    PsLog_Printf("  protocol info|exit\r\n");
    PsLog_Printf("  log stats|clear|level [module] trace|debug|info|warn|error|fatal|off\r\n");
    PsAppConsole_PrintDiagnosticHelp();

    PsLog_Printf("  input status\r\n");
    PsLog_Printf("  input pad\r\n");
    PsLog_Printf("  input inject <hex>   (xinput report hex, allow separators : - _ space)\r\n");
    PsLog_Printf("  input detach\r\n");
    PsLog_Printf("  xdiag                (one-shot XInput diagnostics)\r\n");
    PsLog_Printf("  usb status\r\n");
    PsLog_Printf("  usb diag\r\n");
    PsLog_Printf("  usb kick\r\n");
    PsLog_Printf("  usb portreset\r\n");
    PsLog_Printf("  usb ulpi\r\n");
    PsLog_Printf("  usb vbus on|off\r\n");
    PsLog_Printf("  usb rumble <large 0-255> <small 0-255>\r\n");

    PsAppConsole_PrintRuntimeHelp();
    PsAppConsole_PrintMediaHelp();
    PsLog_Printf("  led status|intro|test|auto|mode classic|music|minimal|diagnostic|off|brightness 25|50|75|100\r\n");
}

static void PsAppConsole_ProcessLine(PsAppConsoleContext *ctx, char *line) {
    char *cmd;

    if ((ctx == NULL) || (line == NULL)) {
        return;
    }

    /* LED dispatch consumes the complete line, including its arguments. */
    unsigned led = PsLed_Command(line + strspn(line, " \t"));
    if (led) {
        if (led != 1U) PsConsole_Fail(PS_CMD_FAILED);
        return;
    }
    cmd = strtok(line, " \t");
    if (cmd == NULL) {
        return;
    }

    if (strcmp(cmd, "help") == 0) {
        PsAppConsole_PrintHelp();
        return;
    }

    if (PsAppConsole_HandleDiagnosticCommands(ctx, cmd) != 0U) {
        return;
    }

    if (PsAppConsole_HandleIoCommands(ctx, cmd) != 0U) {
        return;
    }

    if (PsAppConsole_HandleRuntimeCommands(ctx, cmd) != 0U) {
        return;
    }

    if (PsAppConsole_HandleMediaCommands(ctx, cmd) != 0U) {
        return;
    }

    PS_CMD_ERROR(PS_CMD_UNKNOWN, "[CMD] unknown: %s\r\n", cmd);
}

/* A tagged request can never fall through to the interactive command parser.
 * A fresh handshake recovers the session if the host disconnected mid-command. */
static void dispatch(PsAppConsoleContext *ctx, PsAppConsoleLineInput *line) {
    char *cmd = line->bytes;
    unsigned id = 0;
    int tagged = cmd[0] == '@';
    if (tagged) {
        cmd = PsConsole_Request(cmd, &id);
        if (!cmd) {
            if (!machine_mode) PsLog_Printf("\r\n[CMD] invalid request header\r\n");
            return;
        }
        PsLog_Begin(id);
    } else if (machine_mode) {
        /* Manual escape after unplugging a host. Never execute stray text. */
        if (!line->overflowed && !strcmp(cmd, "protocol exit")) {
            machine_mode = 0;
            last_id = 0;
            PsLog_Interactive();
        }
        return;
    } else {
        PsLog_Echo("\r\n");
    }

    command_error = 0U;
    int leave = 0;
    if (line->overflowed) {
        PS_CMD_ERROR(PS_CMD_OVERLONG, "[CMD] damaged or overlong line; maximum %u bytes\r\n",
                     (unsigned)(PS_APP_CONSOLE_LINE_CAPACITY - 1U));
    } else if (!strcmp(cmd, "protocol info")) {
        machine_mode = tagged;
        PsLog_Printf("protocol=1\r\n");
    } else if (tagged && !machine_mode) {
        PS_CMD_ERROR(PS_CMD_SESSION, "handshake required\r\n");
    } else if (tagged && id == last_id) {
        PS_CMD_ERROR(PS_CMD_DUPLICATE, "duplicate request\r\n");
    } else if (!strcmp(cmd, "protocol exit")) {
        leave = 1;
    } else {
        PsAppConsole_ProcessLine(ctx, cmd);
    }

    if (tagged) {
        last_id = id;
        PsLog_End(command_error);
    }
    if (leave || (tagged && !machine_mode)) {
        machine_mode = 0;
        last_id = 0;
        PsLog_Interactive();
    }
}

void PsAppConsoleTask(void *arg) {
    PsAppConsoleContext *ctx = (PsAppConsoleContext *)arg;
    PsAppConsoleLineInput line;
    unsigned skip_lf = 0;
    unsigned seen_errors = 0;
    PsAppConsoleLineInput_Reset(&line);
    PsLog_AttachConsole();
    if (!start_rx(ctx->uart)) {
        PsLog_Event("sys", PS_LOG_FATAL, "[RTOS][FATAL] UART RX interrupt setup failed\r\n");
        vTaskDelete(NULL);
        return;
    }
    PsLog_Printf("[PS] Console ready, type 'help'\r\n");
    PsLog_Prompt();
    for (;;) {
        u8 ch;
        unsigned out = rx_read;
        unsigned in = __atomic_load_n(&rx_write, __ATOMIC_ACQUIRE);
        unsigned errors = __atomic_load_n(&rx_errors, __ATOMIC_ACQUIRE);
        if (errors != seen_errors) {
            /* Discard uncertain data through the next delimiter. */
            seen_errors = errors;
            __atomic_store_n(&rx_read, in, __ATOMIC_RELEASE);
            line.overflowed = 1;
            continue;
        }
        if (in == out) {
            vTaskDelay(1);
            continue;
        }
        ch = rx_data[out & RX_MASK];
        __atomic_store_n(&rx_read, out + 1U, __ATOMIC_RELEASE);
        if (skip_lf && ch == '\n') {
            skip_lf = 0;
            continue;
        }
        skip_lf = ch == '\r';
        if (line.bytes[0] == '@' && (ch == 0x7f || (ch < 0x20 && ch != '\r' && ch != '\n')))
            line.overflowed = 1;
        int echo = !machine_mode && (line.length ? line.bytes[0] != '@' : ch != '@');
        PsAppConsoleLineInputEvent event = PsAppConsoleLineInput_Consume(&line, ch);
        if (event == PS_APP_CONSOLE_LINE_READY || event == PS_APP_CONSOLE_LINE_TOO_LONG) {
            dispatch(ctx, &line);
            PsAppConsoleLineInput_Reset(&line);
            if (!machine_mode) PsLog_Prompt();
        } else if (echo && event == PS_APP_CONSOLE_LINE_APPENDED) {
            char byte[2] = {(char)ch, '\0'};
            PsLog_Echo(byte);
        } else if (echo && event == PS_APP_CONSOLE_LINE_BACKSPACED) {
            PsLog_Echo("\b \b");
        } else if (echo && event == PS_APP_CONSOLE_LINE_BACKSPACED_WIDE) {
            PsLog_Echo("\b \b\b \b");
        }
    }
}
