`timescale 1ns/1ps

package hdmi_clock_profile_drp_pkg;
  function automatic integer divider_for_output(
    input logic [1:0] output_id,
    input logic [1:0] profile
  );
    begin
      case (profile)
        2'd0, 2'd2: divider_for_output = (output_id == 2'd0) ? 8 :
                                   (output_id == 2'd3) ? 5 : 40;
        2'd1: divider_for_output = (output_id == 2'd0) ? 2 :
                                         (output_id == 2'd3) ? 5 : 10;
        2'd3: divider_for_output = (output_id == 2'd0) ? 1 : 5;
        default: divider_for_output = 0;
      endcase
    end
  endfunction

  function automatic logic [15:0] encode_divider_reg1(input integer divider);
    logic [5:0] high_count;
    logic [5:0] low_count;
    begin
      if (divider == 1) begin
        high_count = 6'd1;
        low_count = 6'd1;
      end else if (divider > 1) begin
        high_count = 6'(divider / 2);
        low_count = 6'(divider - (divider / 2));
      end else begin
        high_count = 6'd0;
        low_count = 6'd0;
      end
      encode_divider_reg1 = {4'b0000, high_count, low_count};
    end
  endfunction

  function automatic logic [15:0] encode_divider_reg2(
    input logic [15:0] old_value,
    input integer divider
  );
    logic [15:0] value;
    begin
      value = old_value & 16'hfc00;
      value[7] = (divider > 1) && ((divider % 2) != 0);
      value[6] = (divider == 1);
      encode_divider_reg2 = value;
    end
  endfunction
endpackage

// Glitch-free VGA/HD global-clock selector for a 7-series HDMI transmitter.
// The transition controller owns reset sequencing and waits for selected_locked
// before releasing pixel logic. Clock outputs are not gated by LOCKED.
module hdmi_clock_profile_mux (
  input  logic clock_profile_sel, // 0=VGA, 1=shared HD profile
  input  logic vga_pixel_clk,
  input  logic vga_serial_clk,
  input  logic vga_locked,
  input  logic hd_pixel_clk,
  input  logic hd_serial_clk,
  input  logic hd_locked,
  output wire  pixel_clk,
  output wire  serial_clk,
  output logic [1:0] locked_profiles, // [0]=VGA, [1]=HD
  output logic selected_locked
);
  logic [1:0] clock_select_onehot;

  // Decode to a fail-safe one-hot S0/S1 pair. BUFGCTRL's S pins provide the
  // asynchronous, glitch-free select path; CE pins remain asserted and IGNORE
  // remains deasserted. Unknown select values fall back to VGA.
  always_comb begin
    case (clock_profile_sel)
      1'b0: clock_select_onehot = 2'b01;
      1'b1: clock_select_onehot = 2'b10;
      default: clock_select_onehot = 2'b01;
    endcase
  end

  assign locked_profiles = {hd_locked, vga_locked};

  always_comb begin
    case (clock_profile_sel)
      1'b0: selected_locked = vga_locked;
      1'b1: selected_locked = hd_locked;
      default: selected_locked = vga_locked;
    endcase
  end

  BUFGCTRL #(.INIT_OUT(1'b0)) u_pixel_clock_profile_mux (
    .I0(vga_pixel_clk), .I1(hd_pixel_clk), .O(pixel_clk),
    .CE0(1'b1), .CE1(1'b1), .S0(clock_select_onehot[0]), .S1(clock_select_onehot[1]),
    .IGNORE0(1'b0), .IGNORE1(1'b0)
  );

  BUFGCTRL #(.INIT_OUT(1'b0)) u_serial_clock_profile_mux (
    .I0(vga_serial_clk), .I1(hd_serial_clk), .O(serial_clk),
    .CE0(1'b1), .CE1(1'b1), .S0(clock_select_onehot[0]), .S1(clock_select_onehot[1]),
    .IGNORE0(1'b0), .IGNORE1(1'b0)
  );
endmodule

// Four-mode PHY clock tree. The MMCM drives BUFIO/BUFR through its dedicated
// high-performance clock outputs. A fixed feedback multiplier keeps the DRP
// update limited to output dividers and their edge/no-count bits.
module evip_tx_clocks (
 input wire ctrl_clk, input wire resetn, input wire ref_clk,
 input wire [1:0] mode,
 output wire pixel_clk, (* CLOCK_BUFFER_TYPE="NONE" *) output wire serial_clk,
 (* CLOCK_BUFFER_TYPE="NONE" *) output wire serdes_pixel_clk,
 output wire serial_monitor_clk, output wire locked
);
 // Integer reference PLL. VGA 1100/59 * 54/40 MHz, HD 1100/80 * 54/10 MHz.
 wire sd_raw, vga_raw, vga_ref, hd_ref_raw, hd_ref, hd_locked, mmfb_raw, mmfb;
 PLLE2_BASE #(.CLKIN1_PERIOD(20.0), .CLKFBOUT_MULT(22), .DIVCLK_DIVIDE(1),
   .CLKOUT0_DIVIDE(80), .CLKOUT1_DIVIDE(59), .CLKOUT2_DIVIDE(55)) hd_reference (
   .CLKIN1(ref_clk),.RST(!resetn),.PWRDWN(1'b0),.CLKFBIN(mmfb),.CLKFBOUT(mmfb_raw),
   .CLKOUT0(hd_ref_raw),.CLKOUT1(vga_raw),.CLKOUT2(sd_raw),.LOCKED(hd_locked));

 BUFG hd_feedback_buf (.I(mmfb_raw),.O(mmfb));
 BUFG hd_reference_buf (.I(hd_ref_raw),.O(hd_ref));
 reg [1:0] applied_mode;
 // Reference selection changes only while the downstream MMCM is held in reset.
 (* KEEP="TRUE" *) reg sd_selected;
 wire vga_control_clk, sd_control_clk;
 BUFG vga_control (.I(vga_raw),.O(vga_control_clk));
 BUFG sd_control (.I(sd_raw),.O(sd_control_clk));
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] vga_select_meta=2'b11;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] sd_select_meta=0;
 always @(posedge vga_control_clk) vga_select_meta<={vga_select_meta[0],!sd_selected};
 always @(posedge sd_control_clk) sd_select_meta<={sd_select_meta[0],sd_selected};
 BUFGCTRL low_reference (.I0(vga_raw),.I1(sd_raw),
   .S0(vga_select_meta[1]),.S1(sd_select_meta[1]),
   .CE0(1'b1),.CE1(1'b1),.IGNORE0(1'b0),.IGNORE1(1'b0),.O(vga_ref));
 reg [1:0] mode_request_q;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] lock_sync, hd_lock_sync;
 wire ref_locked_sync = hd_lock_sync[1];
 wire mmcm_locked, mmcm_feedback, logic_pixel_raw, monitor_raw;
 wire [15:0] drp_do; wire drp_ready;
 reg [6:0] drp_addr; reg [15:0] drp_di; reg drp_en, drp_we;
 reg mmcm_reset, bufr_clear; reg [3:0] state; reg [2:0] index; reg [4:0] settle;
 reg [15:0] drp_old;
 (* CLOCK_BUFFER_TYPE="NONE" *) wire raw_serial, raw_pixel;
 MMCME2_ADV #(.CLKIN1_PERIOD(53.63636), .CLKIN2_PERIOD(72.72727),
  .CLKFBOUT_MULT_F(54.0),
  .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(8.0), .CLKOUT1_DIVIDE(40),
  .CLKOUT2_DIVIDE(40), .CLKOUT3_DIVIDE(5),
  .COMPENSATION("ZHOLD"), .BANDWIDTH("OPTIMIZED")) serializer_mmcm (
  .CLKIN1(vga_ref),.CLKIN2(hd_ref),.CLKINSEL(!applied_mode[0]),
  .CLKFBIN(mmcm_feedback),.CLKFBOUT(mmcm_feedback),.CLKFBOUTB(),
  .CLKOUT0(raw_serial),.CLKOUT1(raw_pixel),.CLKOUT2(logic_pixel_raw),
  .CLKOUT0B(),.CLKOUT1B(),.CLKOUT2B(),.CLKOUT3(monitor_raw),.CLKOUT3B(),
  .CLKOUT4(),.CLKOUT5(),.CLKOUT6(),
  .RST(mmcm_reset),
  .PWRDWN(1'b0),.LOCKED(mmcm_locked),
  .DCLK(ctrl_clk),.DADDR(drp_addr),.DI(drp_di),.DO(drp_do),
  .DEN(drp_en),.DWE(drp_we),.DRDY(drp_ready),
  .CLKINSTOPPED(),.CLKFBSTOPPED(),.PSDONE(),
  .PSCLK(1'b0),.PSEN(1'b0),.PSINCDEC(1'b0));
 BUFIO u_tmds_bufio (.I(raw_serial), .O(serial_clk));
 BUFR #(.BUFR_DIVIDE("1"), .SIM_DEVICE("7SERIES")) u_serdes_bufr (
  .I(raw_pixel), .CE(1'b1), .CLR(bufr_clear), .O(serdes_pixel_clk));
 BUFG logic_pixel_buffer (.I(logic_pixel_raw),.O(pixel_clk));
 BUFG serial_monitor_buffer (.I(monitor_raw),.O(serial_monitor_clk));
 assign locked=(state==0) && (mode_request_q==applied_mode) && lock_sync[1] && ref_locked_sync;
 function automatic [6:0] reg_addr(input [2:0] i);
  case(i)
   0:reg_addr=7'h08; 1:reg_addr=7'h09;
   2:reg_addr=7'h0a; 3:reg_addr=7'h0b;
   4:reg_addr=7'h0c; default:reg_addr=7'h0d;
  endcase
 endfunction
 always @(posedge ctrl_clk or negedge resetn) begin
  if(!resetn) begin lock_sync<=0;hd_lock_sync<=0;end
  else begin
   lock_sync<={lock_sync[0],mmcm_locked};
   hd_lock_sync<={hd_lock_sync[0],hd_locked};
  end
 end
 // Drive the BUFR asynchronous clear directly from a control-domain
 // register. Lock loss and MMCM reset clear the divided serializer clock.
 always @(posedge ctrl_clk or negedge resetn) begin
  if(!resetn) bufr_clear<=1'b1;
  else if(mmcm_reset || !lock_sync[1] || !ref_locked_sync) bufr_clear<=1'b1;
  else bufr_clear<=1'b0;
 end
 // Update output dividers with fixed feedback M=54.
 always @(posedge ctrl_clk or negedge resetn) begin
  if(!resetn) begin
   sd_selected<=0;applied_mode<=0;mode_request_q<=0;state<=1;settle<=0;index<=0;mmcm_reset<=1;
   drp_en<=0;drp_we<=0;drp_addr<=0;drp_di<=0;drp_old<=0;
  end else begin
   drp_en<=0;drp_we<=0;
   mode_request_q<=mode;
   case(state)
    0:if(mode_request_q!=applied_mode)begin mmcm_reset<=1;settle<=0;state<=7;end
      else if(!ref_locked_sync)begin mmcm_reset<=1;settle<=0;index<=0;state<=1;end
    1:if(settle==31 && ref_locked_sync)begin index<=0;state<=2;end else if(settle!=31)settle<=settle+1'b1;
    2:begin drp_addr<=reg_addr(index);drp_en<=1;state<=3;end
    3:if(drp_ready)begin drp_old<=drp_do;state<=4;end
    4:begin
      if(index[0])
        drp_di<=hdmi_clock_profile_drp_pkg::encode_divider_reg2(
          drp_old,hdmi_clock_profile_drp_pkg::divider_for_output(index[2:1],applied_mode));
      else
        drp_di<=(drp_old & 16'h1000) |
          hdmi_clock_profile_drp_pkg::encode_divider_reg1(
            hdmi_clock_profile_drp_pkg::divider_for_output(index[2:1],applied_mode));
      drp_en<=1;drp_we<=1;state<=5;
    end
    5:if(drp_ready)begin
      if(index==5)begin mmcm_reset<=0;state<=6;settle<=0;end
      else begin index<=index+1'b1;state<=2;end
    end
    6:if(!ref_locked_sync)begin mmcm_reset<=1;index<=0;settle<=0;state<=1;end
      else if(lock_sync[1])begin
        if(settle==31)state<=0;else settle<=settle+1'b1;
      end else settle<=0;
    7:begin sd_selected<=mode_request_q==2;applied_mode<=mode_request_q;settle<=0;state<=1;end
    default:begin mmcm_reset<=1;state<=1;settle<=0;end
   endcase
  end
 end
endmodule
