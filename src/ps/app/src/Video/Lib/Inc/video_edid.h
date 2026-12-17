#ifndef VIDEO_EDID_H
#define VIDEO_EDID_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define VIDEO_EDID_BLOCK_SIZE 128U
#define VIDEO_EDID_MAX_BLOCKS 8U
#define VIDEO_EDID_TOTAL_BLOCKS 256U
#define VIDEO_EDID_ERROR_BITMAP_BYTES 32U
#define VIDEO_EDID_MAX_OPTIONAL_SCAN 8U
#define VIDEO_EDID_MAX_VICS 128U
#define VIDEO_EDID_MAX_SADS 320U
#define VIDEO_EDID_MAX_DETAILED_TIMINGS 64U
#define VIDEO_EDID_LPCM_RATE_COUNT 7U
#define VIDEO_EDID_LPCM_SAMPLE_SIZE_COUNT 3U
#define VIDEO_EDID_NO_BLOCK 0xffffU

typedef enum {
    VIDEO_EDID_STATUS_OK = 0,
    VIDEO_EDID_STATUS_DEGRADED = 1,
    VIDEO_EDID_STATUS_INVALID_ARGUMENT = -1,
    VIDEO_EDID_STATUS_READ_ERROR = -2,
    VIDEO_EDID_STATUS_BAD_HEADER = -3,
    VIDEO_EDID_STATUS_BAD_CHECKSUM = -4,
    VIDEO_EDID_STATUS_TOO_MANY_BLOCKS = -5,
    VIDEO_EDID_STATUS_MALFORMED = -6,
    VIDEO_EDID_STATUS_NO_COMMON_MODE = -7,
    VIDEO_EDID_STATUS_CAPACITY = -8,
    VIDEO_EDID_STATUS_HPD_CHANGED = -9
} VideoEdidStatus;

/* VIDEO_EDID_STATUS_HPD_CHANGED invalidates the entire read, including optional blocks.
 * The callback returns 0 on success and nonzero on failure. block_index is absolute. */
typedef int (*VideoEdidReadBlockFn)(void *context, uint8_t block_index,
                                    uint8_t block[VIDEO_EDID_BLOCK_SIZE]);

typedef struct {
    VideoEdidReadBlockFn read_block;
    void *context;
} VideoEdidReader;

/* Synchronous transfer at <=100 kHz. Use 7-bit addresses, repeated START
 * between messages, NACK the final read byte and STOP only at the end.
 * Return zero only on complete success. */
typedef struct {
    uint8_t address;
    uint8_t read;
    uint8_t *data;
    size_t length;
} VideoEdidMessage;

typedef struct {
    void *context;
    int (*transfer)(void *context, const VideoEdidMessage *messages, size_t count);
    /* Zero while disconnected, otherwise a new nonzero value on each HPD rise. */
    uint32_t (*connection_id)(void *context);
    uint32_t active_id;
} VideoEdidDdc;

/* Use as VideoEdidReader.read_block with a per-port VideoEdidDdc context.
 * A discovery begins with block zero. Serialize calls on each port. */
int VideoEdid_DdcReadBlock(void *context, uint8_t index,
                           uint8_t block[VIDEO_EDID_BLOCK_SIZE]);

typedef struct {
    uint32_t pixel_clock_khz;
    uint16_t h_active;
    uint16_t h_blank;
    uint16_t h_sync_offset;
    uint16_t h_sync_width;
    uint16_t v_active;
    uint16_t v_blank;
    uint16_t v_sync_offset;
    uint16_t v_sync_width;
    uint8_t interlaced;
    uint8_t sync_type;
    uint8_t hsync_positive;
    uint8_t vsync_positive;
} VideoEdidTiming;

typedef struct {
    uint8_t format_code;
    uint8_t channels;
    uint8_t sample_rates;     /* EDID SAD rate bits: 32k through 192k. */
    uint8_t format_specific;  /* LPCM: bit 0=16, bit 1=20, bit 2=24 bits/sample. */
} VideoEdidAudioSad;

