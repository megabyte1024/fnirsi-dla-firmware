/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ring_writer #(
    parameter integer RING_BLOCKS = 131072
) (
    input  wire          clk,
    input  wire          run,
    output reg           busy = 1'b0,
    output reg           overflow = 1'b0,
    input  wire [15:0]   pair,
    input  wire          pair_valid,
    output reg           block_stored_toggle = 1'b0,
    input  wire          block_freed_toggle,
    output reg           address_valid = 1'b0,
    input  wire          address_ready,
    output wire [20:0]   address_group,
    output wire          urgent,
    output reg           line_valid = 1'b0,
    input  wire          line_ready,
    output wire          line_last,
    output reg  [127:0]  line = 128'd0,
    input  wire          group_written
);

  localparam [31:0] BLOCK_END_MARK = 32'h5AC4_B10C;
  localparam [31:0] CRC_START = 32'hFFFF_FFFF;
  localparam [7:0]  LAST_SAMPLE_LINE = 8'd253;
  localparam [9:0]  LEVEL_FULL = 10'd508;
  localparam [9:0]  LEVEL_URGENT = 10'd256;
  localparam [17:0] BLOCKS_OF_RING = RING_BLOCKS[17:0];
  localparam [16:0] SLOT_MASK = RING_BLOCKS[16:0] - 17'd1;

  function [31:0] crc_next(input [31:0] crc_before, input [15:0] data);
    integer bit_index;
    reg [31:0] value;
    begin
      value = crc_before ^ {16'd0, data};
      for (bit_index = 0; bit_index < 16; bit_index = bit_index + 1)
        value = value[0] ? (value >> 1) ^ 32'hEDB8_8320 : value >> 1;
      crc_next = value;
    end
  endfunction

  reg  [127:0] queue [0:511];
  reg  [9:0]   queue_in = 10'd0;
  reg  [9:0]   queue_out = 10'd0;
  reg  [9:0]   queue_level = 10'd0;

  reg  [111:0] first_pairs = 112'd0;
  reg  [2:0]   pair_of_line = 3'd0;
  reg  [31:0]  crc = CRC_START;
  reg  [31:0]  number = 32'd0;
  reg          crc_line_due = 1'b0;
  reg          number_line_due = 1'b0;

  reg  [20:0]  groups_begun = 21'd0;
  reg  [20:0]  groups_written = 21'd0;
  reg  [17:0]  blocks_held = 18'd0;
  reg  [2:0]   freed_sync = 3'b000;

  wire         line_complete = pair_valid && pair_of_line == 3'd7;
  wire         end_line_due = crc_line_due || number_line_due;
  wire         queue_write = line_complete || end_line_due;
  wire [127:0] queue_line = crc_line_due ? {96'd0, ~crc} :
                            number_line_due ? {32'd0, BLOCK_END_MARK, ~number, number} : {pair, first_pairs};
  wire [31:0]  crc_so_far = crc_line_due ? CRC_START : crc;

  wire         block_begins = groups_begun[3:0] == 4'd0;
  wire         block_freed = freed_sync[2] != freed_sync[1];
  wire         address_taken = address_valid && address_ready;
  wire         lines_left = queue_out[3:0] != 4'd0;
  wire         load_line = address_taken || lines_left && (!line_valid || line_ready);
  wire         group_waits = queue_level[9:4] != 6'd0 && !(block_begins && blocks_held == BLOCKS_OF_RING);

  assign address_group = {groups_begun[20:4] & SLOT_MASK, groups_begun[3:0]};
  assign urgent = queue_level >= LEVEL_URGENT;
  assign line_last = !lines_left;

  always @(posedge clk) begin
    if (queue_write) queue[{queue_in[8:1], queue_in[0] ^ end_line_due}] <= queue_line;
    if (load_line) line <= queue[queue_out[8:0]];
  end

  always @(posedge clk) begin
    if (pair_valid) begin
      first_pairs <= {pair, first_pairs[111:16]};
      pair_of_line <= pair_of_line + 3'd1;
    end
    crc <= pair_valid ? crc_next(crc_so_far, pair) : crc_so_far;
    crc_line_due <= line_complete && queue_in[7:0] == LAST_SAMPLE_LINE;
    number_line_due <= crc_line_due;
    if (number_line_due) number <= number + 32'd1;
    if (queue_write && queue_level >= LEVEL_FULL) overflow <= 1'b1;
    if (!run) begin
      pair_of_line <= 3'd0;
      crc <= CRC_START;
      crc_line_due <= 1'b0;
      number_line_due <= 1'b0;
      number <= 32'd0;
      overflow <= 1'b0;
    end
  end

  always @(posedge clk) begin
    freed_sync <= {freed_sync[1:0], block_freed_toggle};
    if (queue_write && !overflow) queue_in <= queue_in + 10'd1;
    if (load_line) queue_out <= queue_out + 10'd1;
    queue_level <= queue_in - queue_out;
    address_valid <= address_valid ? !address_ready : run && !lines_left && !line_valid && group_waits;
    line_valid <= load_line || line_valid && !line_ready;
    if (address_taken) groups_begun <= groups_begun + 21'd1;
    if (group_written) begin
      groups_written <= groups_written + 21'd1;
      if (&groups_written[3:0]) block_stored_toggle <= !block_stored_toggle;
    end
    blocks_held <= blocks_held + {17'd0, address_taken && block_begins} - {17'd0, block_freed};
    busy <= run || address_valid || lines_left || line_valid || groups_written != groups_begun;
    if (!busy) begin
      queue_in <= 10'd0;
      queue_out <= 10'd0;
      groups_begun <= 21'd0;
      groups_written <= 21'd0;
      blocks_held <= 18'd0;
    end
  end

endmodule
