/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module block_fifo (
    input  wire         write_clk,
    input  wire         write_reset,
    input  wire         line_write,
    input  wire [9:0]   line_address,
    input  wire [127:0] line_data,
    input  wire         commit,
    output reg  [2:0]   read_block_at_write = 3'd0,
    input  wire         read_clk,
    input  wire         read_reset,
    input  wire         read_take,
    input  wire         block_done,
    input  wire         skip_enable,
    input  wire [2:0]   skip_target,
    output wire [31:0]  read_data,
    output wire         block_available,
    output wire [2:0]   read_block_now
);

  function [2:0] to_gray(input [2:0] value);
    to_gray = value ^ (value >> 1);
  endfunction

  function [2:0] from_gray(input [2:0] value);
    from_gray = {value[2], value[2] ^ value[1], value[2] ^ value[1] ^ value[0]};
  endfunction

  reg [127:0] memory [0:1023];

  reg          line_write_q = 1'b0;
  reg  [9:0]   line_address_q = 10'd0;
  reg  [127:0] line_data_q = 128'd0;
  reg          line_write_qq = 1'b0;
  reg  [9:0]   line_address_qq = 10'd0;
  reg  [127:0] line_data_qq = 128'd0;
  reg  [3:0]   commit_delay = 4'd0;
  reg  [2:0]   write_block = 3'd0;
  reg  [2:0]   write_gray = 3'd0;
  reg  [2:0]   read_gray_sync0 = 3'd0;
  reg  [2:0]   read_gray_sync1 = 3'd0;

  reg  [2:0]   read_block = 3'd0;
  reg  [9:0]   read_word = 10'd0;
  reg  [2:0]   read_gray = 3'd0;
  reg  [2:0]   write_gray_sync0 = 3'd0;
  reg  [2:0]   write_gray_sync1 = 3'd0;
  reg  [2:0]   write_block_at_read = 3'd0;
  reg  [127:0] read_line = 128'd0;
  reg  [1:0]   read_select = 2'd0;
  wire         skip_step = skip_enable && read_block != skip_target && write_block_at_read != read_block;
  wire [9:0]   read_word_next = read_reset || block_done ? 10'd0 : read_word + (read_take ? 10'd1 : 10'd0);
  wire [2:0]   read_block_next = read_reset ? 3'd0 : read_block + (block_done || skip_step ? 3'd1 : 3'd0);

  assign read_data = read_line[read_select*32 +: 32];
  assign block_available = write_block_at_read != read_block;
  assign read_block_now = read_block;

  always @(posedge write_clk) begin
    read_gray_sync0 <= read_gray;
    read_gray_sync1 <= read_gray_sync0;
    read_block_at_write <= from_gray(read_gray_sync1);
    line_write_q <= line_write && !write_reset;
    line_address_q <= line_address;
    line_data_q <= line_data;
    line_write_qq <= line_write_q;
    line_address_qq <= line_address_q;
    line_data_qq <= line_data_q;
    if (line_write_qq) memory[line_address_qq] <= line_data_qq;
    commit_delay <= {commit_delay[2:0], commit && !write_reset};
    if (write_reset) begin
      write_block <= 3'd0;
      write_gray <= 3'd0;
      commit_delay <= 4'd0;
    end else if (commit_delay[3]) begin
      write_block <= write_block + 3'd1;
      write_gray <= to_gray(write_block + 3'd1);
    end
  end

  always @(posedge read_clk) begin
    write_gray_sync0 <= write_gray;
    write_gray_sync1 <= write_gray_sync0;
    write_block_at_read <= from_gray(write_gray_sync1);
    read_line <= memory[{read_block_next[1:0], read_word_next[9:2]}];
    read_select <= read_word_next[1:0];
    read_word <= read_word_next;
    read_block <= read_block_next;
    read_gray <= to_gray(read_block_next);
  end

endmodule
