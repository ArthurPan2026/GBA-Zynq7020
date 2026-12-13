// SPDX-License-Identifier: CERN-OHL-W-2.0
module ea_release(input wire clk, arstn, output wire up);
 (* ASYNC_REG="TRUE" *) reg [2:0] pipe;
 always @(posedge clk or negedge arstn)
   if(!arstn) pipe<=0; else pipe<={pipe[1:0],1'b1};
 assign up=pipe[2];
endmodule

module ea_engine #(
 parameter integer CLOCK_SOURCE=1, RATE=48000, BITS=24, SLOT=32,
 DEPTH=32, ENABLE_TX=1, ENABLE_RX=1, ENABLE_MONITOR=1
)(
 input wire aclk,aresetn,audio_ref_clk,
 input wire [7:0] control, input wire [15:0] gain,
 input wire [47:0] tx_data, input wire tx_valid, output wire tx_ready,
 output wire [47:0] rx_data, output wire rx_valid, input wire rx_ready,
 output wire [47:0] mon_data, output wire mon_valid, input wire mon_ready,
 output wire mclk_out,bclk,tx_lrclk,rx_lrclk,tx_sdata,codec_muten,
 input wire rx_sdata,
 output wire sample_ce,up,tx_commit,rx_commit,
 output wire [3:0] fault,
 output wire [15:0] tx_fill,rx_fill
);
 localparam integer HALF=12288000/(4*SLOT*RATE);
 initial begin
   if((BITS!=16 && BITS!=24)||(SLOT!=16 && SLOT!=32)||BITS>SLOT||
      HALF<1||HALF*4*SLOT*RATE!=12288000||DEPTH<4||(DEPTH&(DEPTH-1))!=0)
     $error("invalid audio profile");
 end
 wire mclk,locked,mup,bitclk,bup,ws;
 ea_clock #(.SOURCE(CLOCK_SOURCE)) audio_clock(audio_ref_clk,aresetn,mclk,locked);
 wire lock_seen;
 ea_release lockreset(aclk,locked,lock_seen);
 reg clock_ok,run_n;
 always @(posedge aclk or negedge aresetn) begin
   if(!aresetn) begin clock_ok<=0; run_n<=0; end
   else begin clock_ok<=lock_seen; run_n<=lock_seen && !control[7]; end
 end
 ea_release mreset(mclk,clock_ok,mup);
 reg [6:0] div_count;
 reg bit_div;
 always @(posedge mclk or negedge mup)
   if(!mup) begin div_count<=0; bit_div<=0; end
   else if(div_count==HALF-1) begin div_count<=0; bit_div<=~bit_div; end
   else div_count<=div_count+1'b1;