typedef struct {
    uint16_t block_count; /* EDID base plus up to 255 declared extension blocks. */
    uint8_t base_valid;
    uint8_t required_cea_valid;
    uint8_t degraded;
    uint16_t required_cea_block_index; /* Absolute index, or VIDEO_EDID_NO_BLOCK. */
    uint8_t optional_extension_error_mask; /* Absolute block error bits for blocks 0-7. */
    uint8_t optional_extension_error_bitmap[VIDEO_EDID_ERROR_BITMAP_BYTES];
    uint16_t optional_extension_error_count;
    uint8_t optional_extensions_truncated;
    uint8_t cta_extension_count; /* At most the first relevant CEA extension is merged. */

    uint8_t hdmi_vsdb_present; /* Link framing capability, separate from timing support. */
    uint16_t max_tmds_clock_mhz; /* 0 means no explicit VSDB limit. */
    uint8_t basic_audio;
    uint8_t speaker_allocation_valid;
    uint8_t speaker_allocation_bitmap[3];
    uint8_t cta_underscan;
    uint8_t ycbcr444_supported;
    uint8_t ycbcr422_supported;

    uint8_t supported_vic[VIDEO_EDID_MAX_VICS]; /* Includes implicit VIC 1 for every valid Sink. */
    uint8_t explicitly_advertised_vic[VIDEO_EDID_MAX_VICS];
    uint8_t implicitly_supported_vic[VIDEO_EDID_MAX_VICS];
    uint8_t native_vic[VIDEO_EDID_MAX_VICS];

    uint8_t vcdb_present;
    uint8_t rgb_quantization_selectable; /* VCDB QS */
    uint8_t ycc_quantization_selectable; /* VCDB QY */
    uint16_t base_chromaticity_xy_1024[8]; /* Rxy, Gxy, Bxy, Wxy from the base block. */
    uint8_t colorimetry_data_block_present;
    uint8_t extended_colorimetry_flags;
    uint8_t colorimetry_metadata_profiles;

    uint16_t audio_sad_count;
    VideoEdidAudioSad audio_sads[VIDEO_EDID_MAX_SADS];
    uint8_t detailed_timing_count;
    VideoEdidTiming detailed_timings[VIDEO_EDID_MAX_DETAILED_TIMINGS];
    uint8_t preferred_timing_valid;
    VideoEdidTiming preferred_timing;
} VideoEdidSinkCaps;

typedef enum {
    VIDEO_EDID_LINK_DVI = 0,
    VIDEO_EDID_LINK_HDMI = 1
} VideoEdidLinkProtocol;

typedef struct {
    uint8_t vic;       /* 0 for a DTD-only/custom timing. */
    uint8_t rank;      /* Higher values win in the final profile-selection tier. */
    VideoEdidTiming timing;
    uint32_t tmds_clock_khz; /* 0 uses timing.pixel_clock_khz. */
} VideoEdidProfile;

typedef struct {
    uint8_t supports_hdmi;
    uint8_t supports_dvi;
    uint32_t max_tmds_clock_khz; /* 0 uses the 165 MHz single-link baseline. */
    uint8_t hdmi_audio_enabled;
    uint8_t lpcm_max_channels;
    uint8_t lpcm_sample_rates;
    uint8_t lpcm_sample_sizes;
} VideoEdidTxCaps;

typedef enum {
    VIDEO_EDID_SELECTION_NONE = 0,
    VIDEO_EDID_SELECTION_PREFERRED_DTD = 1,
    VIDEO_EDID_SELECTION_NATIVE_VIC = 2,
    VIDEO_EDID_SELECTION_HIGHEST_COMMON = 3
} VideoEdidSelectionReason;

typedef struct {
    uint16_t profile_index;
    uint8_t vic;
    VideoEdidLinkProtocol link_protocol;
    uint8_t rgb_supported;
    uint8_t ycbcr444_supported;
    VideoEdidSelectionReason selection_reason;
    uint8_t lpcm_channels;
    uint8_t lpcm_sample_rates; /* Summary mask; use the matrix for exact pairs. */
    uint8_t lpcm_sample_sizes; /* Summary mask; use the matrix for exact pairs. */
    uint8_t lpcm_sample_sizes_by_rate[VIDEO_EDID_LPCM_RATE_COUNT];
    uint8_t lpcm_channels_by_rate_size[VIDEO_EDID_LPCM_RATE_COUNT]
                                       [VIDEO_EDID_LPCM_SAMPLE_SIZE_COUNT];
} VideoEdidSelection;

/*
 * Reads the required CEA block and up to VIDEO_EDID_MAX_OPTIONAL_SCAN optional
 * blocks. The base and first relevant CEA block are committed atomically. If
 * that required CEA block is invalid or unavailable, safe base-only caps are
 * returned with STATUS_DEGRADED.
 */
VideoEdidStatus VideoEdid_ReadSink(const VideoEdidReader *reader,
                                   VideoEdidSinkCaps *sink);

/* Preferred base DTD, native SVD/VIC, then highest-rank common profile. */
VideoEdidStatus VideoEdid_SelectMode(const VideoEdidSinkCaps *sink,
                                     const VideoEdidTxCaps *tx,
                                     const VideoEdidProfile *profiles,
                                     size_t profile_count,
                                     VideoEdidSelection *selection);

#ifdef __cplusplus
}
#endif

#endif
