/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module pll #(
    parameter real    INPUT_MHZ = 100.0,
    parameter integer MULTIPLY = 10,
    parameter integer DIVIDE_0 = 2,
    parameter integer DIVIDE_1 = 2,
    parameter         HOLD_0_ENABLE = "FALSE"
) (
    input  wire clk_in,
    input  wire hold_0,
    output wire clk_0,
    output wire clk_1,
    output wire locked
);

  GTP_PLL_E1 #(
      .CLKIN_FREQ(INPUT_MHZ), .STATIC_RATIOI(1), .STATIC_RATIOF(MULTIPLY), .STATIC_DUTYF(MULTIPLY),
      .STATIC_RATIO0(DIVIDE_0), .STATIC_DUTY0(DIVIDE_0), .STATIC_RATIO1(DIVIDE_1), .STATIC_DUTY1(DIVIDE_1),
      .CLKOUT0_SYN_EN(HOLD_0_ENABLE), .INTERNAL_FB("ENABLE"), .EXTERNAL_FB("DISABLE"), .SIM_DEVICE("PGL22G"),
      .BANDWIDTH("OPTIMIZED")
  ) u_pll (
      .CLKIN1(clk_in), .CLKIN2(1'b0), .CLKFB(1'b0), .CLKIN_SEL(1'b0), .CLKIN_SEL_EN(1'b0), .PFDEN(1'b1),
      .RATIOI(10'd0), .RATIO0(10'd0), .RATIO1(10'd0), .RATIO2(10'd0), .RATIO3(10'd0), .RATIO4(10'd0), .RATIOF(10'd0),
      .DUTY0(10'd0), .DUTY1(10'd0), .DUTY2(10'd0), .DUTY3(10'd0), .DUTY4(10'd0), .DUTYF(10'd0),
      .PHASE0(3'd0), .PHASE1(3'd0), .PHASE2(3'd0), .PHASE3(3'd0), .PHASE4(3'd0), .PHASEF(3'd0),
      .CPHASE0(10'd0), .CPHASE1(10'd0), .CPHASE2(10'd0), .CPHASE3(10'd0), .CPHASE4(10'd0), .CPHASEF(10'd0),
      .CLKOUT0_SYN(hold_0), .CLKOUT0_EXT_SYN(1'b0), .CLKOUT1_SYN(1'b0), .CLKOUT2_SYN(1'b0), .CLKOUT3_SYN(1'b0),
      .CLKOUT4_SYN(1'b0), .CLKOUT5_SYN(1'b0), .PLL_PWD(1'b0), .RST(1'b0), .RSTODIV_PHASE(1'b0),
      .CLKOUT0(clk_0), .CLKOUT0_EXT(), .CLKOUT1(clk_1), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
      .CLKSWITCH_FLAG(), .LOCK(locked)
  );

endmodule
