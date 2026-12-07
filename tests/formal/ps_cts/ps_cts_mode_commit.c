#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "Video/Inc/ps_app_video_mode_logic.h"

extern uint8_t nondet_uchar(void);
extern uint16_t nondet_ushort(void);
extern uint32_t nondet_uint(void);

typedef struct {
    uint32_t status;
    uint32_t control;
    uint32_t write_offsets[9];
    uint32_t write_values[9];
    uint32_t write_count;
    uint8_t write_overflow;
} FormalVideoIo;

static uint32_t formal_read_reg(void *context, uint32_t offset)
{
    FormalVideoIo *io = (FormalVideoIo *)context;
    if (offset == PS_APP_VIDEO_MODE_REG_STATUS)
        return io->status;
    if (offset == PS_APP_VIDEO_MODE_REG_CTRL)
        return io->control;
    return 0U;
}

static void formal_write_reg(void *context, uint32_t offset, uint32_t value)
{
    FormalVideoIo *io = (FormalVideoIo *)context;
    if (io->write_count < 9U) {
        io->write_offsets[io->write_count] = offset;
        io->write_values[io->write_count] = value;
        io->write_count++;
    } else {
        io->write_overflow = 1U;
    }
}

static void assume_supported_input(uint16_t width, uint16_t height)
{
    __CPROVER_assume(
        ((width == 240U) && (height == 160U)) ||
        ((width == 640U) && (height == 480U)) ||
        ((width == 1280U) && (height == 720U)) ||
        ((width == 1920U) && (height == 1080U)));
}

static void make_io(FormalVideoIo *fake, PsAppVideoModeRegisterIo *io)
{
    io->read_reg = formal_read_reg;
    io->write_reg = formal_write_reg;
    io->context = fake;
}

void harness_video_mode_register_status_all_words(void)
{
    FormalVideoIo fake;
    PsAppVideoModeRegisterIo io;
    PsAppVideoModeStatus decoded;
    uint32_t value = nondet_uint();

    memset(&fake, 0, sizeof(fake));
    fake.status = value;
    make_io(&fake, &io);

    assert(PsAppVideoMode_ReadStatus(&io, &decoded) == PS_APP_VIDEO_MODE_OK);
    assert(decoded.active_mode ==
           (uint8_t)((value & PS_APP_VIDEO_MODE_STATUS_MODE_MASK) >>
                     PS_APP_VIDEO_MODE_STATUS_MODE_SHIFT));
    assert(decoded.busy ==
           (((value & PS_APP_VIDEO_MODE_STATUS_MODE_BUSY) != 0U) ? 1U : 0U));
    assert(decoded.error ==
           (((value & PS_APP_VIDEO_MODE_STATUS_MODE_ERROR) != 0U) ? 1U : 0U));
}

void harness_video_mode_commit_atomic_register_protocol(void)
{
    FormalVideoIo fake;
    PsAppVideoModeRegisterIo io;
    PsAppVideoModeProfile profile;
    uint8_t mode = nondet_uchar();
    uint8_t submit_mode = nondet_uchar();
    uint16_t source_width = nondet_ushort();
    uint16_t source_height = nondet_ushort();
    uint32_t stride = nondet_uint();
    uint32_t frame0 = nondet_uint();
    uint32_t expected_control;
    uint32_t minimum_stride;
    uint32_t index;
    int result;

    __CPROVER_assume(mode < PS_APP_VIDEO_MODE_COUNT);
    __CPROVER_assume(submit_mode <= 1U);
    assume_supported_input(source_width, source_height);
    minimum_stride = (uint32_t)source_width * 4U;
    __CPROVER_assume(stride >= minimum_stride);
    memset(&fake, 0, sizeof(fake));
    fake.status = nondet_uint();
    __CPROVER_assume(
        (fake.status & PS_APP_VIDEO_MODE_STATUS_VIDEO_BUSY) == 0U);
    fake.control = nondet_uint();
    make_io(&fake, &io);

    assert(PsAppVideoMode_Compute(mode, source_width, source_height,
                                  &profile) == PS_APP_VIDEO_MODE_OK);
    result = (submit_mode != 0U) ?
        PsAppVideoMode_Commit(&io, &profile, source_width, source_height,
                              stride, frame0) :
        PsAppVideoMode_CommitScalerOnly(&io, &profile, source_width,
                                        source_height, stride, frame0);

    if ((submit_mode != 0U) &&
        ((fake.status & PS_APP_VIDEO_MODE_STATUS_MODE_BUSY) != 0U)) {
        assert(result == PS_APP_VIDEO_MODE_ERR_BUSY);
        assert(fake.write_count == 0U);
    } else {
        assert(result == PS_APP_VIDEO_MODE_OK);
        assert(fake.write_count == 9U);
        assert(fake.write_overflow == 0U);
        assert(fake.write_offsets[0] == PS_APP_VIDEO_MODE_REG_SIZE);
        assert(fake.write_values[0] ==
               (((uint32_t)source_height << 16) | source_width));
        assert(fake.write_offsets[1] == PS_APP_VIDEO_MODE_REG_STRIDE);
        assert(fake.write_values[1] == stride);
        assert(fake.write_offsets[2] == PS_APP_VIDEO_MODE_REG_BRAM_BASE);
        assert(fake.write_values[2] == frame0);
        assert(fake.write_offsets[3] == PS_APP_VIDEO_MODE_REG_ACTIVE_CFG);
        assert(fake.write_values[3] ==
               (((uint32_t)profile.active_height << 16) | profile.active_width));
        assert(fake.write_offsets[4] == PS_APP_VIDEO_MODE_REG_OFFSETS);
        assert(fake.write_values[4] ==
               (((uint32_t)profile.y_offset << 16) | profile.x_offset));
        assert(fake.write_offsets[5] == PS_APP_VIDEO_MODE_REG_SOURCE_ORIGIN);
        assert(fake.write_values[5] ==
               (((uint32_t)profile.source_y_origin << 16) |
                profile.source_x_origin));
        assert(fake.write_offsets[6] == PS_APP_VIDEO_MODE_REG_X_RATIO);
        assert(fake.write_values[6] ==
               (((uint32_t)profile.source_x_rem << 16) |
                profile.source_x_step));
        assert(fake.write_offsets[7] == PS_APP_VIDEO_MODE_REG_Y_RATIO);
        assert(fake.write_values[7] ==
               (((uint32_t)profile.source_y_rem << 16) |
                profile.source_y_step));
        assert(fake.write_offsets[8] == PS_APP_VIDEO_MODE_REG_CTRL);

        expected_control = fake.control & PS_APP_VIDEO_MODE_CTRL_HDMI_LINK;
        expected_control |= PS_APP_VIDEO_MODE_CTRL_ENABLE |
                            PS_APP_VIDEO_MODE_CTRL_SOURCE_VDMA |
                            PS_APP_VIDEO_MODE_CTRL_SCALE_NEAREST |
                            PS_APP_VIDEO_MODE_CTRL_FORMAT_XRGB8888 |
                            ((uint32_t)mode <<
                             PS_APP_VIDEO_MODE_CTRL_MODE_SHIFT) |
                            PS_APP_VIDEO_MODE_CTRL_CLEAR_ERRORS |
                            PS_APP_VIDEO_MODE_CTRL_COMMIT;
        if (submit_mode != 0U)
            expected_control |= PS_APP_VIDEO_MODE_CTRL_MODE_COMMIT;
        assert(fake.write_values[8] == expected_control);
    }
}

