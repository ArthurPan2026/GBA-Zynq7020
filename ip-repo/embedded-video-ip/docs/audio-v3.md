# Audio integration for v3

[简体中文](audio-v3.zh-CN.md) · [Registers](register-map.md)

Each AXI transfer carries a stereo pair, left in the low 24 bits. A transfer can be delayed by backpressure. Use actual sampling events for clock recovery.

## Wiring and negotiation

Enable HDMI audio and MANAGED_AUDIO. Supply 100 MHz on audio_pcm_clk. Choose local pacing for burst DMA. For an external reference, present synchronous audio_ref_valid and one audio_ref_ce pulse per stereo pair. AUTO requires two successive 128-interval windows within ±0.5% of a supported nominal rate. FIXED and MANUAL also require a match with the requested rate.

For transparent forwarding, share the RX 100 MHz aclk with TX audio_pcm_clk. Connect PCM plus rx_audio_ref_ce and rx_audio_ref_valid. Video remains on the 200 MHz RX stream clock. Use real-time mode for a live HDMI input. An optional external ASRC must provide a new sample reference at its output. With MANAGED_AUDIO off, use a common-clock fixed profile or EXTERNAL_AUDIO_REF with an already paced source.

Read downstream EDID, select an HDMI mode, then use VideoOut_SetAudioStream after enabling link audio. VideoOut_BridgeAudioEdid narrows the stock EVIP RX template to stereo 24-bit rates accepted by the downstream sink. Apply it with evip_rx_set_edid. Negotiate video capabilities separately. DVI carries no audio.

## Controls

Write a full word at TX 0x20. Bit 16 enables the engine. Bits 15:9 are the allowed rate mask. Bit 8 selects local timing. Bits 7:6 select FIXED, MANUAL or AUTO in order from zero. AUTO requires an external reference. Bits 5:3 select the manual rate. CTA indices 0–6 correspond to 32, 44.1, 48, 88.2, 96, 176.4 and 192 kHz. The static build ID in 0x08 uses a different order.

Bits 2:0 select RUN (0), MUTE (1), PAUSE (2), STOP (3) or DISABLE (4). Mute consumes content silently. Pause holds a pausable source or degrades to mute on live inputs. Stop flushes the queue and continues silence. Disable removes the audio request.

TX 0x28 reads 0x45560301 for managed audio and 0x45560300 otherwise. At 0x24 bits 16 through 8 indicate active, legal, reference available, holdover, local, paused, sync required, draining and pause degraded. Bits 7:3 report occupancy and 2:0 the published rate. RX 0x48 bit 0 qualifies the recovered reference.

## Discontinuity handling

Content preservation assumes backpressure. The 16-entry queue primes at four pairs and inserts silence on starvation. AUDIO_REALTIME selects live playback. AUDIO_TAGGED enables a 32-bit sample sequence on TUSER with modular distances below half range. Untagged live streams drain during resynchronization. Acknowledge audio_sync_req with audio_sync_ack after establishing a fresh boundary and restoring the reference.

After loss the engine uses the last measured interval for about 50 ms and then generates local silence, unless AUDIO_STOP_ON_LOSS selects shutdown. AUTO needs an initial recognized rate. Check FPGAFlow suites audio-v3-xsim and audio-v3-formal. Replay board records with tools/verify_audio_reference_board.py. Only --program loads the volatile image. A fractional generator does not exercise an independent crystal. Treat 1080p60 on XC7Z020-1 as experimental.
