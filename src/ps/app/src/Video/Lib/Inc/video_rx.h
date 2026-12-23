#ifndef EVIP_VIDEO_RX_H
#define EVIP_VIDEO_RX_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum evip_rx_register {
    EVIP_RX_ID=0, EVIP_RX_CONTROL=4, EVIP_RX_LINK=8, EVIP_RX_EVENTS=12,
    EVIP_RX_MASK=16, EVIP_RX_DDC_READS=20, EVIP_RX_CLOCK_KHZ=64, EVIP_RX_TAPS=68,
    EVIP_RX_REF_VALID=72,
    EVIP_RX_SIZE=128, EVIP_RX_TOTAL=132, EVIP_RX_FRAMES=136, EVIP_RX_DROPS=140,
    EVIP_RX_AVI=144, EVIP_RX_N=148, EVIP_RX_CTS=152, EVIP_RX_PACKETS=156,
    EVIP_RX_ERRORS=160, EVIP_RX_CORRECTIONS=164, EVIP_RX_BAD_FRAMES=168,
    EVIP_RX_INFO=172, EVIP_RX_ACTIVE=256, EVIP_RX_SHADOW=512
};
typedef struct {
    uint32_t width, height, clock_khz, frames, audio_hz, drops, packet_errors, info;
} evip_rx_status;
int evip_rx_read(uintptr_t base, evip_rx_status *out);
int evip_rx_set_edid(uintptr_t base, const uint8_t edid[256], unsigned timeout_reads);
#ifdef __cplusplus
}
#endif
#endif
