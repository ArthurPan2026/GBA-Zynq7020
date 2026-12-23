`timescale 1ns/1ps
// HDMI 1.4b two-channel LPCM Audio InfoFrame; SF and SS refer to the stream header.
module hdmi_audio_infoframe #(
  parameter integer AUDIO_SAMPLE_RATE_HZ = 48_000,
  parameter integer AUDIO_SAMPLE_SIZE_BITS = 24
) (
  output logic [23:0] header,
  output logic [55:0] subpacket [0:3]
);
  logic [7:0] bytes [0:27];
  integer i;
  logic [7:0] checksum_sum;

  always_comb begin
    header = {8'h0A, 8'h01, 8'h84};
    for (i = 0; i < 28; i = i + 1)
      bytes[i] = 8'h00;
    bytes[1] = 8'h01; // CC=1: two channels; CT=0: LPCM.
    bytes[2] = 8'h00; // LPCM SF/SS are zero: refer to IEC 60958 stream header.
    bytes[3] = 8'h00;
    bytes[4] = 8'h00; // CA=0: front left/front right.
    bytes[5] = 8'h00;
    checksum_sum = header[7:0] + header[15:8] + header[23:16];
    for (i = 1; i <= 10; i = i + 1)
      checksum_sum = checksum_sum + bytes[i];
    bytes[0] = -checksum_sum;
    for (i = 0; i < 4; i = i + 1)
      subpacket[i] = {bytes[6 + i*7], bytes[5 + i*7], bytes[4 + i*7],
                      bytes[3 + i*7], bytes[2 + i*7], bytes[1 + i*7], bytes[0 + i*7]};
  end

  initial begin
    if (AUDIO_SAMPLE_RATE_HZ != 32_000 &&
        AUDIO_SAMPLE_RATE_HZ != 44_100 &&
        AUDIO_SAMPLE_RATE_HZ != 88_200 &&
        AUDIO_SAMPLE_RATE_HZ != 176_400 &&
        AUDIO_SAMPLE_RATE_HZ != 48_000 &&
        AUDIO_SAMPLE_RATE_HZ != 96_000 &&
        AUDIO_SAMPLE_RATE_HZ != 192_000)
      $error("Unsupported LPCM rate. Expected 32/44.1/48/88.2/96/176.4/192 kHz");
    if (AUDIO_SAMPLE_SIZE_BITS != 24)
      $error("This module is configured for 24-bit LPCM");
  end
endmodule
