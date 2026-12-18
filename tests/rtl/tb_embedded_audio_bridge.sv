// SPDX-License-Identifier: CERN-OHL-W-2.0
`timescale 1ns/1ps
module tb_embedded_audio_bridge;
    reg clk=0, refclk=0, resetn=1, drain=1;
    reg [7:0] control=0;
    always #5 clk=!clk;
    always #40.6901 refclk=!refclk;
    wire ready, valid, tick, up, played, unmute, tap_valid, overflow;
    wire [47:0] tx, tap;
    wire [3:0] errors;
    wire serial;
    reg started=0;
    reg [15:0] source=1;
    wire sample=started ? tick : ready;
    always @(posedge clk) begin
        if (!resetn) begin started<=0; source<=1; end
        else begin
            if (ready) started<=1;
            if (sample) source<=source+1;
        end
    end
    gba_pcm_audio_axis adapter(clk,resetn,sample,source,~source,tx,valid,ready,overflow);
    ea_engine #(.CLOCK_SOURCE(0),.BITS(16),.SLOT(32),.DEPTH(16)) audio (
        .aclk(clk),.aresetn(resetn),.audio_ref_clk(refclk),.control(control),.gain(16'h8000),
        .tx_data(tx),.tx_valid(valid),.tx_ready(ready),.rx_ready(1'b1),.rx_sdata(1'b0),
        .mon_data(tap),.mon_valid(tap_valid),.mon_ready(drain),.tx_sdata(serial),
        .sample_ce(tick),.up(up),.tx_commit(played),.fault(errors),.codec_muten(unmute),
        .out_cfg(6'd0),.out_cmd(10'd0),.out_submit(1'b0)
    );
    integer commits=0, drops=0;
    reg [15:0] expected=1;
    reg heard=0;
    always @(posedge clk) if (up) begin
        if (overflow || |(errors & 4'b1011)) $fatal(1,"unexpected error %b",errors);
        if (errors[2]) drops<=drops+1;
        if (played) commits<=commits+1;
        if (unmute && serial) heard<=1;
        if (tap_valid && drain) begin
            if (tap!=={~expected,8'h00,expected,8'h00}) $fatal(1,"tap order %h vs %h",tap,expected);
            expected<=expected+1;
        end
    end
    initial begin
        #1 resetn=0; #110 resetn=1;
        wait(up); @(negedge clk); control=5;
        wait(expected==12);
        if (unmute || serial) $fatal(1,"codec not muted in HDMI mode");
        @(negedge clk); control=9;
        wait(expected==30);
        if (!heard || !unmute) $fatal(1,"I2S did not start");
        drain=0;
        wait(commits==60); repeat(5) @(posedge clk);
        if (drops!=15 || !unmute) $fatal(1,"monitor backpressure affected playback: %d",drops);
        $display("GBA_AUDIO_BRIDGE_PASS commits=%0d forced_drops=%0d",commits,drops);
        $finish;
    end
    initial #3000000 $fatal(1,"timeout");
endmodule
