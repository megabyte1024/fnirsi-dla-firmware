/*
 * SPDX-License-Identifier: MIT
 */

module generator_output #(
    parameter integer WIDTH = 28
) (
    input  wire             clk,
    input  wire             restart,
    input  wire [WIDTH-1:0] low_ticks,
    input  wire [WIDTH-1:0] high_ticks,
    output reg              out = 1'b0
);

  reg [WIDTH-1:0] left = {WIDTH{1'b0}};
  reg             high_phase = 1'b0;
  reg             never_high = 1'b1;
  reg             never_low = 1'b0;
  wire            phase_ends = left[WIDTH-1:1] == {(WIDTH - 1) {1'b0}};

  always @(posedge clk) begin
    never_high <= high_ticks == {WIDTH{1'b0}};
    never_low <= low_ticks == {WIDTH{1'b0}};
    if (restart || never_high || never_low) begin
      high_phase <= 1'b1;
      left <= high_ticks;
    end else if (phase_ends) begin
      high_phase <= !high_phase;
      left <= high_phase ? low_ticks : high_ticks;
    end else begin
      left <= left - 1'b1;
    end
    out <= !never_high && (never_low || high_phase);
  end

endmodule
