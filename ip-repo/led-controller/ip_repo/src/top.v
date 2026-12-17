`timescale 1ns/1ps
module ff_LedController(
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi, ASSOCIATED_RESET s_axi_aresetn, FREQ_HZ 100000000" *)
    input wire s_axi_aclk,
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input wire s_axi_aresetn,
    input wire [11:0] s_axi_awaddr, input wire [2:0] s_axi_awprot,
    input wire s_axi_awvalid, output wire s_axi_awready,
    input wire [31:0] s_axi_wdata, input wire [3:0] s_axi_wstrb,
    input wire s_axi_wvalid, output wire s_axi_wready,
    output reg [1:0] s_axi_bresp,
    output reg s_axi_bvalid, input wire s_axi_bready,
    input wire [11:0] s_axi_araddr, input wire [2:0] s_axi_arprot,
    input wire s_axi_arvalid, output wire s_axi_arready,
    output reg [31:0] s_axi_rdata, output reg [1:0] s_axi_rresp,
    output reg s_axi_rvalid, input wire s_axi_rready,
    output reg [9:0] led
);
    reg [31:0] control, data;
    reg [3:0] mask;
    reg [11:0] addr;
    reg have_aw, have_w;
    integer i;
    reg [27:0] ticks;
    reg [3:0] position;
    wire [3:0] ramp = ticks[26:23] ^ {4{ticks[27]}};
    wire [3:0] phase = ticks[15:12];
    wire [9:0] drive;
    // PWM compares run entirely in the AXI clock domain. RGB is limited
    // to 7/16 duty, while the individual green channels can reach DC.
    genvar k;
    generate for (k=0; k<10; k=k+1) begin : pwm
        wire [2:0] level = control[3*k +: 3];
        wire [4:0] duty = (k < 4) ? ((level == 7) ? 5'd16 : {1'b0,level,1'b0})
                                  : {2'b00,level};
        wire [8:0] scaled = duty * (ramp + 5'd1);
        wire [4:0] threshold = (control[31:30] == 3) ?
                               (ramp == 0 ? 5'd0 : scaled[8:4]) : duty;
        wire enabled = (control[31:30] == 1) ? !ticks[25] :
                       (control[31:30] == 2) ? (position == k) : 1'b1;
        assign drive[k] = enabled && ({1'b0,phase} < threshold);
    end endgenerate

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            led <= 0;
            ticks <= 0;
            position <= 0;
        end else begin
            ticks <= ticks + 1'b1;
            if (&ticks[23:0]) position <= position == 9 ? 0 : position + 1'b1;
            led <= drive;
        end
    end
    assign s_axi_awready = !have_aw && !s_axi_bvalid;
    assign s_axi_wready = !have_w && !s_axi_bvalid;
    assign s_axi_arready = !s_axi_rvalid;

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            have_aw <= 0;
            have_w <= 0;
            s_axi_bvalid <= 0;
            s_axi_rvalid <= 0;
            control <= 0;
        end else begin
            if (s_axi_awvalid && s_axi_awready) begin
                addr <= s_axi_awaddr;
                have_aw <= 1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                mask <= s_axi_wstrb;
                data <= s_axi_wdata;
                have_w <= 1;
            end
            if (have_aw && have_w) begin
                s_axi_bvalid <= 1;
                have_aw <= 0;
                have_w <= 0;
                s_axi_bresp <= (addr == 0) ? 2'b00 : 2'b10;
                if (addr == 0)
                    for (i=0; i<4; i=i+1)
                        if (mask[i]) control[i*8+:8] <= data[i*8+:8];
            end else if (s_axi_bready) s_axi_bvalid <= 0;
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1;
                s_axi_rresp <= (s_axi_araddr == 0 || s_axi_araddr == 4) ? 2'b00 : 2'b10;
                s_axi_rdata <= (s_axi_araddr == 0) ? control :
                               (s_axi_araddr == 4) ? {ticks[27:10],position,led} : 0;
            end else if (s_axi_rready) s_axi_rvalid <= 0;
        end
    end
endmodule
