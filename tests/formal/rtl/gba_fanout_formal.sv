module gba_fanout_formal(input wire clk,rst,v,h,d,input wire [47:0] pcm);
    wire ce,ok,ack,r,hv,dv;
    wire [47:0] hp,hd;
    wire [31:0] id;
    gba_audio_fanout dut(clk,rst,ce,ok,ack,pcm,v,r,hp,hv,h,hd,dv,d,id);
    reg past=0;
    always @(posedge clk) begin
        past<=1;
        assert(r==rst && ok==rst && !ack);
        if(past) begin
            if(!$past(rst)) assert(!hv && !dv);
            else begin
                if($past(h)) begin
                    assert(hv==$past(v));
                    if(hv) assert(hp==$past(pcm));
                end else assert({hv,hp}==$past({hv,hp}));
                if($past(d)) begin
                    assert(dv==$past(v));
                    if(dv) assert(hd==$past(pcm));
                end else assert({dv,id,hd}==$past({dv,id,hd}));
            end
        end
    end
endmodule
