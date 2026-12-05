/*
 * SPDX-License-Identifier: MIT
 */

module pwm_output #(
    parameter integer WIDTH = 32
) (
    input  wire             clk,
    input  wire             restart,
    input  wire [WIDTH-1:0] period,
    input  wire [WIDTH-1:0] high_ticks,
    output reg              out = 1'b0
);

  reg [WIDTH-1:0] count = {WIDTH{1'b0}};
  reg [WIDTH-1:0] last_count = {WIDTH{1'b0}};
  reg [WIDTH-1:0] low_above = {WIDTH{1'b0}};
  reg        always_high = 1'b0;
  reg        running = 1'b0;
  reg        high_now = 1'b0;

  always @(posedge clk) begin
    running <= period != {WIDTH{1'b0}};
    last_count <= period - 1'b1;
    always_high <= high_ticks > last_count;
    low_above <= last_count - high_ticks;
    if (!running || restart || count == {WIDTH{1'b0}}) count <= last_count;
    else count <= count - 1'b1;
    high_now <= running && (always_high || count > low_above);
    out <= high_now;
  end

endmodule
