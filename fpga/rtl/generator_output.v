/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module generator_output #(
    parameter integer WIDTH = 28
) (
    input  wire             clk,
    input  wire             restart,
    input  wire [WIDTH-1:0] low_ticks,
    input  wire [WIDTH-1:0] high_ticks,
    output reg              out = 1'b0
);

  localparam [WIDTH-1:0] FIRST_COUNT = 2;

  reg [WIDTH-1:0] count = FIRST_COUNT;
  reg             high_phase = 1'b0;
  reg             phase_ends = 1'b0;
  reg [2:0]       restart_q = 3'b000;
  reg             never_high = 1'b1;
  reg             never_low = 1'b0;
  reg             high_short = 1'b0;
  reg             low_short = 1'b0;
  reg             high_upper_zero = 1'b1;
  reg             low_upper_zero = 1'b1;
  reg             high_lowest = 1'b0;
  reg             low_lowest = 1'b0;

  always @(posedge clk) begin
    restart_q <= {restart_q[1:0], restart};
    high_upper_zero <= high_ticks[WIDTH-1:1] == {(WIDTH - 1) {1'b0}};
    low_upper_zero <= low_ticks[WIDTH-1:1] == {(WIDTH - 1) {1'b0}};
    high_lowest <= high_ticks[0];
    low_lowest <= low_ticks[0];
    never_high <= high_upper_zero && !high_lowest;
    never_low <= low_upper_zero && !low_lowest;
    high_short <= high_upper_zero;
    low_short <= low_upper_zero;
    if (restart_q[2] || never_high || never_low) begin
      high_phase <= 1'b1;
      count <= FIRST_COUNT;
      phase_ends <= high_short;
    end else if (phase_ends) begin
      high_phase <= !high_phase;
      count <= FIRST_COUNT;
      phase_ends <= high_phase ? low_short : high_short;
    end else begin
      count <= count + 1'b1;
      phase_ends <= high_phase ? count == high_ticks : count == low_ticks;
    end
    out <= !never_high && (never_low || high_phase);
  end

endmodule
