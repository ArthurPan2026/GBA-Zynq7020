#ifndef PS_APP_UI_LOCALE_H
#define PS_APP_UI_LOCALE_H

/* Both arguments must describe the same action and accept the same format
 * arguments. The language is latched once per screen rebuild. */
int PsAppUi_InChinese(void);
#define UI_TEXT(en, zh) (PsAppUi_InChinese() ? (zh) : (en))

#endif
