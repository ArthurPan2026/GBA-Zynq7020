#include "App/Inc/ps_log.h"
#include "App/Inc/ps_app_console_line.h"
#include "FreeRTOS.h"
#include "task.h"
#include "xil_printf.h"
#include "xparameters.h"
#include "xuartps_hw.h"

#include <stdarg.h>
#include <stdint.h>
#include <string.h>

/* All queue storage lives in DDR. A single FIFO preserves the order of mode
 * transitions, echo and data. Reservations prevent background traffic from
 * consuming command capacity, even under a continuous stream of warnings. */
enum {
    LINE_SIZE = 1152, MODULE_SIZE = 20, LINE_COUNT = 24, QUEUE_SIZE = 128,
    COMMAND_RESERVE = 24, ERROR_RESERVE = 8, RULE_COUNT = 32, TX_STACK = 768
};
enum Kind { EVENT, RESPONSE, BEGIN_RECORD, END_RECORD, INTERACTIVE, ECHO, PROMPT };
typedef struct {
    enum Kind kind;
    unsigned id, code, level, seq;
    TickType_t tick;
    char module[MODULE_SIZE];
    char text[LINE_SIZE];
} Record;
typedef struct {
    TaskHandle_t owner;
    char text[LINE_SIZE], module[MODULE_SIZE];
    unsigned length, overflow, level;
} Line;
typedef struct {
    unsigned last_hash, repeats;
    TickType_t since;
} Rate;
typedef struct {
    unsigned high, submitted, sent, dropped, truncated, filtered, limited;
    unsigned important_lost, bytes, tx_errors, max_queue_ticks, max_producer_ticks;
} Stats;

static Record fifo[QUEUE_SIZE];
static Line lines[LINE_COUNT];
static Rate rates[RULE_COUNT];
static struct { char module[MODULE_SIZE]; unsigned level; } rules[RULE_COUNT];
static const char *const levels[] = {"TRACE", "DEBUG", "INFO", "WARN", "ERROR", "FATAL"};
static unsigned default_level = PS_LOG_INFO;
static volatile unsigned pending;
static unsigned head, tail, sequence;
static TaskHandle_t writer, console;
static Stats stats;
static unsigned request, damaged;
static volatile unsigned isr_drops;
#if defined(__arm__)
/* The Cortex-A9 FreeRTOS IRQ wrapper may execute an ISR in supervisor mode. */
extern volatile uint32_t ulPortInterruptNesting;
#endif

static unsigned upper(unsigned c)
{
    return (c >= 'a' && c <= 'z') ? c - 'a' + 'A' : c;
}

static int equal(const char *a, const char *b)
{
    while (*a && upper((unsigned char)*a) == upper((unsigned char)*b)) {
        ++a;
        ++b;
    }
    return *a == *b;
}

static unsigned threshold(const char *module)
{
    unsigned i;
    for (i = 0; i < RULE_COUNT && rules[i].module[0]; ++i)
        if (equal(rules[i].module, module)) return rules[i].level;
    return default_level;
}

int PsLog_SetLevel(const char *module, const char *level)
{
    unsigned i, j;
    if (!module || !*module || strlen(module) >= MODULE_SIZE || !level) return 0;
    if (equal(level, "off")) level = "FATAL";
    for (i = 0; i <= PS_LOG_FATAL && !equal(levels[i], level); ++i) {}
    if (i > PS_LOG_FATAL) return 0;
    taskENTER_CRITICAL();
    if (equal(module, "all") || equal(module, "*")) {
        default_level = i;
        memset(rules, 0, sizeof rules);
    } else {
        for (j = 0; j < RULE_COUNT; ++j) {
            if (!rules[j].module[0] || equal(rules[j].module, module)) {
                strcpy(rules[j].module, module);
                rules[j].level = i;
                break;
            }
        }
        if (j == RULE_COUNT) i = PS_LOG_FATAL + 1U;
    }
    taskEXIT_CRITICAL();
    return i <= PS_LOG_FATAL;
}

/* Only the console may wait for space. Producers never hold a lock while
 * waiting for the UART or for the writer. Queue entries include full copies. */
