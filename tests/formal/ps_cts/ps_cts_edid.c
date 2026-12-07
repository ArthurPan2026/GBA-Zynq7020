#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "Video/Lib/Inc/video_edid.h"

extern uint8_t nondet_uchar(void);

typedef struct {
    uint8_t blocks[4][VIDEO_EDID_BLOCK_SIZE];
    uint8_t fail_mask;
    uint8_t corrupt_mask;
    uint8_t trace[8];
    uint8_t trace_count;
    uint8_t trace_overflow;
    uint8_t bad_index;
} EdidFixture;

static EdidFixture fixture;
static VideoEdidSinkCaps parsed_sink;

static void set_checksum(uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    uint32_t sum = 0U;
    uint32_t index;
    block[127] = 0U;
    for (index = 0U; index < 127U; ++index)
        sum += block[index];
    block[127] = (uint8_t)(0U - sum);
}

static void make_base(uint8_t block[VIDEO_EDID_BLOCK_SIZE],
                      uint8_t extension_count)
{
    memset(block, 0, VIDEO_EDID_BLOCK_SIZE);
    block[0] = 0x00U;
    memset(&block[1], 0xff, 6U);
    block[7] = 0x00U;
    block[18] = 1U;
    block[19] = 3U;
    block[126] = extension_count;
    set_checksum(block);
}

static void make_cta_hdmi_vsdb(uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    memset(block, 0, VIDEO_EDID_BLOCK_SIZE);
    block[0] = 0x02U;
    block[1] = 0x03U;
    block[2] = 11U;
    block[4] = 0x66U; /* HDMI VSDB, six-byte payload (CTS 7-1 fixture). */
    block[5] = 0x03U;  /* HDMI Licensing OUI, little endian. */
    block[6] = 0x0cU;
    block[7] = 0x00U;
    block[8] = 0x10U;  /* Physical address payload. */
    block[9] = 0x00U;
    block[10] = 0x00U;
    set_checksum(block);
}

static void make_cta_single_dtd(uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    uint8_t *dtd;
    memset(block, 0, VIDEO_EDID_BLOCK_SIZE);
    block[0] = 0x02U;
    block[1] = 0x03U;
    block[2] = 4U;
    block[3] = 1U;
    dtd = &block[4];
    dtd[0] = 0x01U;
    dtd[1] = 0x1dU; /* 74.25 MHz. */
    dtd[2] = 0x00U;
    dtd[3] = 0x72U; /* 370 horizontal blank pixels. */
    dtd[4] = 0x51U; /* 1280 active, high bits of 370 blank. */
    dtd[5] = 0xd0U; /* 720 active. */
    dtd[6] = 0x1eU; /* 30 vertical blank lines. */
    dtd[7] = 0x20U;
    dtd[8] = 0x6eU; /* H sync offset 110. */
    dtd[9] = 0x28U; /* H sync width 40. */
    dtd[10] = 0x55U; /* V sync offset/width 5/5. */
    dtd[11] = 0x00U;
    dtd[17] = 0x1eU; /* Digital separate sync, positive H/V. */
    set_checksum(block);
}

static void build_two_block_fixture(void)
{
    memset(&fixture, 0, sizeof(fixture));
    make_base(fixture.blocks[0], 1U);
    make_cta_hdmi_vsdb(fixture.blocks[1]);
}

static void build_four_block_map_fixture(void)
{
    memset(&fixture, 0, sizeof(fixture));
    make_base(fixture.blocks[0], 3U);
    fixture.blocks[1][0] = 0xf0U;
    fixture.blocks[1][1] = 0x02U; /* Block 2 is the first CEA extension. */
    set_checksum(fixture.blocks[1]);
    make_cta_hdmi_vsdb(fixture.blocks[2]);
    make_cta_single_dtd(fixture.blocks[3]);
}

static int fixture_read_block(void *context, uint8_t block_index,
                              uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    EdidFixture *state = (EdidFixture *)context;
    if (state == 0) {
        return -1;
    }
    if (state->trace_count < sizeof(state->trace)) {
        state->trace[state->trace_count] = block_index;
        state->trace_count++;
    } else {
        state->trace_overflow = 1U;
    }
    if (block_index >= 4U) {
        state->bad_index = 1U;
        return -1;
    }
    if ((state->fail_mask & (uint8_t)(1U << block_index)) != 0U) {
        return -1;
    }
    memcpy(block, state->blocks[block_index], VIDEO_EDID_BLOCK_SIZE);
    if ((state->corrupt_mask & (uint8_t)(1U << block_index)) != 0U) {
        block[127] ^= 1U;
    }
    return 0;
}

