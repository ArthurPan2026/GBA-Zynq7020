`timescale 1ns/1ps
// HDMI 1.4b Audio Clock Regeneration packet. Generic mode supports arbitrary
// pixel clocks; runtime video profiles select precomputed CTS constants.
module hdmi_acr_packet #(
  parameter integer AUDIO_SAMPLE_RATE_HZ = 48_000,
  parameter integer ACR_N =
      (AUDIO_SAMPLE_RATE_HZ == 32_000) ? 4_096 :
      (AUDIO_SAMPLE_RATE_HZ == 44_100) ? 6_272 :
      (AUDIO_SAMPLE_RATE_HZ == 88_200) ? 12_544 :
      (AUDIO_SAMPLE_RATE_HZ == 176_400) ? 25_088 :
      (AUDIO_SAMPLE_RATE_HZ == 96_000) ? 12_288 :
      (AUDIO_SAMPLE_RATE_HZ == 192_000) ? 24_576 : 6_144,
  parameter bit USE_VIDEO_PROFILE_CLOCKS = 1'b0,
  parameter integer VGA_PROFILE_CLOCK_HZ = 25_169_492,
  parameter integer HD_PROFILE_CLOCK_HZ = 74_250_000
) (
  input  logic [31:0] pixel_clock_hz,
  input  logic [7:0]  video_vic,
  output logic [23:0] header,
  output logic [55:0] subpacket [0:3]
);
  localparam longint unsigned CTS_DENOM = 64'd128 * 64'(AUDIO_SAMPLE_RATE_HZ);
  localparam logic [19:0] N_VALUE = 20'(ACR_N);
  logic [19:0] cts_value;
  integer i;

  function automatic logic [19:0] calculate_cts(input logic [31:0] clock_hz);
    logic [63:0] numerator;
    begin
      numerator = (64'(clock_hz) * 64'(ACR_N)) + (CTS_DENOM / 2);
      if (CTS_DENOM == 0)
        calculate_cts = 20'd0;
      else
        calculate_cts = 20'(numerator / CTS_DENOM);
    end
  endfunction

  generate
    if (USE_VIDEO_PROFILE_CLOCKS) begin : g_static_profile_cts
      localparam logic [19:0] VGA_CTS = calculate_cts(32'(VGA_PROFILE_CLOCK_HZ));
      localparam logic [19:0] HD_CTS = calculate_cts(32'(HD_PROFILE_CLOCK_HZ));
      localparam logic [19:0] HD60_CTS = calculate_cts(32'd148500000);

      always_comb begin
        cts_value = 20'd0;
        // Invalid format IDs have an all-zero raster, including clock_id.
        if (evip_modes::from_vic(video_vic) != 4'hf)
        case (evip_modes::clock_for(evip_modes::from_vic(video_vic)))
          2'd0: cts_value = VGA_CTS;
          2'd2: cts_value = calculate_cts(32'd27000000);
          2'd1: cts_value = HD_CTS;
          2'd3: cts_value = HD60_CTS;
          default: cts_value = 20'd0;
        endcase
      end
    end else begin : g_generic_cts
      logic [63:0] numerator;
      always_comb begin
        numerator = (64'(pixel_clock_hz) * 64'(ACR_N)) + (CTS_DENOM / 2);
        if (CTS_DENOM == 0)
          cts_value = 20'd0;
        else
          cts_value = 20'(numerator / CTS_DENOM);
      end
    end
  endgenerate

  always_comb begin
    header = 24'h000001;
    for (i = 0; i < 4; i = i + 1)
      subpacket[i] = {N_VALUE[7:0], N_VALUE[15:8], {4'b0000, N_VALUE[19:16]},
                      cts_value[7:0], cts_value[15:8], {4'b0000, cts_value[19:16]},
                      8'h00};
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
    if (ACR_N <= 0 || ACR_N > 20'hFFFFF)
      $error("HDMI ACR requires a positive 20-bit N value");
  end
endmodule

// NUM/DEN TMDS periods per ACR interval. Constant division elaborates away.
module hdmi_fractional_cts #(
  parameter integer NUM = 1485000,
  parameter integer DEN = 59
) (
  input wire clk, rst_n, clear, advance,
  output wire [19:0] cts
);
  localparam integer W = DEN <= 1 ? 1 : $clog2(DEN);
  reg [W-1:0] phase;
  wire [W:0] sum = {1'b0,phase} + (W+1)'(NUM % DEN);
  wire carry = sum >= (W+1)'(DEN);
  assign cts = 20'(NUM/DEN) + 20'(carry);
  always @(posedge clk or negedge rst_n)
    if (!rst_n) phase <= '0;
    else if (clear) phase <= '0;
    else if (advance) phase <= carry ? W'(sum - (W+1)'(DEN)) : sum[W-1:0];
endmodule

// Measure exactly N/128 sample intervals in TMDS character clocks. This
// input is a source-domain event, not a PCM FIFO write or read enable.
module hdmi_ref_interval #(
  parameter integer N=6144, DYNAMIC=0
) (
  input wire source_clk,source_rst_n,sample_ce,
  input wire clk,rst_n,clear,
  input wire [19:0] nominal,
  output reg [19:0] measured,
  output reg valid,update,
  input wire [7:0] sample_periods
);
  localparam integer COUNT=N/128;
  localparam integer W=DYNAMIC ? 8 : $clog2(COUNT);
  reg [W-1:0] terminal;
  always @(posedge clk) terminal<=DYNAMIC ? sample_periods-1'b1 : W'(COUNT-1);
  reg toggle;
  always @(posedge source_clk or negedge source_rst_n)
    if(!source_rst_n) toggle<=0;
    else if(sample_ce) toggle<=!toggle;
  (* ASYNC_REG="TRUE" *) reg [2:0] edge_sync;
  always @(posedge clk or negedge rst_n)
    if(!rst_n) edge_sync<=0;
    else edge_sync<={edge_sync[1:0],toggle};
  wire event_seen=edge_sync[2]!=edge_sync[1];
  reg [W-1:0] samples;
  reg [19:0] age;
  reg started;
  reg [1:0] good;
  wire [19:0] elapsed=age+1'b1;
  wire [19:0] tolerance=nominal>>7;
  // Mode decode must not feed the event-counter enable in the same cycle.
  // A complete measurement needs at least 32 further reference edges.
  reg [19:0] lower,upper;
  reg within_window,timed_out;
  always @(posedge clk) begin
    // On an event the elapsed interval is the previous age plus two.
    // Keep the interval comparators out of the counter feedback path.
    within_window<=age+20'd2>=lower && age+20'd2<=upper;
    timed_out<=age>=upper;
    lower<=nominal-tolerance;
    upper<=nominal+tolerance;
  end
  wire plausible=within_window;
  always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
      started<=0; samples<=0; age<=0; good<=0; valid<=0; update<=0; measured<=0;
    end else begin
      update<=0;
      if(clear || (started && timed_out && age!=0)) begin
        started<=0; samples<=0; age<=0; good<=0; valid<=0;
      end else if(!started) begin
        if(event_seen) started<=1;
      end else begin
        age<=elapsed;
        if(event_seen) begin
          if(samples==terminal) begin
            samples<=0; age<=0;
            if(plausible) begin
              measured<=elapsed;
              if(good!=3) good<=good+1'b1;
              if(good>=1) begin valid<=1; update<=1; end
            end else begin good<=0; valid<=0; end
          end else samples<=samples+1'b1;
        end
      end
    end
  end
  initial if(N<256 || N%128!=0) $error("N must represent whole sample periods");
endmodule
