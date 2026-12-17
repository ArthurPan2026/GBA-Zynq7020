#include "video_edid.h"

#include <string.h>

#define EDID_EXTENSION_CTA 0x02U
#define EDID_EXTENSION_BLOCK_MAP 0xf0U
#define CTA_TAG_AUDIO 1U
#define CTA_TAG_VIDEO 2U
#define CTA_TAG_VENDOR 3U
#define CTA_TAG_SPEAKER 4U
#define CTA_TAG_EXTENDED 7U
#define CTA_HDMI_OUI 0x000c03U
#define CTA_BASIC_AUDIO_BIT 0x40U
#define CTA_UNDERSCAN_BIT 0x80U
#define CTA_YCBCR444_BIT 0x20U
#define CTA_YCBCR422_BIT 0x10U
#define CTA_SVD_NATIVE_BIT 0x80U
#define CTA_NATIVE_DTD_MASK 0x0fU
#define EDID_DVI_BASELINE_KHZ 165000U

static uint8_t VideoEdid_Checksum(const uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    uint32_t sum = 0U;
    uint32_t index;
    for (index = 0U; index < VIDEO_EDID_BLOCK_SIZE; ++index)
        sum += block[index];
    return (uint8_t)sum;
}

static int VideoEdid_IsZero(const uint8_t *data, size_t length)
{
    size_t index;
    for (index = 0U; index < length; ++index) {
        if (data[index] != 0U)
            return 0;
    }
    return 1;
}

