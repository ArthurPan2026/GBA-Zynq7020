# Consumer Integration Contract: VPSS Scaler Only

EmbeddedVideoIP 1.1.0 does not contain a scaler. A consumer that needs scaling may place AMD Video Processing Subsystem (PG231) in Scaler Only mode before EVIP. The source format adapter, VPSS, DDC/HPD adapter and application policy remain in the consumer project.

AMD documents Scaler Only as an AXI4-Stream mode that does not require external frame memory. For a resolution change, PG231 requires both the external reset and the internal GPIO-controlled reset to be asserted. See [PG231 Scaling](https://docs.amd.com/r/en-US/pg231-v-proc-ss/Scaling), [PG231 GPIO](https://docs.amd.com/r/en-US/pg231-v-proc-ss/GPIO), [PG231 AXI4-Stream Video](https://docs.amd.com/r/en-US/pg231-v-proc-ss/AXI4-Stream-Video) and [PG231 Performance](https://docs.amd.com/r/en-US/pg231-v-proc-ss/Performance).

## Stream contract

Configure the consumer pipeline to emit one 24-bit pixel per beat:

- TDATA[23:16]=R, TDATA[15:8]=B, TDATA[7:0]=G, following the AMD AXI4-Stream Video component mapping.
- TUSER[0] marks the first pixel of a frame.
- TLAST marks the last pixel of each line.
- TREADY backpressure must propagate to the source, and all stream fields must remain stable while TVALID=1 and TREADY=0.
- Select 8-bit RGB output unless the application deliberately selects runtime YCbCr and configures matching VPSS output.
- Set pixels-per-clock to one for direct connection to the EVIP interface.

EVIP input width and height must equal the selected output VIC. For pass-through, configure the source directly to this size. For scaling, configure VPSS output to this size and configure EVIP with the same dimensions.

## Resolution-change sequence

1. Stop or quiesce the source.
2. Assert VPSS external reset and its internal GPIO scaler reset as required by PG231.
3. Program VPSS input/output dimensions and format.
4. Deassert the resets according to the VPSS control sequence and wait until its output interface is ready.
5. Configure the source to the new input size, start a correctly framed stream, then call VideoOut_ConfigureMode with the matching expected EVIP input dimensions and selected EDID mode.
6. Resume the source and poll EVIP status for mode transition completion and frame-size errors.

Do not change EVIP timing while the consumer still sends the previous dimensions. The core checks accepted pixels and reports line/frame size faults; it does not resize or repair malformed frames.

## Throughput and device support

Select VPSS pixels-per-clock and clock frequency from the maximum of the configured input/output pixel throughput. PG231 recommends at least ten percent throughput margin and requires calculation against the greater resolution for upscaling or downscaling. Confirm that the chosen PG231 configuration is available for the target device and that it meets the consumer's timing/resource limits. EVIP synthesis reports do not include VPSS resources.

EmbeddedVideoIP 1.1.0 provides the stream/interface contract only; it does not ship a VPSS Block Design example.
