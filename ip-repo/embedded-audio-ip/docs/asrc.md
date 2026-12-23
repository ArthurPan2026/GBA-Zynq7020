# Audio clocks and sample rate conversion

**English** · [简体中文](asrc.zh-CN.md)

## Select the clock path

For synchronous 48 kHz forwarding, connect the pre-gain monitor to EVIP v3 PCM on the shared 100 MHz clock. Connect I²S `sample_ce` through `ea_evip_ref` to the managed external sample reference. Enable it only with healthy transport. Four plausible intervals qualify the reference. Timeout clears validity and latches lost until disable or reset. Set HZ to the I²S rate. EVIP performs precise rate identification. Use real-time forwarding for an unstoppable source and acknowledge synchronization only at a known boundary.

For independent sources targeting 48 kHz, add `ip/adapters/ea_asrc48.sv` and the matching `ea_*.mem` initialization file from the hardware package to Vivado. Instantiate the adapter separately. Link xpm for simulation. IN_HZ selects 32000, 44100, 48000, 88200, 96000, 176400 or 192000 Hz at build time. The native I²S rate list is unchanged.

## Transfer and timing

All signals use 100 MHz aclk. Cross asynchronous PCM through a separate asynchronous FIFO. Both 48-bit streams transfer on valid and ready. Left occupies the low 24 bits. Both channels are signed. Supply one independent dst_ce tick per local 48 kHz sample. Prime the I²S transmitter before relying on its feedback. Forward the destination reference to EVIP.

- TRACK=1 expects continuous input timed by the actual source. A 512-frame ring targets the FIR length plus 64 frames. Low-pass fill feedback adjusts the Q28 phase step within ±2000 ppm. The model tests up to ±1000 ppm. Arbitrary stalls and bursts can exceed this budget.
- TRACK=0 uses a fixed nominal ratio for backpressure-capable media and DMA. The FIR uses 64, 128 or 256 taps and interpolation across 32 phase intervals. Each quantized phase sums to 131072. Allow headroom for overshoot.
- Startup emits zeros until primed. Starvation retains history and returns to priming. A full input queue deasserts s_ready. A tick arriving during calculation or stalled output sets missed_tick without overwriting the output. Saturation sets clipped. The adapter handles continuous streams without tail flushing. Mute and reset both endpoints at source changes to clear history and sticky flags.
- The worst frame takes under 530 cycles of the roughly 2083 cycles available. Transfer handshakes do not define sample time.

**Board coverage** · J5 to J7 covered 44.1 to 48 kHz at 0 and ±1000 ppm plus reference loss and recovery. The six other rates were simulated. No independent oscillator or HDMI sink was used.
