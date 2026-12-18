#pragma once
#include "xstatus.h"
#include "xil_types.h"
typedef struct { u32 BaseAddress; } XIicPs_Config;
typedef struct { int unused; } XIicPs;
XIicPs_Config *XIicPs_LookupConfig(u32 base);
XStatus XIicPs_CfgInitialize(XIicPs *bus,XIicPs_Config *cfg,u32 base);
XStatus XIicPs_SetSClk(XIicPs *bus,u32 hz);
int XIicPs_BusIsBusy(XIicPs *bus);
int XIicPs_MasterSendPolled(XIicPs *bus,u8 *bytes,unsigned count,u8 address);
