/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module fifo_line_feed (
    input  wire         clk,
    input  wire         line_valid,
    input  wire [7:0]   line_index,
    input  wire [127:0] line,
    input  wire [1:0]   fifo_slot,
    input  wire         send,
    output reg          fifo_line_write = 1'b0,
    output reg  [9:0]   fifo_line_address = 10'd0,
    output reg  [127:0] fifo_line = 128'd0
);

  localparam [7:0] CHECK_LINE = 8'd255;

  wire [31:0]  block_crc32 = ~line[127:96];
  wire [127:0] crc_line = {96'd0, block_crc32};

  always @(posedge clk) begin
    fifo_line_write <= 1'b0;
    if (line_valid) begin
      fifo_line_write <= send;
      fifo_line_address <= {fifo_slot, line_index};
      fifo_line <= line_index == CHECK_LINE ? crc_line : line;
    end
  end

endmodule
