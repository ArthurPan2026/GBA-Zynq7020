`timescale 1ns/1ps
module tb_gba_audio_fanout;
    bit clk, rst, valid, hp, hd;
    always #5 clk=~clk;
    wire ce,ref_ok,ack,ready,hv,dv;
    wire [47:0] hdata,ddata;
    wire [31:0] tag;
    reg [47:0] data;
    gba_audio_fanout dut(clk,rst,ce,ref_ok,ack,data,valid,ready,hdata,hv,hp,ddata,dv,hd,tag);
    integer cycles=0, beats=0, prev=0, hc=0, dc=0;
    initial begin
        repeat(3) @(negedge clk);
        rst=1;
        repeat(25000) begin
            @(negedge clk);
            cycles++;
            if(!ready || !ref_ok || ack) $fatal(1,"reference");
            if (hv && hp) begin
                if(hdata!==data) $fatal(1,"stale headphone sample");
                hc++;
            end
            if (dv && hd) begin
                if(ddata!==data || tag!==beats-1) $fatal(1,"data/tag mismatch");
                dc++;
            end
            valid=ce;
            if(ce) begin
                if(cycles-prev<2083 || cycles-prev>2084) $fatal(1,"cadence");
                prev=cycles;
                hp=(beats<3 || beats>=6);
                hd=(beats<6 || beats>=9);
                data={16'h1234,beats[31:0]};
                beats++;
            end
        end
        // Accept the final periodic beat, then offer a separate stall probe.
        valid=1;
        data=48'h1234_0000_000c;
        @(negedge clk);
        if(beats!=12 || hc!=9 || dc!=9) $fatal(1,"counts %d %d %d",beats,hc,dc);
        // Hold both advertised beats through a stall. Reset must flush both.
        hp=0;hd=0;valid=0;
        repeat(3) begin
            @(negedge clk);
            if(!hv || !dv || tag!=12 || hdata!==data || ddata!==data) $fatal(1,"hold");
        end
        rst=0;
        @(negedge clk);
        if(hv || dv || ce || ref_ok) $fatal(1,"reset");
        $display("PASS fanout: 12 slots, HP=9 HDMI=9, isolated stalls and reset");
        $finish;
    end
endmodule
