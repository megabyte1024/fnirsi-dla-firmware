/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module clock_200m (
    input  wire clk_50m,
    output wire clk_200m,
    output wire clk_ref,
    output wire locked
);

  GTP_PLL_E1 #(
      .CLKIN_FREQ(50.0),
      .STATIC_RATIOI(1),
      .STATIC_RATIOF(20),
      .STATIC_RATIO0(5),
      .STATIC_DUTY0(5),
      .STATIC_RATIO1(10),
      .STATIC_DUTY1(10),
      .STATIC_DUTYF(20),
      .INTERNAL_FB("ENABLE"),
      .EXTERNAL_FB("DISABLE"),
      .SIM_DEVICE("PGL22G"),
      .BANDWIDTH("OPTIMIZED")
  ) u_pll (
      .CLKOUT0(clk_200m),
      .CLKOUT0_EXT(),
      .CLKOUT1(clk_ref),
      .CLKOUT2(),
      .CLKOUT3(),
      .CLKOUT4(),
      .CLKOUT5(),
      .CLKSWITCH_FLAG(),
      .LOCK(locked),
      .CLKIN1(clk_50m),
      .CLKIN2(1'b0),
      .CLKFB(1'b0),
      .CLKIN_SEL(1'b0),
      .CLKIN_SEL_EN(1'b0),
      .PFDEN(1'b1),
      .RATIOI(10'd0),
      .RATIO0(10'd0),
      .RATIO1(10'd0),
      .RATIO2(10'd0),
      .RATIO3(10'd0),
      .RATIO4(10'd0),
      .RATIOF(10'd0),
      .DUTY0(10'd0),
      .DUTY1(10'd0),
      .DUTY2(10'd0),
      .DUTY3(10'd0),
      .DUTY4(10'd0),
      .DUTYF(10'd0),
      .PHASE0(3'd0),
      .PHASE1(3'd0),
      .PHASE2(3'd0),
      .PHASE3(3'd0),
      .PHASE4(3'd0),
      .PHASEF(3'd0),
      .CPHASE0(10'd0),
      .CPHASE1(10'd0),
      .CPHASE2(10'd0),
      .CPHASE3(10'd0),
      .CPHASE4(10'd0),
      .CPHASEF(10'd0),
      .CLKOUT0_SYN(1'b0),
      .CLKOUT0_EXT_SYN(1'b0),
      .CLKOUT1_SYN(1'b0),
      .CLKOUT2_SYN(1'b0),
      .CLKOUT3_SYN(1'b0),
      .CLKOUT4_SYN(1'b0),
      .CLKOUT5_SYN(1'b0),
      .PLL_PWD(1'b0),
      .RST(1'b0),
      .RSTODIV_PHASE(1'b0)
  );

endmodule
