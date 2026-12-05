/*
 * SPDX-License-Identifier: MIT
 */

module line_fifo #(
    parameter integer LINE_BITS = 12
) (
    input  wire                 write_clk,
    input  wire                 write_reset,
    input  wire                 write_valid,
    input  wire [127:0]         write_data,
    output reg                  overflow = 1'b0,
    output reg  [LINE_BITS:0]   write_level = {(LINE_BITS + 1){1'b0}},
    input  wire                 read_clk,
    input  wire                 read_reset,
    input  wire                 read_take,
    output wire [31:0]          read_data,
    output reg  [LINE_BITS+2:0] read_count = {(LINE_BITS + 3){1'b0}}
);

  localparam [LINE_BITS:0] DEPTH = {1'b1, {LINE_BITS{1'b0}}};
  localparam [LINE_BITS:0] FULL_LEVEL = DEPTH - 4;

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
  reg                  memory_write_q = 1'b0;
  reg  [LINE_BITS-1:0] memory_address_q = {LINE_BITS{1'b0}};
  reg  [127:0]         memory_data_q = 128'd0;
  wire [LINE_BITS:0]   lines_stored = write_line - read_line_at_write;
  reg                  write_reset_q = 1'b1;

  reg  [LINE_BITS+2:0] read_word = {(LINE_BITS + 3){1'b0}};
  reg  [LINE_BITS:0]   read_gray = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_gray_sync0 = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_gray_sync1 = {(LINE_BITS + 1){1'b0}};
  reg  [LINE_BITS:0]   write_line_at_read = {(LINE_BITS + 1){1'b0}};
  reg  [127:0]         read_line = 128'd0;
  reg  [1:0]           read_select = 2'd0;
  wire [LINE_BITS+2:0] read_word_next = read_word + (read_take ? 1'b1 : 1'b0);

  assign read_data = read_line[read_select*32 +: 32];

  always @(posedge write_clk) begin
    read_gray_sync0 <= read_gray;
    read_gray_sync1 <= read_gray_sync0;
    read_line_at_write <= from_gray(read_gray_sync1);
    write_level <= lines_stored;
    full <= write_level >= FULL_LEVEL - 2;
    memory_write <= 1'b0;
    memory_write_q <= memory_write;
    memory_address_q <= memory_address;
    memory_data_q <= memory_data;
    if (memory_write_q) memory[memory_address_q] <= memory_data_q;
    write_reset_q <= write_reset;
    if (write_reset_q) begin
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
    read_line <= memory[read_word_next[LINE_BITS+1:2]];
    read_select <= read_word_next[1:0];
    if (read_reset) begin
      read_word <= {(LINE_BITS + 3){1'b0}};
      read_gray <= {(LINE_BITS + 1){1'b0}};
      read_count <= {(LINE_BITS + 3){1'b0}};
    end else begin
      read_word <= read_word_next;
      read_gray <= to_gray(read_word_next[LINE_BITS+2:2]);
      read_count <= {write_line_at_read, 2'b00} - read_word_next;
    end
  end

endmodule