static void enqueue(enum Kind kind, unsigned id, unsigned code, const char *module,
                    unsigned level, const char *text)
{
    unsigned background = kind == EVENT;
    unsigned reserve = background ? COMMAND_RESERVE + (level < PS_LOG_ERROR ? ERROR_RESERVE : 0U) : 0U;
    Record *dst;
    size_t length = strlen(text);
    for (;;) {
        taskENTER_CRITICAL();
        if (pending < QUEUE_SIZE - reserve) break;
        if (background) {
            stats.dropped++;
            if (level >= PS_LOG_ERROR) stats.important_lost++;
            taskEXIT_CRITICAL();
            return;
        }
        taskEXIT_CRITICAL();
        vTaskDelay(1U);
    }
    dst = &fifo[tail];
    dst->kind = kind;
    dst->id = id;
    dst->code = code;
    dst->level = level;
    dst->seq = background ? ++sequence : 0U;
    dst->tick = xTaskGetTickCount();
    strcpy(dst->module, module);
    if (length >= LINE_SIZE) {
        stats.truncated++;
        length = LINE_SIZE - 1U;
    }
    memcpy(dst->text, text, length);
    dst->text[length] = 0;
    tail = (tail + 1U) % QUEUE_SIZE;
    pending++;
    stats.submitted++;
    if (pending > stats.high) stats.high = pending;
    taskEXIT_CRITICAL();
    xTaskNotifyGive(writer);
}

static Line *line_for(TaskHandle_t task)
{
    unsigned i;
    Line *free_line = NULL;
    /* Slot zero is never lent to a background producer. A task keeps its
     * lease across partial prints until the full line has been submitted. */
    if (task == console) return &lines[0];
    taskENTER_CRITICAL();
    for (i = 1; i < LINE_COUNT; ++i) {
        if (lines[i].owner == task) {
            free_line = &lines[i];
            break;
        }
        if (!lines[i].owner && !free_line) free_line = &lines[i];
    }
    if (free_line) free_line->owner = task;
    else stats.dropped++;
    taskEXIT_CRITICAL();
    return free_line;
}

static void flush_line(Line *line)
{
    unsigned i, hash = 2166136261U;
    unsigned command = line->owner == console;
    unsigned send = 1U;
    TickType_t now = xTaskGetTickCount();
    line->text[line->length] = 0;
    if (line->overflow) {
        static const char marker[] = " [TRUNCATED]";
        memcpy(line->text + LINE_SIZE - sizeof marker, marker, sizeof marker);
        if (command && request) damaged = 1;
        taskENTER_CRITICAL();
        stats.truncated++;
        taskEXIT_CRITICAL();
    }
    if (!command) {
        taskENTER_CRITICAL();
        if (line->level < threshold(line->module)) {
            stats.filtered++;
            send = 0U;
        }
        taskEXIT_CRITICAL();
        if (send && line->level < PS_LOG_ERROR) {
            Rate *rate;
            for (i = 0; line->module[i]; ++i)
                hash = (hash ^ (unsigned char)line->module[i]) * 16777619U;
            hash = (hash ^ line->level) * 16777619U;
            rate = &rates[hash % RULE_COUNT];
            for (i = 0; line->text[i]; ++i)
                hash = (hash ^ (unsigned char)line->text[i]) * 16777619U;
            taskENTER_CRITICAL();
            if (hash != rate->last_hash || now - rate->since >= configTICK_RATE_HZ) {
                rate->since = now;
                rate->last_hash = hash;
                rate->repeats = 0;
            } else if (++rate->repeats >= 4U) {
                stats.limited++;
                send = 0U;
            }
            taskEXIT_CRITICAL();
        }
    }
    if (send) enqueue(command ? RESPONSE : EVENT, request, 0U, line->module, line->level, line->text);
    line->length = line->overflow = 0U;
}

static void append(Line *line, char c)
{
    if (c == '\n') {
        flush_line(line);
    } else if (c != '\r' && c != 0) {
        if (line->length < LINE_SIZE - 1U) line->text[line->length++] = c;
        else line->overflow = 1;
    }
}

