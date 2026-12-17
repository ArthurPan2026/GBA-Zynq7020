#ifndef PS_LOG_H
#define PS_LOG_H

enum {
    PS_LOG_TRACE, PS_LOG_DEBUG, PS_LOG_INFO, PS_LOG_WARN, PS_LOG_ERROR, PS_LOG_FATAL
};

/* Start once in the startup task. Prior to startup, output is synchronous.
 * Normal calls are task-only. FATAL bypasses the queue for terminal faults. */
int PsLog_Start(void);
void PsLog_Printf(const char *format, ...);
void PsLog_Event(const char *module, unsigned level, const char *format, ...);

/* Console task only. A complete request is delimited by Begin and End.
 * Echo accepts text, a backspace/space/backspace sequence, or a line break. */
void PsLog_AttachConsole(void);
void PsLog_Begin(unsigned id);
void PsLog_End(unsigned code);
void PsLog_Interactive(void);
void PsLog_Echo(const char *bytes);
void PsLog_Prompt(void);
void PsLog_Status(void);
int PsLog_SetLevel(const char *module, const char *level);
void PsLog_Clear(void);

#endif