void harness_video_mode_commit_rejects_every_profile_field_corruption(void)
{
    FormalVideoIo fake;
    PsAppVideoModeRegisterIo io;
    PsAppVideoModeProfile profile;
    uint8_t mode = nondet_uchar();
    uint8_t corrupt_field = nondet_uchar();
    uint16_t source_width = nondet_ushort();
    uint16_t source_height = nondet_ushort();
    uint32_t stride;
    uint32_t frame0 = nondet_uint();

    __CPROVER_assume(mode < PS_APP_VIDEO_MODE_COUNT);
    __CPROVER_assume(corrupt_field <= 13U);
    assume_supported_input(source_width, source_height);
    stride = (uint32_t)source_width * 4U;
    assert(PsAppVideoMode_Compute(mode, source_width, source_height,
                                  &profile) == PS_APP_VIDEO_MODE_OK);

    switch (corrupt_field) {
    case 0U: profile.mode_id ^= 0x80U; break;
    case 1U: profile.vic ^= 1U; break;
    case 2U: profile.output_width ^= 1U; break;
    case 3U: profile.output_height ^= 1U; break;
    case 4U: profile.active_width ^= 1U; break;
    case 5U: profile.active_height ^= 1U; break;
    case 6U: profile.x_offset ^= 1U; break;
    case 7U: profile.y_offset ^= 1U; break;
    case 8U: profile.source_x_origin ^= 1U; break;
    case 9U: profile.source_y_origin ^= 1U; break;
    case 10U: profile.source_x_step ^= 1U; break;
    case 11U: profile.source_x_rem ^= 1U; break;
    case 12U: profile.source_y_step ^= 1U; break;
    default: profile.source_y_rem ^= 1U; break;
    }

    memset(&fake, 0, sizeof(fake));
    make_io(&fake, &io);
    assert(PsAppVideoMode_Commit(&io, &profile, source_width, source_height,
                                 stride, frame0) ==
           PS_APP_VIDEO_MODE_ERR_ARGUMENT);
    assert(fake.write_count == 0U);
    assert(fake.write_overflow == 0U);
}

void harness_video_mode_commit_rejects_short_stride(void)
{
    FormalVideoIo fake;
    PsAppVideoModeRegisterIo io;
    PsAppVideoModeProfile profile;
    uint8_t mode = nondet_uchar();
    uint16_t source_width = nondet_ushort();
    uint16_t source_height = nondet_ushort();
    uint32_t frame0 = nondet_uint();
    uint32_t stride;

    __CPROVER_assume(mode < PS_APP_VIDEO_MODE_COUNT);
    assume_supported_input(source_width, source_height);
    stride = ((uint32_t)source_width * 4U) - 1U;
    assert(PsAppVideoMode_Compute(mode, source_width, source_height,
                                  &profile) == PS_APP_VIDEO_MODE_OK);
    memset(&fake, 0, sizeof(fake));
    make_io(&fake, &io);
    assert(PsAppVideoMode_Commit(&io, &profile, source_width, source_height,
                                 stride, frame0) ==
           PS_APP_VIDEO_MODE_ERR_ARGUMENT);
    assert(fake.write_count == 0U);
}
