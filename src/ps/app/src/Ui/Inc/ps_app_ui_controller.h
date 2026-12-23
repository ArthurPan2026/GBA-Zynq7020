#ifndef PS_APP_UI_CONTROLLER_H
#define PS_APP_UI_CONTROLLER_H

#include <stdint.h>

/* No LVGL ownership here. Only the menu task drives this state machine. */
typedef struct {
    char title[64];
    char body[320];
    char side[160];
    char hint[96];
} PsUiControllerPage;

enum { PS_PAD_STAY, PS_PAD_REDRAW, PS_PAD_CLOSE, PS_PAD_DISMISS };

int PsUiController_AutoSetup(void);
void PsUiController_Open(void);
int PsUiController_Tick(uint16_t pressed, uint16_t board_pressed, uint32_t now_ms);
const PsUiControllerPage *PsUiController_Page(void);

#endif
