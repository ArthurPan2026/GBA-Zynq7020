#ifndef PS_SETTINGS_H
#define PS_SETTINGS_H
enum { PS_LED_CLASSIC, PS_LED_MUSIC, PS_LED_MINIMAL, PS_LED_DIAGNOSTIC, PS_LED_OFF, PS_LED_COUNT };
unsigned PsSettings_AutoResume(void);
void PsSettings_SetAutoResume(unsigned enabled);
unsigned PsSettings_Display(void);
unsigned PsSettings_Language(void);
void PsSettings_SetLanguage(unsigned zh);
void PsSettings_SetDisplay(unsigned mode);
unsigned PsSettings_Conflict(void);
void PsSettings_Resolve(unsigned use_card);
unsigned PsSettings_Init(void);
unsigned PsSettings_TakeUpdate(void);
unsigned PsSettings_Volume(unsigned path);
void PsSettings_SetVolume(unsigned path, unsigned percent);
void PsSettings_AudioPath(unsigned path);
unsigned PsSettings_Output(void);
unsigned PsSettings_Target(unsigned route);
void PsSettings_SetTarget(unsigned path);
unsigned PsSettings_Mute(unsigned path);
void PsSettings_SetMute(unsigned path, unsigned mute);
const char *PsLed_ModeName(void);
unsigned PsLed_Brightness(void);
void PsLed_NextMode(void);
void PsLed_Adjust(int direction);
void PsLed_SaveBegin(void);
void PsLed_SaveEnd(unsigned ok);
unsigned PsLed_Command(const char *cmd);
void PsLed_Task(void *arg);
#endif