/* Integer and string formats used by the application. The BSP disables
 * newlib reentrancy. Avoid heap-backed formatters in all producer tasks.
 * xil_printf historically uses uppercase digits for both %x and %X. */
static void format_line(Line *line, const char *fmt, va_list ap)
{
    while (*fmt) {
        char number[32], *end = number + sizeof number;
        const char *s;
        unsigned left, zero, width = 0, size = 0, neg = 0, len, base;
        uint64_t value;
        if (*fmt != '%') {
            append(line, *fmt++);
            continue;
        }
        ++fmt;
        left = *fmt == '-';
        if (left) ++fmt;
        zero = *fmt == '0';
        while (*fmt >= '0' && *fmt <= '9') {
            width = width * 10U + (unsigned)(*fmt++ - '0');
            if (width > LINE_SIZE) width = LINE_SIZE;
        }
        while (*fmt == 'l') { ++size; ++fmt; }
        if (!*fmt) break;
        if (*fmt == '%') {
            append(line, *fmt++);
            continue;
        }
        if (*fmt == 'c') {
            append(line, (char)va_arg(ap, int));
            ++fmt;
            continue;
        }
        if (*fmt == 's') {
            s = va_arg(ap, const char *);
            if (!s) s = "(null)";
            len = (unsigned)strlen(s);
        } else {
            base = (*fmt == 'x' || *fmt == 'X' || *fmt == 'p') ? 16U : 10U;
            if (*fmt == 'd' || *fmt == 'i') {
                int64_t n = size >= 2U ? va_arg(ap, long long)
                           : size ? va_arg(ap, long) : va_arg(ap, int);
                neg = n < 0;
                value = neg ? 0ULL - (uint64_t)n : (uint64_t)n;
            } else if (*fmt == 'p') {
                value = (uintptr_t)va_arg(ap, void *);
            } else if (*fmt == 'u' || *fmt == 'x' || *fmt == 'X') {
                value = size >= 2U ? va_arg(ap, unsigned long long)
                      : size ? va_arg(ap, unsigned long) : va_arg(ap, unsigned);
            } else {
                /* Unsupported format: do not desynchronize the argument list. */
                const char *error = "[FORMAT_ERROR]\n";
                while (*error) append(line, *error++);
                if (line->owner == console && request) damaged = 1U;
                return;
            }
            do {
                *--end = "0123456789ABCDEF"[value % base];
                value /= base;
            } while (value);
            s = end;
            len = (unsigned)(number + sizeof number - end);
        }
        ++fmt;
        if (neg && zero) append(line, '-');
        while (!left && width > len + neg) { append(line, zero ? '0' : ' '); --width; }
        if (neg && !zero) append(line, '-');
        for (unsigned i = 0; i < len; ++i) append(line, s[i]);
        while (left && width > len + neg) { append(line, ' '); --width; }
    }
}

static void produce(const char *module, unsigned level, const char *format, va_list ap)
{
    TaskHandle_t task;
    Line *line;
    TickType_t start, elapsed;
    if (!format) return;
#if defined(__arm__)
    if (ulPortInterruptNesting && level != PS_LOG_FATAL) {
        isr_drops++;
        return;
    }
#endif
    if (!writer || level == PS_LOG_FATAL) {
        xil_vprintf(format, ap);
        return;
    }
    start = xTaskGetTickCount();
    task = xTaskGetCurrentTaskHandle();
    line = line_for(task);
    if (!line) return;
    if (!line->length) {
        unsigned i = 0;
        if (!module || !*module) module = "SYS";
        while (i + 1U < MODULE_SIZE && module[i]) {
            unsigned c = upper((unsigned char)module[i]);
            line->module[i] = ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) ? (char)c : '_';
            ++i;
        }
        line->module[i] = 0;
        line->level = level <= PS_LOG_FATAL ? level : PS_LOG_INFO;
    }
    format_line(line, format, ap);
    elapsed = xTaskGetTickCount() - start;
    if (task != console) {
        taskENTER_CRITICAL();
        if (!line->length) line->owner = NULL;
        if (elapsed > stats.max_producer_ticks) stats.max_producer_ticks = elapsed;
        taskEXIT_CRITICAL();
    }
}

