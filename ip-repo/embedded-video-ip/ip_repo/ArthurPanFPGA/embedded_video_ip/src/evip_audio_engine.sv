`timescale 1ns/1ps
// Audio-domain ingress. control[16]=enable, [15:9]=allowed SAD rates,
// [8]=local clock, [7:6]=fixed/manual/auto, [5:3]=manual rate, [2:0]=command.
// All ports except pixel feedback are synchronous to clk.
module evip_audio_engine #(
 parameter integer CLOCK_HZ=100000000, FIXED_HZ=48000,
 parameter bit CAN_PAUSE=1, PRESERVE=1, TAGGED=0, STOP_ON_LOSS=0,
 parameter integer PREFILL=4
)(
 input wire clk,rst_n,
 input wire [16:0] control,
 input wire sample_ce,source_valid,sync_ack,
 input wire [47:0] data,input wire [31:0] seq_id,input wire valid,output wire ready,
 output wire [47:0] pcm,output wire pcm_valid,input wire pcm_ready,
 output wire tick,output wire [2:0] rate_id,output wire stream_on,
 input wire pixel_accept,output wire sync_req,
 output wire [31:0] gaps,discarded,silence,missed_ticks,losses,
 output wire [16:0] status
);
 localparam [2:0] FIXED=FIXED_HZ==32000?0:FIXED_HZ==44100?1:FIXED_HZ==48000?2:
                       FIXED_HZ==88200?3:FIXED_HZ==96000?4:FIXED_HZ==176400?5:6;
 wire [1:0] policy=control[7:6];
 wire local_time=control[8];
 wire [2:0] selected=policy==0 ? FIXED : control[5:3];
 wire [2:0] observed;
 wire [31:0] cycles;
 wire measured,locked,holdover,fallback;
 evip_rate_monitor #(.CLOCK_HZ(CLOCK_HZ)) monitor(
   .clk(clk),.rst_n(rst_n),.ref_ce(sample_ce),.ref_valid(source_valid&&!local_time),
   .policy(policy),.selected(selected),.rate(observed),.window_cycles(cycles),
   .measured(measured),.locked(locked),.holdover(holdover),.local_fallback(fallback),.losses(losses));
 wire [2:0] target=policy==2 ? observed : selected;
 wire [6:0] mask=control[15:9];
 wire legal=control[16] && policy!=3 && !(policy==2 && local_time) &&
            target!=7 && mask[target] && control[2:0]<4;
 wire enable=legal && !(STOP_ON_LOSS && !local_time && fallback);
 // Four-phase handoff. Never change the published format until the pixel
 // consumer has explicitly stopped and acknowledged the old generation.
 (* ASYNC_REG="TRUE" *) reg [1:0] accept_sync;
 reg [2:0] published;
 reg request;
 reg [5:0] generation;
 wire [5:0] desired={local_time,policy,target};
 always @(posedge clk) begin
   if(!rst_n) begin accept_sync<=0;published<=FIXED;request<=0;generation<=0;end
   else begin
     accept_sync<={accept_sync[0],pixel_accept};
     if(!enable || desired!=generation) request<=0;
     if(!request && !accept_sync[1]) begin
       generation<=desired;published<=target;
       request<=enable && desired==generation;
     end
   end
 end
 assign rate_id=published;
 assign stream_on=request;
 wire active=request && accept_sync[1] && enable && desired==generation;
 wire [2:0] command=active ? control[2:0] : 3'd4;
 wire source_ok=local_time || (locked && observed==published);
 reg [31:0] hz;
 always @* case(published)
   0: hz=32000;1:hz=44100;2:hz=48000;3:hz=88200;
   4: hz=96000;5:hz=176400;default:hz=192000;
 endcase
 // Holdover uses the last measured 128-sample duration. Long loss uses
 // the local oscillator. A real sample pulse always wins while locked.
 wire use_history=!local_time && holdover && cycles!=0 && observed==published;
 wire [31:0] limit=use_history ? cycles : CLOCK_HZ;
 wire [31:0] increment=use_history ? 128 : hz;
 reg [31:0] phase;
 reg prior_history;
 wire [32:0] sum={1'b0,phase}+increment;
 wire real_clock=!local_time && source_ok;
 wire local_tick=sum>=limit && prior_history==use_history;
 assign tick=active && (real_clock ? sample_ce : local_tick);
 always @(posedge clk) begin
   prior_history<=use_history;
   if(!rst_n || !active || real_clock || prior_history!=use_history) phase<=0;
   else phase<=local_tick ? sum[31:0]-limit : sum[31:0];
 end

 // A 16-entry elastic queue absorbs bursts. The producer retains ownership
 // of an unaccepted beat. Real-time inputs explicitly drain on STOP.
 reg [79:0] queue[0:15];
 reg [3:0] wr,rd;
 reg [4:0] count;
 wire pop,flush,paused,drain;
 // Untagged live sources cannot be backpressured while the time base
 // is unknown. Discard until a fresh source boundary is acknowledged.
 wire live_drop=!PRESERVE && !TAGGED && !CAN_PAUSE && (!source_ok || sync_req);
 wire sync_done=sync_ack && source_ok;
 wire push=valid && ready && !flush && !live_drop;
 wire [31:0] position;
 assign ready=rst_n && (flush ? drain : (live_drop || (!paused && !sync_req && count<16)));
 always @(posedge clk) begin
   if(!rst_n || flush || live_drop || (sync_req && sync_done)) begin wr<=0;rd<=0;count<=0;end
   else begin
     if(push) begin queue[wr]<={seq_id,data};wr<=wr+1'b1;end
     if(pop) rd<=rd+1'b1;
     case({push,pop})
       2'b10:count<=count+1'b1;
       2'b01:count<=count-1'b1;
       default:count<=count;
     endcase
   end
 end
 evip_audio_playout #(.HAS_SEQUENCE(TAGGED),.CAN_PAUSE(CAN_PAUSE),.PRESERVE(PRESERVE)) play(
   .clk(clk),.rst_n(rst_n),.tick(tick),.command(command),.head(queue[rd][47:0]),
   .seq_id(queue[rd][79:48]),.available(count!=0),.prefilled(count>=PREFILL),
   .reference_ok(source_ok),.resync_ack(sync_done),.pop(pop),.flush(flush),
   .paused(paused),.drain(drain),.needs_sync(sync_req),.out_data(pcm),
   .out_valid(pcm_valid),.out_ready(pcm_ready),.gaps(gaps),.discarded(discarded),
   .silence(silence),.missed_ticks(missed_ticks),.position(position));
 assign status={active,legal,source_ok,use_history,local_time,paused,sync_req,drain||live_drop,
                command==2&&!CAN_PAUSE,count,published};
 initial if(PREFILL<1 || PREFILL>16) $error("Invalid audio prefill");
endmodule
