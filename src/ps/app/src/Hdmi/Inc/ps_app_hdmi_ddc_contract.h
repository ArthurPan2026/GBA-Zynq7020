#ifndef PS_APP_HDMI_DDC_CONTRACT_H
#define PS_APP_HDMI_DDC_CONTRACT_H

#include <stdint.h>

#include "Hdmi/Inc/ps_app_edid.h"

/* HDMI 1.4b Source Test 7-1 / Spec 8.4: E-DDC runs in I2C Standard Mode. */
#define PS_APP_HDMI_DDC_I2C_SCL_HZ            100000U
#define PS_APP_HDMI_DDC_CTS_MAX_SCL_HZ        100000U
#define PS_APP_HDMI_DDC_EDID_I2C_ADDR         0x50U
#define PS_APP_HDMI_DDC_SEGMENT_I2C_ADDR      0x30U
#define PS_APP_HDMI_DDC_EDID_BLOCK_SIZE       PS_APP_EDID_BLOCK_SIZE
#define PS_APP_HDMI_DDC_RECOVERY_PULSES       9U

#define PS_APP_HDMI_DDC_EDID_WIRE_WRITE_ADDR \
    ((PS_APP_HDMI_DDC_EDID_I2C_ADDR << 1) | 0U)
#define PS_APP_HDMI_DDC_EDID_WIRE_READ_ADDR \
    ((PS_APP_HDMI_DDC_EDID_I2C_ADDR << 1) | 1U)
#define PS_APP_HDMI_DDC_SEGMENT_WIRE_WRITE_ADDR \
    ((PS_APP_HDMI_DDC_SEGMENT_I2C_ADDR << 1) | 0U)

#if defined(__cplusplus)
static_assert(PS_APP_HDMI_DDC_I2C_SCL_HZ <= PS_APP_HDMI_DDC_CTS_MAX_SCL_HZ,
              "CTS 7-1 limits DDC SCL to 100 kHz");
static_assert(PS_APP_HDMI_DDC_EDID_BLOCK_SIZE == 128U,
              "E-EDID blocks contain 128 bytes");
static_assert(PS_APP_HDMI_DDC_EDID_WIRE_WRITE_ADDR == 0xA0U &&
              PS_APP_HDMI_DDC_EDID_WIRE_READ_ADDR == 0xA1U &&
              PS_APP_HDMI_DDC_SEGMENT_WIRE_WRITE_ADDR == 0x60U,
              "CTS E-DDC wire addresses");
#else
_Static_assert(PS_APP_HDMI_DDC_I2C_SCL_HZ <= PS_APP_HDMI_DDC_CTS_MAX_SCL_HZ,
               "CTS 7-1 limits DDC SCL to 100 kHz");
_Static_assert(PS_APP_HDMI_DDC_EDID_BLOCK_SIZE == 128U,
               "E-EDID blocks contain 128 bytes");
_Static_assert(PS_APP_HDMI_DDC_EDID_WIRE_WRITE_ADDR == 0xA0U &&
               PS_APP_HDMI_DDC_EDID_WIRE_READ_ADDR == 0xA1U &&
               PS_APP_HDMI_DDC_SEGMENT_WIRE_WRITE_ADDR == 0x60U,
               "CTS E-DDC wire addresses");
#endif

#endif