void PsLog_Event(const char *module, unsigned level, const char *format, ...)
{
    va_list ap;
    va_start(ap, format);
    produce(module, level, format, ap);
    va_end(ap);
}

void PsLog_Printf(const char *format, ...)
{
    va_list ap;
    va_start(ap, format);
    produce("SYS", PS_LOG_INFO, format, ap);
    va_end(ap);
}

void PsLog_AttachConsole(void)
{
    console = xTaskGetCurrentTaskHandle();
    lines[0].owner = console;
}

static void finish_line(void)
{
    Line *line = line_for(console);
    if (line && line->length) flush_line(line);
}

void PsLog_Begin(unsigned id)
{
    finish_line();
    request = id;
    damaged = 0U;
    enqueue(BEGIN_RECORD, id, 0U, "", 0U, "");
}

void PsLog_End(unsigned code)
{
    finish_line();
    enqueue(END_RECORD, request, code ? code : (damaged ? 90U : 0U), "", 0U, "");
    request = damaged = 0U;
}

void PsLog_Interactive(void)
{
    enqueue(INTERACTIVE, 0U, 0U, "", 0U, "");
}

void PsLog_Echo(const char *bytes)
{
    if (bytes && *bytes) enqueue(ECHO, 0U, 0U, "", 0U, bytes);
}

void PsLog_Prompt(void)
{
    finish_line();
    enqueue(PROMPT, 0U, 0U, "", 0U, "");
}

void PsLog_Status(void)
{
    Stats snapshot;
    unsigned used;
    taskENTER_CRITICAL();
    snapshot = stats;
    used = pending;
    taskEXIT_CRITICAL();
    PsLog_Printf("[LOG] level=%s pending=%u capacity=%u high=%u submitted=%u sent=%u "
                 "dropped=%u truncated=%u filtered=%u limited=%u important_lost=%u "
                 "isr_drops=%u bytes=%u tx_errors=%u max_queue_ticks=%u max_producer_ticks=%u tick_hz=%u\r\n",
                 levels[default_level], used, QUEUE_SIZE, snapshot.high, snapshot.submitted,
                 snapshot.sent, snapshot.dropped, snapshot.truncated, snapshot.filtered,
                 snapshot.limited, snapshot.important_lost, isr_drops, snapshot.bytes,
                 snapshot.tx_errors, snapshot.max_queue_ticks, snapshot.max_producer_ticks,
                 (unsigned)configTICK_RATE_HZ);
    for (unsigned i = 0; i < RULE_COUNT && rules[i].module[0]; ++i)
        PsLog_Printf("[LOG] module=%s level=%s\r\n", rules[i].module, levels[rules[i].level]);
}

void PsLog_Clear(void)
{
    taskENTER_CRITICAL();
    memset(&stats, 0, sizeof stats);
    memset(rates, 0, sizeof rates);
    stats.high = pending;
    isr_drops = 0;
    taskEXIT_CRITICAL();
}

/* Dedicated writer. It alone owns wire state and prompt restoration. */
static unsigned machine, at_prompt, edit_length, failed, written;
static char edit[PS_APP_CONSOLE_LINE_CAPACITY];

static void emit(char c)
{
    if (failed) return;
    if (XUartPs_IsTransmitFull(XPAR_XUARTPS_0_BASEADDR)) {
        TickType_t start = xTaskGetTickCount();
        while (XUartPs_IsTransmitFull(XPAR_XUARTPS_0_BASEADDR)) {
            if (xTaskGetTickCount() - start >= pdMS_TO_TICKS(200U)) {
                failed = 1;
                return;
            }
            /* One tick gives the FIFO time to drain without a tight loop of
             * software interrupts. At 100 Hz the maximum is about 6.4 kB/s. */
            vTaskDelay(1U);
        }
    }
    XUartPs_WriteReg(XPAR_XUARTPS_0_BASEADDR, XUARTPS_FIFO_OFFSET, (unsigned char)c);
    ++written;
}

static void put_text(const char *s)
{
    while (*s && !failed) emit(*s++);
}

