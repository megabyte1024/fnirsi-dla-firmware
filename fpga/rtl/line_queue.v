/*
 * SPDX-License-Identifier: MIT
 */

module line_queue #(
    parameter integer LINE_BITS = 9
) (
    input  wire         write_clk,
    input  wire         write_reset,
    input  wire         write_valid,
    input  wire [127:0] write_data,
    output reg          overflow = 1'b0,
    input  wire         read_clk,
    input  wire         read_reset,
    input  wire         read_take,
    output reg          read_valid = 1'b0,
    output reg  [127:0] read_data = 128'd0,
    output reg          read_urgent = 1'b0
);

  localparam [LINE_BITS:0] DEPTH = {1'b1, {LINE_BITS{1'b0}}};
  localparam [LINE_BITS:0] FULL_LEVEL = DEPTH - 4;
  localparam [LINE_BITS:0] URGENT_LEVEL = DEPTH >> 2;

  function [LINE_BITS:0] to_gray(input [LINE_BITS:0] value);
    to_gray = value ^ (value >> 1);
  endfunction

  function [LINE_BITS:0] from_gray(input [LINE_BITS:0] value);
    integer index;
    begin
      from_gray[LINE_BITS] = value[LINE_BITS];
      for (index = LINE_BITS - 1; index >= 0; index = index - 1)
        from_gray[index] = from_gray[index + 1] ^ value[index];
    end
  endfunction

  reg [127:0] memory [0:(1 << LINE_BITS) - 1];

  reg  [LINE_BITS:0]   write_line = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_gray = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   read_gray_sync0 = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   read_gray_sync1 = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   read_line_at_write = {(LINE_BITS + 1){1'b0}};
  reg                  full = 1'b0;
  reg                  memory_write = 1'b0;
  reg  [LINE_BITS-1:0] memory_address = {LINE_BITS{1'b0}};
  reg  [127:0]         memory_data = 128'd0;
  wire [LINE_BITS:0]   lines_stored = write_line - read_line_at_write;

  reg  [LINE_BITS:0]   read_line = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   read_gray = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_gray_sync0 = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_gray_sync1 = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_line_at_read = {(LINE_BITS + 1){1'b0}};
  reg  [127:0]         fetched = 128'd0;
  reg                  fetching = 1'b0;
  wire                 output_free = !read_valid || read_take;
  wire [LINE_BITS:0]   lines_waiting = write_line_at_read - read_line;
  reg                  read_reset_q = 1'b1;

  always @(posedge write_clk) begin
    read_gray_sync0 <= read_gray;
    read_gray_sync1 <= read_gray_sync0;
    read_line_at_write <= from_gray(read_gray_sync1);
    full <= lines_stored >= FULL_LEVEL;
    memory_write <= 1'b0;
    if (memory_write) memory[memory_address] <= memory_data;
    if (write_reset) begin
      write_line <= {(LINE_BITS + 1){1'b0}};
      write_gray <= {(LINE_BITS + 1){1'b0}};
      overflow <= 1'b0;
    end else if (write_valid) begin
      if (full || overflow) begin
        overflow <= 1'b1;
      end else begin
        memory_write <= 1'b1;
        memory_address <= write_line[LINE_BITS-1:0];
        memory_data <= write_data;
        write_line <= write_line + 1'b1;
        write_gray <= to_gray(write_line + 1'b1);
      end
    end
  end

  always @(posedge read_clk) begin
    write_gray_sync0 <= write_gray;
    write_gray_sync1 <= write_gray_sync0;
    write_line_at_read <= from_gray(write_gray_sync1);
    read_reset_q <= read_reset;
    read_urgent <= !read_reset_q && lines_waiting >= URGENT_LEVEL;
    fetched <= memory[read_line[LINE_BITS-1:0]];
    if (read_reset_q) begin
      read_line <= {(LINE_BITS + 1){1'b0}};
      read_gray <= {(LINE_BITS + 1){1'b0}};
      read_valid <= 1'b0;
      fetching <= 1'b0;
    end else begin
      if (read_take) read_valid <= 1'b0;
      if (fetching) begin
        read_data <= fetched;
        read_valid <= 1'b1;
        fetching <= 1'b0;
      end else if (output_free && read_line != write_line_at_read) begin
        fetching <= 1'b1;
        read_line <= read_line + 1'b1;
        read_gray <= to_gray(read_line + 1'b1);
      end
    end
  end

endmodule
