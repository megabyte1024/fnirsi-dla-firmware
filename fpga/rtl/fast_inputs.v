/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module fast_inputs #(
    parameter integer CHANNELS = 16
) (
    input  wire          clk_ref,
    input  wire          ref_locked,
    input  wire [CHANNELS-1:0] pads,
    output wire          rclk,
    output reg  [CHANNELS*8-1:0] samples = {CHANNELS*8{1'b0}},
    output reg           ready = 1'b0
);

  localparam [31:0] BANK_R1_OF_MODEL = CHANNELS == 32 ? 32'h00FF_017F : 32'h0000_0305;
  localparam [CHANNELS-1:0] BANK_R1_CHANNELS = BANK_R1_OF_MODEL[CHANNELS-1:0];
  localparam [7:0]  STEP_RELEASE_RESET = 8'h40;
  localparam [7:0]  STEP_START_CLOCK = 8'h80;
  localparam [7:0]  STEP_LAST = 8'hFF;

  wire ioclk;
  wire ioclk_r1;
  wire ioclk_r2;
  wire locked;
  wire rclk_raw;
  wire [CHANNELS*8-1:0] deserialized;

  reg  [1:0] locked_sync = 2'b00;
  reg  [7:0] step = 8'd0;
  reg        clock_held = 1'b1;
  reg        divider_run = 1'b0;

  pll #(.HOLD_0_ENABLE("TRUE")) u_pll (
      .clk_in(clk_ref), .hold_0(clock_held), .clk_0(ioclk), .clk_1(), .locked(locked)
  );

  GTP_IOCLKBUF #(.GATE_EN("FALSE")) u_clock_r1 (.CLKIN(ioclk), .DI(1'b0), .CLKOUT(ioclk_r1));
  GTP_IOCLKBUF #(.GATE_EN("FALSE")) u_clock_r2 (.CLKIN(ioclk), .DI(1'b0), .CLKOUT(ioclk_r2));

  GTP_IOCLKDIV #(.DIV_FACTOR("4"), .GRS_EN("FALSE")) u_divider (
      .CLKIN(ioclk_r2),
      .RST_N(divider_run),
      .CLKDIVOUT(rclk_raw)
  );

  GTP_CLKBUFG u_rclk (.CLKIN(rclk_raw), .CLKOUT(rclk));

  genvar channel;
  generate
    for (channel = 0; channel < CHANNELS; channel = channel + 1) begin : input_channel
      GTP_ISERDES #(.ISERDES_MODE("IDES8"), .GRS_EN("FALSE"), .LRS_EN("TRUE")) u_deserializer (
          .DI(pads[channel]),
          .ICLK(1'b0),
          .DESCLK(BANK_R1_CHANNELS[channel] ? ioclk_r1 : ioclk_r2),
          .RCLK(rclk),
          .WADDR(3'd0),
          .RADDR(3'd0),
          .RST(!divider_run),
          .DO(deserialized[channel*8 +: 8])
      );
    end
  endgenerate

  always @(posedge rclk) samples <= deserialized;

  always @(posedge clk_ref) begin
    locked_sync <= {locked_sync[0], ref_locked && locked};
    if (!locked_sync[1]) begin
      step <= 8'd0;
      clock_held <= 1'b1;
      divider_run <= 1'b0;
      ready <= 1'b0;
    end else if (step != STEP_LAST) begin
      step <= step + 8'd1;
      if (step == STEP_RELEASE_RESET) divider_run <= 1'b1;
      if (step == STEP_START_CLOCK) clock_held <= 1'b0;
    end else begin
      ready <= 1'b1;
    end
  end

endmodule