static void put_uint(unsigned n)
{
    char b[10];
    unsigned i = 0;
    do {
        b[i++] = (char)('0' + n % 10U);
        n /= 10U;
    } while (n);
    while (i) emit(b[--i]);
}

static void draw_echo(const char *text)
{
    if (machine) return;
    while (*text) {
        char c = *text++;
        if (c == '\b') {
            if (edit_length) {
                --edit_length;
                while (edit_length && ((unsigned char)edit[edit_length] & 0xC0U) == 0x80U)
                    --edit_length;
            }
            if (text[0] == ' ' && text[1] == '\b') text += 2;
            put_text("\b \b");
            /* Two terminal cells represent one wide code point. */
            if (text[0] == '\b' && text[1] == ' ' && text[2] == '\b') {
                text += 3;
                put_text("\b \b");
            }
        } else if (c == '\r' || c == '\n') {
            edit_length = at_prompt = 0U;
            emit(c);
        } else {
            if (edit_length + 1U < sizeof edit) edit[edit_length++] = c;
            emit(c);
        }
    }
    edit[edit_length] = 0;
}

static void transmit(const Record *r)
{
    switch (r->kind) {
    case BEGIN_RECORD:
        machine = 1;
        at_prompt = edit_length = 0;
        edit[0] = 0;
        put_text("\r\n@");
        put_uint(r->id);
        put_text(" BEGIN\r\n");
        break;
    case END_RECORD:
        emit('@');
        put_uint(r->id);
        put_text(r->code ? " END status=ERROR code=" : " END status=OK code=");
        put_uint(r->code);
        put_text("\r\n");
        break;
    case INTERACTIVE:
        machine = 0;
        break;
    case ECHO:
        draw_echo(r->text);
        break;
    case PROMPT:
        if (!machine) {
            put_text("> ");
            at_prompt = 1;
            edit_length = 0;
            edit[0] = 0;
        }
        break;
    case RESPONSE:
        if (r->id) {
            emit('@');
            put_uint(r->id);
            put_text(" DATA ");
        }
        put_text(r->text);
        put_text("\r\n");
        break;
    case EVENT:
        if (at_prompt) put_text("\r\n");
        put_text(machine ? "!EVENT seq=" : "[");
        put_uint(r->seq);
        put_text(machine ? " tick=" : " ");
        put_uint(r->tick);
        put_text(machine ? " level=" : "] ");
        put_text(levels[r->level]);
        put_text(machine ? " module=" : " ");
        put_text(r->module);
        emit(' ');
        put_text(r->text);
        put_text("\r\n");
        if (at_prompt) {
            put_text("> ");
            put_text(edit);
        }
        break;
    }
}

static void writer_task(void *argument)
{
    unsigned transaction_error = 0U;
    (void)argument;
    for (;;) {
        (void)ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        while (pending) {
            Record *next = &fifo[head];
            TickType_t latency = xTaskGetTickCount() - next->tick;
            if (next->kind == BEGIN_RECORD) transaction_error = 0U;
            if (next->kind == END_RECORD && transaction_error && !next->code) next->code = 91U;
            failed = written = 0U;
            transmit(next);
            if (failed) transaction_error = 1U;
            taskENTER_CRITICAL();
            if (latency > stats.max_queue_ticks) stats.max_queue_ticks = latency;
            stats.bytes += written;
            stats.sent += !failed;
            stats.tx_errors += failed;
            head = (head + 1U) % QUEUE_SIZE;
            --pending;
            taskEXIT_CRITICAL();
        }
    }
}

int PsLog_Start(void)
{
    if (writer) return 1;
#if configSUPPORT_STATIC_ALLOCATION
    static StackType_t stack[TX_STACK];
    static StaticTask_t control;
    writer = xTaskCreateStatic(writer_task, "logtx", TX_STACK, NULL,
                               tskIDLE_PRIORITY + 1U, stack, &control);
    return writer != NULL;
#else
    /* Current BSP disables static task creation. Only this task and TCB
     * are allocated once at startup. No per-message allocation. */
    return xTaskCreate(writer_task, "logtx", TX_STACK, NULL,
                       tskIDLE_PRIORITY + 1U, &writer) == pdPASS;
#endif
}