static VideoEdidStatus VideoEdid_ParseTiming(const uint8_t descriptor[18],
                                             VideoEdidTiming *timing)
{
    uint32_t pixel_clock_10khz;
    uint8_t high_h;
    uint8_t high_v;
    uint8_t flags;
    if ((descriptor == 0) || (timing == 0))
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;

    pixel_clock_10khz = (uint32_t)descriptor[0] |
                        ((uint32_t)descriptor[1] << 8);
    if (pixel_clock_10khz == 0U)
        return VIDEO_EDID_STATUS_MALFORMED;

    memset(timing, 0, sizeof(*timing));
    high_h = descriptor[4];
    high_v = descriptor[7];
    timing->pixel_clock_khz = pixel_clock_10khz * 10U;
    timing->h_active = (uint16_t)((uint16_t)descriptor[2] |
                                  ((uint16_t)(high_h & 0xf0U) << 4));
    timing->h_blank = (uint16_t)((uint16_t)descriptor[3] |
                                 ((uint16_t)(high_h & 0x0fU) << 8));
    timing->v_active = (uint16_t)((uint16_t)descriptor[5] |
                                  ((uint16_t)(high_v & 0xf0U) << 4));
    timing->v_blank = (uint16_t)((uint16_t)descriptor[6] |
                                 ((uint16_t)(high_v & 0x0fU) << 8));
    timing->h_sync_offset = (uint16_t)((uint16_t)descriptor[8] |
                                       ((uint16_t)(descriptor[11] & 0xc0U) << 2));
    timing->h_sync_width = (uint16_t)((uint16_t)descriptor[9] |
                                      ((uint16_t)(descriptor[11] & 0x30U) << 4));
    timing->v_sync_offset = (uint16_t)((uint16_t)((descriptor[10] >> 4) & 0x0fU) |
                                       ((uint16_t)(descriptor[11] & 0x0cU) << 2));
    timing->v_sync_width = (uint16_t)((uint16_t)(descriptor[10] & 0x0fU) |
                                      ((uint16_t)(descriptor[11] & 0x03U) << 4));
    flags = descriptor[17];
    timing->interlaced = (uint8_t)((flags >> 7) & 1U);
    timing->sync_type = (uint8_t)((flags >> 3) & 3U);
    if (timing->sync_type == 3U) {
        timing->vsync_positive = (uint8_t)((flags >> 2) & 1U);
        timing->hsync_positive = (uint8_t)((flags >> 1) & 1U);
    }

    if ((timing->h_active == 0U) || (timing->v_active == 0U) ||
        (timing->h_blank == 0U) || (timing->v_blank == 0U) ||
        (timing->h_sync_width == 0U) || (timing->v_sync_width == 0U) ||
        ((uint32_t)timing->h_sync_offset + timing->h_sync_width > timing->h_blank) ||
        ((uint32_t)timing->v_sync_offset + timing->v_sync_width > timing->v_blank))
        return VIDEO_EDID_STATUS_MALFORMED;
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_AddTiming(VideoEdidSinkCaps *sink,
                                           const uint8_t descriptor[18],
                                           uint8_t preferred)
{
    VideoEdidTiming timing;
    VideoEdidStatus status;
    if ((descriptor[0] == 0U) && (descriptor[1] == 0U))
        return VIDEO_EDID_STATUS_OK;
    if (sink->detailed_timing_count >= VIDEO_EDID_MAX_DETAILED_TIMINGS)
        return VIDEO_EDID_STATUS_CAPACITY;
    status = VideoEdid_ParseTiming(descriptor, &timing);
    if (status != VIDEO_EDID_STATUS_OK)
        return status;
    sink->detailed_timings[sink->detailed_timing_count] = timing;
    sink->detailed_timing_count++;
    if ((preferred != 0U) && (sink->preferred_timing_valid == 0U)) {
        sink->preferred_timing = timing;
        sink->preferred_timing_valid = 1U;
    }
    return VIDEO_EDID_STATUS_OK;
}

static void VideoEdid_ParseBaseChromaticity(
    const uint8_t block[VIDEO_EDID_BLOCK_SIZE], VideoEdidSinkCaps *sink)
{
    uint8_t low_a = block[25];
    uint8_t low_b = block[26];
    uint8_t index;
    for (index = 0U; index < 8U; ++index) {
        uint8_t high = block[27U + index];
        uint8_t low;
        if (index < 4U)
            low = (uint8_t)((low_a >> (6U - (2U * index))) & 3U);
        else
            low = (uint8_t)((low_b >> (6U - (2U * (index - 4U)))) & 3U);
        sink->base_chromaticity_xy_1024[index] =
            (uint16_t)(((uint16_t)high << 2) | low);
    }
}

static VideoEdidStatus VideoEdid_ParseBase(
    const uint8_t block[VIDEO_EDID_BLOCK_SIZE], VideoEdidSinkCaps *sink)
{
    uint32_t index;
    VideoEdid_ParseBaseChromaticity(block, sink);
    for (index = 0U; index < 4U; ++index) {
        const uint8_t *descriptor = &block[54U + (index * 18U)];
        uint8_t preferred = (uint8_t)(
            (index == 0U) && ((block[24] & 0x02U) != 0U) &&
            ((block[18] > 1U) || ((block[18] == 1U) && (block[19] >= 3U))));
        VideoEdidStatus status = VideoEdid_AddTiming(sink, descriptor, preferred);
        if (status != VIDEO_EDID_STATUS_OK)
            return status;
    }
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_ParseSadBlock(const uint8_t *payload,
                                                uint8_t length,
                                                VideoEdidSinkCaps *sink)
{
    uint32_t offset;
    if ((length == 0U) || ((length % 3U) != 0U))
        return VIDEO_EDID_STATUS_MALFORMED;
    for (offset = 0U; offset < length; offset += 3U) {
        VideoEdidAudioSad sad;
        uint8_t first = payload[offset];
        sad.format_code = (uint8_t)((first >> 3) & 0x0fU);
        sad.channels = (uint8_t)((first & 0x07U) + 1U);
        sad.sample_rates = payload[offset + 1U];
        sad.format_specific = payload[offset + 2U];
        if ((sad.format_code == 0U) || (sad.sample_rates == 0U) ||
            ((sad.sample_rates & 0x80U) != 0U))
            return VIDEO_EDID_STATUS_MALFORMED;
        if ((sad.format_code == 1U) &&
            (((sad.format_specific & 0x07U) == 0U) ||
             ((sad.format_specific & 0xf8U) != 0U)))
            return VIDEO_EDID_STATUS_MALFORMED;
        if (sink != 0) {
            if (sink->audio_sad_count >= VIDEO_EDID_MAX_SADS)
                return VIDEO_EDID_STATUS_CAPACITY;
            sink->audio_sads[sink->audio_sad_count] = sad;
            sink->audio_sad_count++;
        }
    }
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_ParseVideoBlock(const uint8_t *payload,
                                                 uint8_t length,
                                                 VideoEdidSinkCaps *sink)
{
    uint32_t offset;
    if (length == 0U)
        return VIDEO_EDID_STATUS_MALFORMED;
    for (offset = 0U; offset < length; ++offset) {
        uint8_t svd = payload[offset];
        uint8_t is_native;
        uint8_t vic;
        if ((svd == 0U) || (svd == 0x80U) || (svd >= 254U))
            return VIDEO_EDID_STATUS_MALFORMED;
        /* CTA-861-G: 1..64 non-native, 129..192 native (VIC 1..64),
         * 65..127 non-native, 193..253 non-native high VICs (>127). */
        if (svd >= 193U)
            continue;
        is_native = (uint8_t)((svd >= 129U) && (svd <= 192U));
        vic = is_native ? (uint8_t)(svd & 0x7fU) : svd;
        if (sink != 0) {
            sink->supported_vic[vic] = 1U;
            sink->explicitly_advertised_vic[vic] = 1U;
            if (is_native != 0U)
                sink->native_vic[vic] = 1U;
        }
    }
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_ParseVendorBlock(const uint8_t *payload,
                                                   uint8_t length,
                                                   VideoEdidSinkCaps *sink)
{
    uint32_t oui;
    uint16_t max_clock;
    if (length < 3U)
        return VIDEO_EDID_STATUS_MALFORMED;
    oui = (uint32_t)payload[0] |
          ((uint32_t)payload[1] << 8) |
          ((uint32_t)payload[2] << 16);
    if (oui != CTA_HDMI_OUI)
        return VIDEO_EDID_STATUS_OK;
    if (length < 5U)
        return VIDEO_EDID_STATUS_MALFORMED;
    if (sink == 0)
        return VIDEO_EDID_STATUS_OK;
    sink->hdmi_vsdb_present = 1U;
    /* HDMI 1.4b Table 8-16 Byte #7 is Max_TMDS_Clock. The vendor
     * block header and three-byte OUI precede it, so payload[6] carries it.
     * The field is optional; zero means no maximum is indicated.
     */
    if (length < 7U)
        return VIDEO_EDID_STATUS_OK;
    if (payload[6] == 0U)
        return VIDEO_EDID_STATUS_OK;
    max_clock = (uint16_t)payload[6] * 5U;
    if ((sink->max_tmds_clock_mhz == 0U) ||
        (max_clock < sink->max_tmds_clock_mhz))
        sink->max_tmds_clock_mhz = max_clock;
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_ParseExtendedBlock(const uint8_t *payload,
                                                     uint8_t length,
                                                     VideoEdidSinkCaps *sink)
{
    uint8_t tag;
    uint32_t offset;
    if (length == 0U)
        return VIDEO_EDID_STATUS_MALFORMED;
    tag = payload[0];
    if (tag == 0x00U) {
        if (length != 2U)
            return VIDEO_EDID_STATUS_MALFORMED;
        if (sink != 0) {
            /* HDMI 1.4b Table 8-23: VCDB byte 3 (payload[1]) bit 7 is QY, bit 6 is QS. */
            sink->vcdb_present = 1U;
            sink->rgb_quantization_selectable =
                (uint8_t)((payload[1] >> 6) & 1U);
            sink->ycc_quantization_selectable =
                (uint8_t)((payload[1] >> 7) & 1U);
        }
    } else if (tag == 0x05U) {
        if (length != 3U)
            return VIDEO_EDID_STATUS_MALFORMED;
        if (sink != 0) {
            sink->colorimetry_data_block_present = 1U;
            sink->extended_colorimetry_flags |= payload[1];
            sink->colorimetry_metadata_profiles |= payload[2];
        }
    } else if (tag == 0x0eU) {
        if (length < 2U)
            return VIDEO_EDID_STATUS_MALFORMED;
        for (offset = 1U; offset < length; ++offset) {
            if ((payload[offset] & 0x7fU) == 0U)
                return VIDEO_EDID_STATUS_MALFORMED;
        }
    } else if (tag == 0x0fU) {
        if (length < 2U)
            return VIDEO_EDID_STATUS_MALFORMED;
    }
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_ParseCta(const uint8_t block[VIDEO_EDID_BLOCK_SIZE],
                                           VideoEdidSinkCaps *sink)
{
    uint8_t revision = block[1];
    uint8_t dtd_offset = block[2];
    uint8_t native_dtd_count = (uint8_t)(block[3] & CTA_NATIVE_DTD_MASK);
    uint32_t cursor;

    if (revision == 0U)
        return VIDEO_EDID_STATUS_MALFORMED;
    if (sink != 0) {
        sink->cta_underscan |= (uint8_t)((block[3] & CTA_UNDERSCAN_BIT) != 0U);
        sink->basic_audio |= (uint8_t)((block[3] & CTA_BASIC_AUDIO_BIT) != 0U);
        sink->ycbcr444_supported |=
            (uint8_t)((block[3] & CTA_YCBCR444_BIT) != 0U);
        sink->ycbcr422_supported |=
            (uint8_t)((block[3] & CTA_YCBCR422_BIT) != 0U);
    }

    if (dtd_offset == 0U) {
        if ((native_dtd_count != 0U) ||
            !VideoEdid_IsZero(&block[4], 123U))
            return VIDEO_EDID_STATUS_MALFORMED;
        return VIDEO_EDID_STATUS_OK;
    }
    if ((dtd_offset < 4U) || (dtd_offset > 127U))
        return VIDEO_EDID_STATUS_MALFORMED;

    cursor = 4U;
    while (cursor < dtd_offset) {
        uint8_t header = block[cursor];
        uint8_t tag = (uint8_t)(header >> 5);
        uint8_t length = (uint8_t)(header & 0x1fU);
        const uint8_t *payload = &block[cursor + 1U];
        VideoEdidStatus status = VIDEO_EDID_STATUS_OK;
        if ((cursor + 1U + length) > dtd_offset)
            return VIDEO_EDID_STATUS_MALFORMED;
        switch (tag) {
        case 0U:
            if (length != 0U)
                return VIDEO_EDID_STATUS_MALFORMED;
            break;
        case CTA_TAG_AUDIO:
            status = VideoEdid_ParseSadBlock(payload, length, sink);
            break;
        case CTA_TAG_VIDEO:
            status = VideoEdid_ParseVideoBlock(payload, length, sink);
            break;
        case CTA_TAG_VENDOR:
            status = VideoEdid_ParseVendorBlock(payload, length, sink);
            break;
        case CTA_TAG_SPEAKER:
            if (length != 3U)
                return VIDEO_EDID_STATUS_MALFORMED;
            if (sink != 0) {
                uint8_t speaker_byte;
                sink->speaker_allocation_valid = 1U;
                for (speaker_byte = 0U; speaker_byte < 3U; ++speaker_byte)
                    sink->speaker_allocation_bitmap[speaker_byte] |=
                        payload[speaker_byte];
            }
            break;
        case CTA_TAG_EXTENDED:
            status = VideoEdid_ParseExtendedBlock(payload, length, sink);
            break;
        default:
            break;
        }
        if (status != VIDEO_EDID_STATUS_OK)
            return status;
        cursor += 1U + length;
    }

    if (native_dtd_count > (uint8_t)((127U - dtd_offset) / 18U))
        return VIDEO_EDID_STATUS_MALFORMED;
    for (cursor = 0U; cursor < native_dtd_count; ++cursor) {
        size_t native_offset = (size_t)dtd_offset + (cursor * 18U);
        if (VideoEdid_IsZero(&block[native_offset], 18U))
            return VIDEO_EDID_STATUS_MALFORMED;
    }
    cursor = dtd_offset;
    while (cursor < 127U) {
        size_t remaining = (size_t)(127U - cursor);
        if (remaining < 18U) {
            if (!VideoEdid_IsZero(&block[cursor], remaining))
                return VIDEO_EDID_STATUS_MALFORMED;
            break;
        }
        if (!VideoEdid_IsZero(&block[cursor], 18U)) {
            VideoEdidTiming timing;
            if ((block[cursor] == 0U) && (block[cursor + 1U] == 0U))
                return VIDEO_EDID_STATUS_MALFORMED;
            if (sink != 0) {
                VideoEdidStatus status =
                    VideoEdid_AddTiming(sink, &block[cursor], 0U);
                if (status != VIDEO_EDID_STATUS_OK)
                    return status;
            } else {
                VideoEdidStatus status =
                    VideoEdid_ParseTiming(&block[cursor], &timing);
                if (status != VIDEO_EDID_STATUS_OK)
                    return status;
            }
        }
        cursor += 18U;
    }
    return VIDEO_EDID_STATUS_OK;
}

static void VideoEdid_SetVIC1Baseline(VideoEdidSinkCaps *sink)
{
    sink->supported_vic[1] = 1U;
    sink->implicitly_supported_vic[1] = 1U;
}

static void VideoEdid_SetBaseError(VideoEdidSinkCaps *sink,
                                    uint16_t block_index)
{
    if (block_index < VIDEO_EDID_TOTAL_BLOCKS) {
        uint8_t byte_index = (uint8_t)(block_index >> 3);
        uint8_t bit = (uint8_t)(1U << (block_index & 7U));
        sink->optional_extension_error_bitmap[byte_index] |= bit;
        if (block_index < VIDEO_EDID_MAX_BLOCKS)
            sink->optional_extension_error_mask |= (uint8_t)(1U << block_index);
    }
    if (sink->optional_extension_error_count != 0xffffU)
        sink->optional_extension_error_count++;
}

static VideoEdidStatus VideoEdid_ReadOneExtension(
    const VideoEdidReader *reader, uint16_t block_index,
    uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    if (reader->read_block(reader->context, (uint8_t)block_index, block) != 0)
        return VIDEO_EDID_STATUS_READ_ERROR;
    if (VideoEdid_Checksum(block) != 0U)
        return VIDEO_EDID_STATUS_BAD_CHECKSUM;
    return VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_CommitRequiredCta(
    const uint8_t block[VIDEO_EDID_BLOCK_SIZE], uint16_t block_index,
    VideoEdidSinkCaps *sink)
{
    VideoEdidStatus status = VideoEdid_ParseCta(block, 0);
    if (status != VIDEO_EDID_STATUS_OK)
        return status;
    status = VideoEdid_ParseCta(block, sink);
    if (status != VIDEO_EDID_STATUS_OK)
        return status;
    sink->required_cea_valid = 1U;
    sink->required_cea_block_index = block_index;
    sink->cta_extension_count = 1U;
    return VIDEO_EDID_STATUS_OK;
}

int VideoEdid_DdcReadBlock(void *context, uint8_t index,
                           uint8_t block[VIDEO_EDID_BLOCK_SIZE])
{
    VideoEdidDdc *ddc = context;
    uint8_t segment = index >> 1;
    uint8_t offset = (index & 1U) ? 128U : 0U;
    VideoEdidMessage messages[] = {
        {0x30U, 0U, &segment, 1U},
        {0x50U, 0U, &offset, 1U},
        {0x50U, 1U, block, VIDEO_EDID_BLOCK_SIZE}
    };
    uint32_t id;
    int result;

    if (!ddc || !ddc->connection_id || !ddc->transfer || !block)
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;
    id = ddc->connection_id(ddc->context);
    if (!index)
        ddc->active_id = id;
    if (!id || id != ddc->active_id)
        return VIDEO_EDID_STATUS_HPD_CHANGED;

    /* Legacy monitors need no segment pointer for the first two blocks. */
    result = segment ? ddc->transfer(ddc->context, messages, 3U)
                     : ddc->transfer(ddc->context, messages + 1, 2U);
    if (ddc->connection_id(ddc->context) != id)
        return VIDEO_EDID_STATUS_HPD_CHANGED;
    return result ? VIDEO_EDID_STATUS_READ_ERROR : VIDEO_EDID_STATUS_OK;
}

static VideoEdidStatus VideoEdid_ParseSink(const VideoEdidReader *reader,
                                   VideoEdidSinkCaps *sink)
{
    uint8_t block[VIDEO_EDID_BLOCK_SIZE];
    uint16_t total_blocks;
    uint16_t required_index = VIDEO_EDID_NO_BLOCK;
    uint16_t index;
    uint8_t unknown_before = 0U;
    uint8_t first_extension_unknown = 0U;
    uint8_t optional_scanned = 0U;
    uint8_t map_valid = 0U;
    uint8_t required_failed = 0U;
    uint8_t found_cea = 0U;
    VideoEdidSinkCaps parsed;
    VideoEdidStatus status;

    memset(sink, 0, sizeof(*sink));

    if (reader->read_block(reader->context, 0U, block) != 0)
        return VIDEO_EDID_STATUS_READ_ERROR;
    if (block[0] != 0x00U || block[1] != 0xffU ||
        block[2] != 0xffU || block[3] != 0xffU ||
        block[4] != 0xffU || block[5] != 0xffU ||
        block[6] != 0xffU || block[7] != 0x00U)
        return VIDEO_EDID_STATUS_BAD_HEADER;
    if (VideoEdid_Checksum(block) != 0U)
        return VIDEO_EDID_STATUS_BAD_CHECKSUM;
    if ((block[18] != 1U) || (block[19] > 4U))
        return VIDEO_EDID_STATUS_MALFORMED;

    total_blocks = (uint16_t)block[126] + 1U;
    memset(&parsed, 0, sizeof(parsed));
    parsed.block_count = total_blocks;
    parsed.required_cea_block_index = VIDEO_EDID_NO_BLOCK;
    status = VideoEdid_ParseBase(block, &parsed);
    if (status != VIDEO_EDID_STATUS_OK)
        return status;
    parsed.base_valid = 1U;
    VideoEdid_SetVIC1Baseline(&parsed);
    if (total_blocks == 1U) {
        *sink = parsed;
        return VIDEO_EDID_STATUS_OK;
    }

    /* The first extension can be a block map, a CEA block, or another type. */
    status = VideoEdid_ReadOneExtension(reader, 1U, block);
    if (status != VIDEO_EDID_STATUS_OK) {
        if ((status == VIDEO_EDID_STATUS_BAD_CHECKSUM) &&
            (block[0] == EDID_EXTENSION_CTA)) {
            required_index = 1U;
            found_cea = 1U;
            required_failed = 1U;
        } else {
            VideoEdid_SetBaseError(&parsed, 1U);
            unknown_before = 1U;
            first_extension_unknown = 1U;
        }
    } else if (block[0] == EDID_EXTENSION_CTA) {
        required_index = 1U;
        found_cea = 1U;
        status = VideoEdid_CommitRequiredCta(block, required_index, &parsed);
        if (status != VIDEO_EDID_STATUS_OK)
            required_failed = 1U;
    } else if (block[0] == EDID_EXTENSION_BLOCK_MAP) {
        uint16_t map_limit = total_blocks - 1U;
        uint16_t mapped_cea = VIDEO_EDID_NO_BLOCK;
        if (map_limit > 127U)
            map_limit = 127U;
        map_valid = 1U;
        for (index = 2U; index <= map_limit; ++index) {
            if (block[index - 1U] == EDID_EXTENSION_CTA) {
                mapped_cea = index;
                break;
            }
        }

        if (mapped_cea != VIDEO_EDID_NO_BLOCK) {
            uint16_t prior;
            for (prior = 2U; prior < mapped_cea &&
                 optional_scanned < VIDEO_EDID_MAX_OPTIONAL_SCAN; ++prior) {
                status = VideoEdid_ReadOneExtension(reader, prior, block);
                optional_scanned++;
                if (status != VIDEO_EDID_STATUS_OK) {
                    if ((status == VIDEO_EDID_STATUS_BAD_CHECKSUM) &&
                        (block[0] == EDID_EXTENSION_CTA)) {
                        VideoEdid_SetBaseError(&parsed, 1U);
                        required_index = prior;
                        found_cea = 1U;
                        required_failed = 1U;
                        break;
                    }
                    VideoEdid_SetBaseError(&parsed, prior);
                    continue;
                }
                if (block[0] == EDID_EXTENSION_CTA) {
                    VideoEdid_SetBaseError(&parsed, 1U); /* The map disagrees. */
                    required_index = prior;
                    found_cea = 1U;
                    status = VideoEdid_CommitRequiredCta(block, required_index,
                                                          &parsed);
                    if (status != VIDEO_EDID_STATUS_OK)
                        required_failed = 1U;
                    break;
                }
            }
            if ((required_index == VIDEO_EDID_NO_BLOCK) &&
                (prior < mapped_cea))
                parsed.optional_extensions_truncated = 1U;
            if (found_cea == 0U) {
                required_index = mapped_cea;
                found_cea = 1U;
                status = VideoEdid_ReadOneExtension(reader, required_index, block);
                if (status != VIDEO_EDID_STATUS_OK) {
                    required_failed = 1U;
                } else if (block[0] != EDID_EXTENSION_CTA) {
                    required_failed = 1U;
                } else {
                    status = VideoEdid_CommitRequiredCta(block, required_index,
                                                          &parsed);
                    if (status != VIDEO_EDID_STATUS_OK)
                        required_failed = 1U;
                }
            }
        } else if (total_blocks > 128U) {
            parsed.optional_extensions_truncated = 1U;
            status = VideoEdid_ReadOneExtension(reader, 128U, block);
            if ((status == VIDEO_EDID_STATUS_OK) &&
                (block[0] == EDID_EXTENSION_BLOCK_MAP)) {
                /* E-DDC secondary Block Map (block 128) bytes 1..126 map blocks 129..254; byte 127 is checksum. */
                uint16_t high_limit = total_blocks - 1U;
                uint16_t high_mapped = VIDEO_EDID_NO_BLOCK;
                if (high_limit > 254U)
                    high_limit = 254U;
                for (index = 129U; index <= high_limit; ++index) {
                    if (block[index - 128U] == EDID_EXTENSION_CTA) {
                        high_mapped = index;
                        break;
                    }
                }
                if (high_mapped != VIDEO_EDID_NO_BLOCK) {
                    required_index = high_mapped;
                    found_cea = 1U;
                    status = VideoEdid_ReadOneExtension(reader, required_index, block);
                    if ((status != VIDEO_EDID_STATUS_OK) ||
                        (block[0] != EDID_EXTENSION_CTA) ||
                        (VideoEdid_CommitRequiredCta(block, required_index,
                                                     &parsed) != VIDEO_EDID_STATUS_OK)) {
                        required_failed = 1U;
                    }
                }
            } else {
                for (index = 128U; index < total_blocks; ++index) {
                    if (index > 128U)
                        status = VideoEdid_ReadOneExtension(reader, index, block);
                    if (status != VIDEO_EDID_STATUS_OK) {
                        if ((status == VIDEO_EDID_STATUS_BAD_CHECKSUM) &&
                            (block[0] == EDID_EXTENSION_CTA)) {
                            required_index = index;
                            found_cea = 1U;
                            required_failed = 1U;
                            break;
                        }
                        VideoEdid_SetBaseError(&parsed, index);
                        unknown_before = 1U;
                        continue;
                    }
                    if (block[0] == EDID_EXTENSION_CTA) {
                        required_index = index;
                        found_cea = 1U;
                        if (unknown_before != 0U) {
                            required_failed = 1U;
                        } else {
                            status = VideoEdid_CommitRequiredCta(
                                block, required_index, &parsed);
                            if (status != VIDEO_EDID_STATUS_OK)
                                required_failed = 1U;
                        }
                        break;
                    }
                }
            }
        }
    } else {
        /* A checksum-valid non-CEA block does not prevent DVI or base DTD use. */
    }

    if ((map_valid == 0U) && (found_cea == 0U) &&
        (required_failed == 0U)) {
        for (index = 2U; index < total_blocks; ++index) {
            status = VideoEdid_ReadOneExtension(reader, index, block);
            if (status != VIDEO_EDID_STATUS_OK) {
                if ((status == VIDEO_EDID_STATUS_BAD_CHECKSUM) &&
                    (block[0] == EDID_EXTENSION_CTA)) {
                    required_index = index;
                    found_cea = 1U;
                    required_failed = 1U;
                    break;
                }
                VideoEdid_SetBaseError(&parsed, index);
                unknown_before = 1U;
                continue;
            }
            if (block[0] == EDID_EXTENSION_CTA) {
                required_index = index;
                found_cea = 1U;
                if (unknown_before != 0U) {
                    required_failed = 1U;
                } else {
                    status = VideoEdid_CommitRequiredCta(
                        block, required_index, &parsed);
                    if (status != VIDEO_EDID_STATUS_OK)
                        required_failed = 1U;
                }
                break;
            }
        }
    }

    if ((found_cea == 0U) &&
        ((unknown_before != 0U) || (first_extension_unknown != 0U))) {
        required_failed = 1U;
        if (first_extension_unknown != 0U)
            required_index = 1U;
    }

    if ((found_cea != 0U) && (required_failed == 0U)) {
        uint16_t optional_index = (uint16_t)(required_index + 1U);
        while ((optional_index < total_blocks) &&
               (optional_scanned < VIDEO_EDID_MAX_OPTIONAL_SCAN)) {
            status = VideoEdid_ReadOneExtension(reader, optional_index, block);
            optional_scanned++;
            if (status != VIDEO_EDID_STATUS_OK) {
                VideoEdid_SetBaseError(&parsed, optional_index);
            } else if ((block[0] == EDID_EXTENSION_CTA) &&
                       (VideoEdid_ParseCta(block, 0) != VIDEO_EDID_STATUS_OK)) {
                VideoEdid_SetBaseError(&parsed, optional_index);
            }
            optional_index++;
        }
        if (optional_index < total_blocks)
            parsed.optional_extensions_truncated = 1U;
    } else if ((found_cea == 0U) && (map_valid != 0U)) {
        uint16_t optional_index;
        for (optional_index = 2U; optional_index < total_blocks &&
             optional_scanned < VIDEO_EDID_MAX_OPTIONAL_SCAN; ++optional_index) {
            status = VideoEdid_ReadOneExtension(reader, optional_index, block);
            optional_scanned++;
            if (status != VIDEO_EDID_STATUS_OK) {
                if ((status == VIDEO_EDID_STATUS_BAD_CHECKSUM) &&
                    (block[0] == EDID_EXTENSION_CTA)) {
                    required_index = optional_index;
                    found_cea = 1U;
                    required_failed = 1U;
                    break;
                }
                VideoEdid_SetBaseError(&parsed, optional_index);
            } else if ((block[0] == EDID_EXTENSION_CTA) &&
                       (VideoEdid_ParseCta(block, 0) == VIDEO_EDID_STATUS_OK)) {
                VideoEdid_SetBaseError(&parsed, 1U); /* Invalid block map. */
                required_index = optional_index;
                found_cea = 1U;
                status = VideoEdid_CommitRequiredCta(block, required_index,
                                                      &parsed);
                if (status != VIDEO_EDID_STATUS_OK)
                    required_failed = 1U;
                break;
            } else if ((block[0] == EDID_EXTENSION_CTA) &&
                       (VideoEdid_ParseCta(block, 0) != VIDEO_EDID_STATUS_OK)) {
                VideoEdid_SetBaseError(&parsed, optional_index);
            }
        }
        if ((optional_index < total_blocks) &&
            (optional_scanned >= VIDEO_EDID_MAX_OPTIONAL_SCAN))
            parsed.optional_extensions_truncated = 1U;
    }

    if (required_failed != 0U) {
        parsed.degraded = 1U;
        parsed.required_cea_valid = 0U;
        parsed.required_cea_block_index = required_index;
        if (required_index < VIDEO_EDID_TOTAL_BLOCKS) {
            uint8_t byte_index = (uint8_t)(required_index >> 3);
            uint8_t bit = (uint8_t)(1U << (required_index & 7U));
            if ((parsed.optional_extension_error_bitmap[byte_index] & bit) != 0U) {
                parsed.optional_extension_error_bitmap[byte_index] &=
                    (uint8_t)~bit;
                if (required_index < VIDEO_EDID_MAX_BLOCKS)
                    parsed.optional_extension_error_mask &= (uint8_t)~bit;
                if (parsed.optional_extension_error_count != 0U)
                    parsed.optional_extension_error_count--;
            }
        }
        *sink = parsed;
        return VIDEO_EDID_STATUS_DEGRADED;
    }
    if (found_cea == 0U)
        parsed.required_cea_block_index = VIDEO_EDID_NO_BLOCK;
    *sink = parsed;
    return VIDEO_EDID_STATUS_OK;
}

typedef struct {
    const VideoEdidReader *source;
    int changed;
} VideoEdidSession;

static int VideoEdid_ReadSession(void *context, uint8_t index, uint8_t *block)
{
    VideoEdidSession *session = context;
    const VideoEdidReader *source = session->source;
    int status;
    if (session->changed)
        return VIDEO_EDID_STATUS_HPD_CHANGED;
    status = source->read_block(source->context, index, block);
    session->changed = status == VIDEO_EDID_STATUS_HPD_CHANGED;
    return status;
}

VideoEdidStatus VideoEdid_ReadSink(const VideoEdidReader *reader,
                                   VideoEdidSinkCaps *sink)
{
    VideoEdidSession session = {reader, 0};
    VideoEdidReader guarded = {VideoEdid_ReadSession, &session};
    VideoEdidStatus status;
    if (!reader || !reader->read_block || !sink) {
        if (sink)
            memset(sink, 0, sizeof(*sink));
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;
    }
    status = VideoEdid_ParseSink(&guarded, sink);
    if (session.changed) {
        memset(sink, 0, sizeof(*sink));
        return VIDEO_EDID_STATUS_HPD_CHANGED;
    }
    return status;
}

static int VideoEdid_ClockWithinCtaTolerance(uint32_t profile_khz,
                                                uint32_t dtd_khz)
{
    uint64_t difference;
    uint64_t scaled_difference;
    uint64_t tolerance;
    if ((profile_khz == 0U) || (dtd_khz == 0U))
        return 0;
    difference = profile_khz > dtd_khz ?
                 (uint64_t)profile_khz - dtd_khz :
                 (uint64_t)dtd_khz - profile_khz;
    scaled_difference = difference * 1000U;
    /* CTA 60-Hz pixel-clock range is +0.5% / -0.6% around the DTD clock. */
    tolerance = (uint64_t)dtd_khz *
                (profile_khz > dtd_khz ? 5U : 6U);
    return scaled_difference <= tolerance;
}

static int VideoEdid_TimingEqual(const VideoEdidTiming *left,
                                 const VideoEdidTiming *right)
{
    return VideoEdid_ClockWithinCtaTolerance(left->pixel_clock_khz,
                                             right->pixel_clock_khz) &&
           (left->h_active == right->h_active) &&
           (left->h_blank == right->h_blank) &&
           (left->h_sync_offset == right->h_sync_offset) &&
           (left->h_sync_width == right->h_sync_width) &&
           (left->v_active == right->v_active) &&
           (left->v_blank == right->v_blank) &&
           (left->v_sync_offset == right->v_sync_offset) &&
           (left->v_sync_width == right->v_sync_width) &&
           (left->interlaced == right->interlaced) &&
           (left->sync_type == right->sync_type) &&
           (left->hsync_positive == right->hsync_positive) &&
           (left->vsync_positive == right->vsync_positive);
}

static int VideoEdid_ProfileHasDtd(const VideoEdidSinkCaps *sink,
                                   const VideoEdidTiming *timing)
{
    uint32_t index;
    for (index = 0U; index < sink->detailed_timing_count; ++index) {
        if (VideoEdid_TimingEqual(timing, &sink->detailed_timings[index]))
            return 1;
    }
    return 0;
}

static int VideoEdid_ProfileValid(const VideoEdidProfile *profile)
{
    if (profile->vic >= VIDEO_EDID_MAX_VICS)
        return 0;
    if (profile->timing.pixel_clock_khz == 0U)
        return 0;
    if ((profile->vic == 0U) &&
        ((profile->timing.h_active == 0U) ||
         (profile->timing.h_blank == 0U) ||
         (profile->timing.v_active == 0U) ||
         (profile->timing.v_blank == 0U)))
        return 0;
    return 1;
}

static uint8_t VideoEdid_MinU8(uint8_t left, uint8_t right)
{
    return left < right ? left : right;
}

static void VideoEdid_AddLpcmIntersection(uint8_t channels,
                                            uint8_t rates,
                                            uint8_t sizes,
                                            VideoEdidSelection *selection)
{
    uint8_t rate_index;
    uint8_t size_index;
    for (rate_index = 0U; rate_index < VIDEO_EDID_LPCM_RATE_COUNT;
         ++rate_index) {
        uint8_t rate_bit = (uint8_t)(1U << rate_index);
        if ((rates & rate_bit) == 0U)
            continue;
        for (size_index = 0U;
             size_index < VIDEO_EDID_LPCM_SAMPLE_SIZE_COUNT;
             ++size_index) {
            uint8_t size_bit = (uint8_t)(1U << size_index);
            if ((sizes & size_bit) == 0U)
                continue;
            selection->lpcm_sample_sizes_by_rate[rate_index] |= size_bit;
            if (channels >
                selection->lpcm_channels_by_rate_size[rate_index][size_index])
                selection->lpcm_channels_by_rate_size[rate_index][size_index] =
                    channels;
            selection->lpcm_sample_rates |= rate_bit;
            selection->lpcm_sample_sizes |= size_bit;
            if (channels > selection->lpcm_channels)
                selection->lpcm_channels = channels;
        }
    }
}

static void VideoEdid_IntersectAudio(const VideoEdidSinkCaps *sink,
                                      const VideoEdidTxCaps *tx,
                                      VideoEdidSelection *selection)
{
    uint32_t index;
    if ((selection->link_protocol != VIDEO_EDID_LINK_HDMI) ||
        (tx->hdmi_audio_enabled == 0U) ||
        (tx->lpcm_max_channels == 0U))
        return;
    for (index = 0U; index < sink->audio_sad_count; ++index) {
        const VideoEdidAudioSad *sad = &sink->audio_sads[index];
        if (sad->format_code == 1U) {
            uint8_t channels = VideoEdid_MinU8(
                sad->channels, tx->lpcm_max_channels);
            uint8_t rates =
                (uint8_t)(sad->sample_rates & tx->lpcm_sample_rates);
            uint8_t sizes =
                (uint8_t)(sad->format_specific & tx->lpcm_sample_sizes);
            VideoEdid_AddLpcmIntersection(channels, rates, sizes, selection);
        }
    }
    if ((sink->basic_audio != 0U) && (tx->lpcm_max_channels >= 2U)) {
        uint8_t channels = VideoEdid_MinU8(2U, tx->lpcm_max_channels);
        VideoEdid_AddLpcmIntersection(
            channels, (uint8_t)(0x07U & tx->lpcm_sample_rates),
            (uint8_t)(0x01U & tx->lpcm_sample_sizes), selection);
    }
}

VideoEdidStatus VideoEdid_SelectMode(const VideoEdidSinkCaps *sink,
                                     const VideoEdidTxCaps *tx,
                                     const VideoEdidProfile *profiles,
                                     size_t profile_count,
                                     VideoEdidSelection *selection)
{
    uint8_t use_hdmi;
    uint32_t max_tmds_khz;
    uint32_t tx_tmds_limit_khz;
    size_t index;
    int best_index = -1;
    uint8_t best_tier = 0U;

    if (selection == 0)
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;
    memset(selection, 0, sizeof(*selection));
    if ((sink == 0) || (tx == 0) || (profiles == 0) ||
        (profile_count == 0U) || (profile_count > 65536U) ||
        (sink->block_count == 0U) ||
        (sink->block_count > 256U) ||
        (sink->detailed_timing_count > VIDEO_EDID_MAX_DETAILED_TIMINGS) ||
        (sink->audio_sad_count > VIDEO_EDID_MAX_SADS) ||
        (tx->supports_hdmi > 1U) || (tx->supports_dvi > 1U) ||
        (tx->hdmi_audio_enabled > 1U))
        return VIDEO_EDID_STATUS_INVALID_ARGUMENT;

    use_hdmi = (uint8_t)((sink->hdmi_vsdb_present != 0U) &&
                         (tx->supports_hdmi != 0U));
    if ((use_hdmi == 0U) && (tx->supports_dvi == 0U))
        return VIDEO_EDID_STATUS_NO_COMMON_MODE;
    selection->link_protocol = use_hdmi != 0U ?
                               VIDEO_EDID_LINK_HDMI : VIDEO_EDID_LINK_DVI;
    selection->rgb_supported = 1U;
    selection->ycbcr444_supported =
        (uint8_t)((selection->link_protocol == VIDEO_EDID_LINK_HDMI) &&
                  (sink->ycbcr444_supported != 0U));

    max_tmds_khz = sink->max_tmds_clock_mhz == 0U ?
                   EDID_DVI_BASELINE_KHZ :
                   (uint32_t)sink->max_tmds_clock_mhz * 1000U;
    tx_tmds_limit_khz = tx->max_tmds_clock_khz == 0U ?
                        EDID_DVI_BASELINE_KHZ :
                        tx->max_tmds_clock_khz;
    if (tx_tmds_limit_khz < max_tmds_khz)
        max_tmds_khz = tx_tmds_limit_khz;
    if ((selection->link_protocol == VIDEO_EDID_LINK_DVI) &&
        (max_tmds_khz > EDID_DVI_BASELINE_KHZ))
        max_tmds_khz = EDID_DVI_BASELINE_KHZ;

    for (index = 0U; index < profile_count; ++index) {
        const VideoEdidProfile *profile = &profiles[index];
        uint32_t required_tmds;
        uint8_t supported;
        uint8_t tier = 1U;
        if (!VideoEdid_ProfileValid(profile))
            return VIDEO_EDID_STATUS_INVALID_ARGUMENT;
        required_tmds = profile->tmds_clock_khz == 0U ?
                        profile->timing.pixel_clock_khz :
                        profile->tmds_clock_khz;
        if (required_tmds > max_tmds_khz)
            continue;
        supported = (uint8_t)(
            ((profile->vic != 0U) &&
             (sink->supported_vic[profile->vic] != 0U)) ||
            VideoEdid_ProfileHasDtd(sink, &profile->timing));
        if (supported == 0U)
            continue;
        if ((sink->preferred_timing_valid != 0U) &&
            VideoEdid_TimingEqual(&profile->timing, &sink->preferred_timing)) {
            tier = 3U;
        } else if ((profile->vic != 0U) &&
                   (sink->native_vic[profile->vic] != 0U)) {
            tier = 2U;
        }
        if ((best_index < 0) || (tier > best_tier) ||
            ((tier == best_tier) &&
             (profile->rank > profiles[(size_t)best_index].rank))) {
            best_index = (int)index;
            best_tier = tier;
        }
    }
    if (best_index < 0)
        return VIDEO_EDID_STATUS_NO_COMMON_MODE;

    selection->profile_index = (uint16_t)best_index;
    selection->vic = profiles[(size_t)best_index].vic;
    if (best_tier == 3U)
        selection->selection_reason = VIDEO_EDID_SELECTION_PREFERRED_DTD;
    else if (best_tier == 2U)
        selection->selection_reason = VIDEO_EDID_SELECTION_NATIVE_VIC;
    else
        selection->selection_reason = VIDEO_EDID_SELECTION_HIGHEST_COMMON;
    VideoEdid_IntersectAudio(sink, tx, selection);
    return VIDEO_EDID_STATUS_OK;
}
