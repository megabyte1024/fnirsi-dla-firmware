/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module led_light (
    input  wire       clk,
    input  wire [2:0] light_n,
    output reg  [2:0] led_n = 3'b111
);

  reg [2:0] light_sync = 3'b111;

  always @(posedge clk) begin
    light_sync <= light_n;
    led_n <= light_sync;
  end

endmodule
