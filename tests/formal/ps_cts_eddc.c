#include <assert.h>
#include <stdint.h>

#include "Hdmi/Inc/ps_app_edid.h"
#include "Hdmi/Inc/ps_app_hdmi_ddc_contract.h"

extern uint8_t nondet_uchar(void);
extern uint16_t nondet_ushort(void);

_Static_assert(PS_APP_HDMI_DDC_I2C_SCL_HZ <= 100000U,
               "CTS 7-1 requires at most 100 kHz");
_Static_assert(PS_APP_HDMI_DDC_EDID_BLOCK_SIZE == 128U,
               "E-EDID block length is 128 bytes");
_Static_assert(PS_APP_HDMI_DDC_EDID_WIRE_WRITE_ADDR == 0xA0U,
               "EDID write wire address");
_Static_assert(PS_APP_HDMI_DDC_EDID_WIRE_READ_ADDR == 0xA1U,
               "EDID read wire address");
_Static_assert(PS_APP_HDMI_DDC_SEGMENT_WIRE_WRITE_ADDR == 0x60U,
               "E-DDC segment pointer wire address");

void harness_eddc_location_all_u16(void)
{
    uint16_t block_index = nondet_ushort();
    uint8_t null_flags = nondet_uchar();
    uint8_t segment = 0xA5U;
    uint8_t offset = 0x5AU;
    uint8_t *segment_out = ((null_flags & 1U) != 0U) ? 0 : &segment;
    uint8_t *offset_out = ((null_flags & 2U) != 0U) ? 0 : &offset;
    uint8_t actual = PsAppHdmiEdid_GetEddcLocation(
        block_index, segment_out, offset_out);
    uint8_t expected = ((segment_out != 0) && (offset_out != 0) &&
                        (block_index <= 255U)) ? 1U : 0U;

    assert(actual == expected);
    if (expected != 0U) {
        assert(segment == (uint8_t)(block_index >> 1));
        assert(offset == (((block_index & 1U) != 0U) ? 128U : 0U));
    } else {
        assert(segment == 0xA5U);
        assert(offset == 0x5AU);
    }
}

void harness_cts_ddc_contract_constants(void)
{
    assert(PS_APP_HDMI_DDC_I2C_SCL_HZ <= PS_APP_HDMI_DDC_CTS_MAX_SCL_HZ);
    assert(PS_APP_HDMI_DDC_EDID_BLOCK_SIZE == 128U);
    assert(PS_APP_HDMI_DDC_EDID_WIRE_WRITE_ADDR == 0xA0U);
    assert(PS_APP_HDMI_DDC_EDID_WIRE_READ_ADDR == 0xA1U);
    assert(PS_APP_HDMI_DDC_SEGMENT_WIRE_WRITE_ADDR == 0x60U);
}

extern uint8_t nondet_uchar(void);

void harness_edid_checksum_all_byte_values(void)
{
    uint8_t block[PS_APP_EDID_BLOCK_SIZE];
    uint32_t reference_sum = 0U;
    uint32_t index;
    uint8_t actual;

    for (index = 0U; index < PS_APP_EDID_BLOCK_SIZE; ++index) {
        block[index] = nondet_uchar();
        reference_sum += block[index];
    }
    actual = PsAppHdmiEdid_ChecksumValid(block);
    assert(actual == (((reference_sum & 0xffU) == 0U) ? 1U : 0U));
}