`ifdef EA_SIM
 assign mclk_out=mclk;
 assign bitclk=bit_div;
 assign bclk=bitclk;
`else
 BUFG bbuf(.I(bit_div),.O(bitclk));
 ODDR mforward(.C(mclk),.CE(1'b1),.D1(1'b1),.D2(1'b0),.Q(mclk_out),.R(1'b0),.S(1'b0));
 ODDR bforward(.C(bitclk),.CE(1'b1),.D1(1'b1),.D2(1'b0),.Q(bclk),.R(1'b0),.S(1'b0));
`endif
 ea_release breset(bitclk,run_n,bup);
 ea_release areset(aclk,run_n,up);
 (* ASYNC_REG="TRUE" *) reg [3:0] cfg_meta,cfg;
 always @(posedge bitclk or negedge bup)
   if(!bup) begin cfg_meta<=0; cfg<=0; end
   else begin cfg_meta<={control[5],control[2:0]}; cfg<=cfg_meta; end

 wire [47:0] next_tx,active_tx,record,record_sync;
 wire tx_room,tx_pending,tx_available,tx_loaded,used,missing,frame,rx_strobe;
 wire rx_in, rx_space, rx_idle, tap_idle, observe;
 wire [49:0] played;
 wire [$clog2(DEPTH):0] tx_count,rx_count;
 wire tap_room;
 wire [47:0] filtered;
 wire tx_run=ENABLE_TX && control[0];
 assign tx_ready=up && tx_room && tx_run;
 assign tx_fill=tx_count;
 assign rx_fill=rx_count;
 ea_queue #(DEPTH) play(aclk,up,tx_valid && tx_ready,tx_available,tx_data,
                          next_tx,tx_room,tx_pending,tx_count);
 
 // Independent attenuation is applied only on the codec leg.
 wire [15:0] active_gain;
 reg [15:0] ramp;
 wire [15:0] target=gain>32768?16'h8000:gain;
 always @(posedge aclk)
   if(!up) ramp<=0;
   else if(!control[4]) ramp<=target;
   else if(observe) begin
     if(ramp<target) ramp<=target-ramp>64 ? ramp+16'd64:target;
     else ramp<=ramp-target>64 ? ramp-16'd64:target;
   end
 ea_mailbox #(64) forward(aclk,up,tx_pending,{ramp,next_tx},tx_available,
                    bitclk,bup,used,{active_gain,active_tx},tx_loaded);
 function automatic [23:0] attenuate(input signed [23:0] value,input [15:0] scale);
   reg signed [40:0] product;
   begin
     product=value*$signed({1'b0,scale});
     attenuate=product[38:15];
   end
 endfunction
 assign filtered={attenuate(active_tx[47:24],active_gain),attenuate(active_tx[23:0],active_gain)};
 ea_serial #(BITS,SLOT) serial(
    .bclk(bitclk),.resetn(bup),.tx(filtered),.tx_valid(tx_loaded),
    .tx_enable(cfg[0] && ENABLE_TX),.rx_enable(cfg[1] && ENABLE_RX),.mute(cfg[2]),
    .take(),.ws(ws),.sd(tx_sdata),.frame(frame),.consumed(used),.starving(missing),
    .din(cfg[3]?tx_sdata:rx_sdata),.rx(record),.rx_valid(rx_strobe));
 assign tx_lrclk=ws;
 assign rx_lrclk=ws;
 ea_mailbox #(50) feedback(bitclk,bup,frame,{missing,used,used?active_tx:48'b0},
                           tap_idle,aclk,up,1'b1,played,observe);
 assign sample_ce=observe;
 assign tx_commit=observe && played[48];
 ea_queue #(DEPTH) monitor(aclk,up,ENABLE_MONITOR && tx_commit,mon_ready,played[47:0],
                          mon_data,tap_room,mon_valid,);
 ea_mailbox capture(bitclk,bup,rx_strobe,record,rx_idle,
                    aclk,up,1'b1,record_sync,rx_in);
 ea_queue #(DEPTH) recorder(aclk,up,rx_in,rx_ready,record_sync,rx_data,rx_space,rx_valid,rx_count);
 assign rx_commit=rx_in && rx_space;
 reg transport_fault;
 (* ASYNC_REG="TRUE" *) reg [1:0] error_sync;
 always @(posedge bitclk or negedge bup)
   if(!bup) transport_fault<=0;
   else if((frame && !tap_idle) || (rx_strobe && !rx_idle)) transport_fault<=1;
 always @(posedge aclk or negedge up)
   if(!up) error_sync<=0;
   else error_sync<={error_sync[0],transport_fault};
 assign fault={error_sync[1],ENABLE_MONITOR && tx_commit && !tap_room,
               rx_in && !rx_space,observe && played[49]};
 reg [15:0] watchdog;
 reg primed;
 always @(posedge aclk or negedge up)
   if(!up) begin watchdog<=0; primed<=0; end
   else begin
     if(observe) watchdog<=0;
     else if(!(&watchdog)) watchdog<=watchdog+1'b1;
     if(!tx_run || (&watchdog)) primed<=0;
     else if(observe) primed<=played[48];
   end
 assign codec_muten=up && lock_seen && control[3] && tx_run && !control[2] && primed && !error_sync[1];
endmodule
