// SPDX-License-Identifier: CERN-OHL-W-2.0
// One in-flight word. Source holds all bits until the receiver has consumed
// the complete word. Reset must assert at both ends. See ea_cdc.xdc.
module ea_mailbox #(parameter WIDTH=48)(
 input wire src,sresetn,send, input wire [WIDTH-1:0] data,
 output wire ready,
 input wire dst,dresetn,accept, (* EXTRACT_ENABLE="yes" *) output reg [WIDTH-1:0] word, output reg valid
);
 reg request,ack;
 (* ASYNC_REG="TRUE" *) reg [1:0] req_sync,ack_sync;
 (* KEEP="TRUE" *) reg [WIDTH-1:0] payload;
 assign ready=ack_sync[1]==request;
 always @(posedge src or negedge sresetn)
   if(!sresetn) begin request<=0; ack_sync<=0; payload<=0; end
   else begin
     ack_sync<={ack_sync[0],ack};
     if(send && ready) begin payload<=data; request<=~request; end
   end
 always @(posedge dst or negedge dresetn)
   if(!dresetn) begin ack<=0; req_sync<=0; valid<=0; word<=0; end
   else begin
     req_sync<={req_sync[0],request};
     if(!valid && req_sync[1]!=ack) begin word<=payload; valid<=1; end
     if(valid && accept) begin valid<=0; ack<=req_sync[1]; end
   end
endmodule
