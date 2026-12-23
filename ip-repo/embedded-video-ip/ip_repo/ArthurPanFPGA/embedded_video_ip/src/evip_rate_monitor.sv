`timescale 1ns/1ps
// Synchronous sample reference (never PCM TVALID). Measure integral clock
// periods across a complete window; the reciprocal remains a rational pair.
module evip_rate_monitor #(
  parameter integer CLOCK_HZ=100000000,
  parameter integer WINDOW=128,
  parameter integer HOLD_CYCLES=CLOCK_HZ/20,
  parameter [6:0] SUPPORTED=7'h7f
)(
  input wire clk,rst_n,ref_ce,ref_valid,
  input wire [1:0] policy, // FIXED, MANUAL, AUTO; 3 is reserved
  input wire [2:0] selected, // CTA SAD bit index for fixed/manual operation
  output reg [2:0] rate,
  output reg [31:0] window_cycles,
  output reg measured,
  output wire locked,holdover,local_fallback,
  output reg [31:0] losses
);
  localparam integer TIMEOUT=CLOCK_HZ/16000;
  localparam integer CW=$clog2(WINDOW+1);
  function automatic integer nominal(input integer index);
    case(index)
      0:nominal=32000; 1:nominal=44100; 2:nominal=48000; 3:nominal=88200;
      4:nominal=96000; 5:nominal=176400; default:nominal=192000;
    endcase
  endfunction
  reg [31:0] elapsed,gap,hold;
  reg [CW-1:0] samples;
  reg [2:0] candidate;
  reg running,tracking;
  wire [6:0] matches_rate;
  for(genvar i=0;i<7;i++) begin
    localparam longint unsigned PERIOD=(64'(CLOCK_HZ)*WINDOW+nominal(i)/2)/nominal(i);
    // +/-0.5% is a recognition band, not a claim of CTS accuracy.
    localparam integer BAND=integer'(PERIOD/200)+1;
    assign matches_rate[i]=SUPPORTED[i] && elapsed>=32'(PERIOD)-BAND-1 &&
      elapsed<=32'(PERIOD)+BAND-1;
  end
  reg [2:0] detected;
  always @* begin
    detected=7;
    for(integer i=0;i<7;i++) if(matches_rate[i]) detected=i[2:0];
  end
  wire allowed=detected<7 && (policy==2 || (policy<2 && selected==detected));
  wire lost=!ref_valid || (gap>=TIMEOUT && !ref_ce);
  assign locked=tracking && !lost && (policy==2 || (policy<2 && selected==rate));
  assign holdover=!locked && hold!=0;
  assign local_fallback=!locked && hold==0;
  always @(posedge clk) begin
    if(!rst_n) begin
      elapsed<=0; gap<=0; hold<=0; samples<=0; candidate<=7; rate<=7;
      running<=0; tracking<=0; measured<=0; window_cycles<=0; losses<=0;
    end else begin
      measured<=0;
      if(hold!=0) hold<=hold-1;
      if(ref_ce) gap<=0;
      else if(gap<TIMEOUT) gap<=gap+1;
      if(lost || (tracking && !locked)) begin
        if(tracking) begin losses<=losses+1; hold<=HOLD_CYCLES; end
        tracking<=0; running<=0; candidate<=7; samples<=0; elapsed<=0;
      end else if(!running) begin
        if(ref_ce) running<=1;
      end else begin
        elapsed<=elapsed+1;
        if(ref_ce) begin
          if(samples==WINDOW-1) begin
            elapsed<=0; samples<=0;
            candidate<=allowed ? detected : 7;
            if(allowed && detected==candidate) begin
              rate<=detected; tracking<=1; measured<=1; hold<=0;
              window_cycles<=elapsed+1;
            end else if(tracking) begin
              tracking<=0; losses<=losses+1; hold<=HOLD_CYCLES;
            end
          end else samples<=samples+1'b1;
        end
      end
    end
  end
endmodule
