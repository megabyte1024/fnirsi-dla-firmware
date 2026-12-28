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
  localparam integer BANK_R2_DELAY_SAMPLES = 2;
  localparam [7:0]  STEP_RELEASE_RESET = 8'h40;
  localparam [7:0]  STEP_OPEN_GATE = 8'h80;
  localparam [7:0]  STEP_LAST = 8'hFF;

  wire ioclk_r1_raw;
  wire ioclk_r2_raw;
  wire ioclk_r1;
  wire ioclk_r2;
  wire locked_r1;
  wire locked_r2;
  wire rclk_raw;
  wire [CHANNELS*8-1:0] deserialized;
  reg  [CHANNELS*8-1:0] previous = {CHANNELS*8{1'b0}};

  reg  [1:0] locked_sync = 2'b00;
  reg  [7:0] step = 8'd0;
  reg        gate_open = 1'b0;
  reg        divider_run = 1'b0;

  bank_pll u_pll_r1 (.clk_in(clk_ref), .clk_out(ioclk_r1_raw), .locked(locked_r1));
  bank_pll u_pll_r2 (.clk_in(clk_ref), .clk_out(ioclk_r2_raw), .locked(locked_r2));

  GTP_IOCLKBUF #(.GATE_EN("TRUE")) u_gate_r1 (.CLKIN(ioclk_r1_raw), .DI(gate_open), .CLKOUT(ioclk_r1));
  GTP_IOCLKBUF #(.GATE_EN("TRUE")) u_gate_r2 (.CLKIN(ioclk_r2_raw), .DI(gate_open), .CLKOUT(ioclk_r2));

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

  integer lane;

  always @(posedge rclk) begin
    previous <= deserialized;
    for (lane = 0; lane < CHANNELS; lane = lane + 1) begin
      if (BANK_R1_CHANNELS[lane]) samples[lane*8 +: 8] <= deserialized[lane*8 +: 8];
      else samples[lane*8 +: 8] <= {deserialized[lane*8 +: 8 - BANK_R2_DELAY_SAMPLES],
                                    previous[lane*8 + 8 - BANK_R2_DELAY_SAMPLES +: BANK_R2_DELAY_SAMPLES]};
    end
  end

  always @(posedge clk_ref) begin
    locked_sync <= {locked_sync[0], ref_locked && locked_r1 && locked_r2};
    if (!locked_sync[1]) begin
      step <= 8'd0;
      gate_open <= 1'b0;
      divider_run <= 1'b0;
      ready <= 1'b0;
    end else if (step != STEP_LAST) begin
      step <= step + 8'd1;
      if (step == STEP_RELEASE_RESET) divider_run <= 1'b1;
      if (step == STEP_OPEN_GATE) gate_open <= 1'b1;
    end else begin
      ready <= 1'b1;
    end
  end

endmodule
