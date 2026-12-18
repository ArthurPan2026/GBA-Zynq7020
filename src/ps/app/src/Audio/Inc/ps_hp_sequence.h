#pragma once
#include "../Lib/ssm2603_zybo.h"

// Keep existing application names while sharing the board-tested codec profile.
#define PS_HP_FIXED SSM_ZYBO_FIXED
#define PsHp_Prepare ssm_zybo_Prepare
#define PsHp_Enable ssm_zybo_Enable
#define PsHp_Gain ssm_zybo_Gain