static uint8_t block_bad(uint8_t index)
{
    uint8_t bit = (uint8_t)(1U << index);
    return (((fixture.fail_mask | fixture.corrupt_mask) & bit) != 0U) ? 1U : 0U;
}

void harness_cts_7_1_two_block_all_read_outcomes(void)
{
    VideoEdidReader reader;
    VideoEdidStatus status;
    fixture.fail_mask = (uint8_t)(nondet_uchar() & 0x0fU);
    fixture.corrupt_mask = (uint8_t)(nondet_uchar() & 0x0fU);
    build_two_block_fixture();
    reader.read_block = fixture_read_block;
    reader.context = &fixture;
    status = VideoEdid_ReadSink(&reader, &parsed_sink);

    assert(fixture.bad_index == 0U);
    assert(fixture.trace_overflow == 0U);
    assert(fixture.trace_count >= 1U && fixture.trace_count <= 2U);
    assert(fixture.trace[0] == 0U);

    if (block_bad(0U) != 0U) {
        assert(fixture.trace_count == 1U);
        assert((status == VIDEO_EDID_STATUS_READ_ERROR) ||
               (status == VIDEO_EDID_STATUS_BAD_CHECKSUM));
        assert(parsed_sink.base_valid == 0U);
        assert(parsed_sink.required_cea_valid == 0U);
    } else {
        assert(fixture.trace_count == 2U);
        assert(fixture.trace[1] == 1U);
        assert(parsed_sink.base_valid == 1U);
        if (block_bad(1U) != 0U) {
            assert(status == VIDEO_EDID_STATUS_DEGRADED);
            assert(parsed_sink.required_cea_valid == 0U);
            assert(parsed_sink.hdmi_vsdb_present == 0U);
        } else {
            assert(status == VIDEO_EDID_STATUS_OK);
            assert(parsed_sink.required_cea_valid == 1U);
            assert(parsed_sink.required_cea_block_index == 1U);
            assert(parsed_sink.hdmi_vsdb_present == 1U);
        }
    }
}

void harness_cts_7_1_four_block_map_all_read_outcomes(void)
{
    VideoEdidReader reader;
    VideoEdidStatus status;
    fixture.fail_mask = (uint8_t)(nondet_uchar() & 0x0fU);
    fixture.corrupt_mask = (uint8_t)(nondet_uchar() & 0x0fU);
    build_four_block_map_fixture();
    reader.read_block = fixture_read_block;
    reader.context = &fixture;
    status = VideoEdid_ReadSink(&reader, &parsed_sink);

    assert(fixture.bad_index == 0U);
    assert(fixture.trace_overflow == 0U);
    assert(fixture.trace_count >= 1U && fixture.trace_count <= 4U);
    assert(fixture.trace[0] == 0U);

    if (block_bad(0U) != 0U) {
        assert(fixture.trace_count == 1U);
        assert((status == VIDEO_EDID_STATUS_READ_ERROR) ||
               (status == VIDEO_EDID_STATUS_BAD_CHECKSUM));
        assert(parsed_sink.base_valid == 0U);
        assert(parsed_sink.required_cea_valid == 0U);
    } else {
        assert(parsed_sink.base_valid == 1U);
        assert(fixture.trace_count >= 2U);
        assert(fixture.trace[1] == 1U);
        if (block_bad(1U) != 0U) {
            assert(status == VIDEO_EDID_STATUS_DEGRADED);
            assert(parsed_sink.required_cea_valid == 0U);
            assert(parsed_sink.hdmi_vsdb_present == 0U);
        } else {
            assert(fixture.trace_count >= 3U);
            assert(fixture.trace[2] == 2U);
            if (block_bad(2U) != 0U) {
                assert(status == VIDEO_EDID_STATUS_DEGRADED);
                assert(parsed_sink.required_cea_valid == 0U);
                assert(parsed_sink.hdmi_vsdb_present == 0U);
            } else {
                assert(fixture.trace_count == 4U);
                assert(fixture.trace[3] == 3U);
                assert(status == VIDEO_EDID_STATUS_OK);
                assert(parsed_sink.required_cea_valid == 1U);
                assert(parsed_sink.required_cea_block_index == 2U);
                assert(parsed_sink.hdmi_vsdb_present == 1U);
                assert(parsed_sink.detailed_timing_count == 0U);
                assert(parsed_sink.optional_extension_error_count ==
                       ((block_bad(3U) != 0U) ? 1U : 0U));
            }
        }
    }
}
