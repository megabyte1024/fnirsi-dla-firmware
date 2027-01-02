/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ring_reader #(
    parameter integer RING_BLOCKS = 131072
) (
    input  wire         clk,
    input  wire         running,
    input  wire         memory_ready,
    input  wire         writer_busy,
    output reg          capturing = 1'b0,
    input  wire         block_stored_toggle,
    output reg          block_freed_toggle = 1'b0,
    input  wire [15:0]  kept_blocks,
    input  wire         rewind,
    input  wire [17:0]  rewind_target,
    output reg          rewind_pending = 1'b0,
    output wire         block_available,
    input  wire         block_sent,
    input  wire         word_take,
    output wire [31:0]  word,
    output reg          address_valid = 1'b0,
    input  wire         address_ready,
    output wire [17:0]  address_half_block,
    input  wire         beat_valid,
    input  wire [63:0]  beat
);

  localparam [16:0] SLOT_MASK = RING_BLOCKS[16:0] - 17'd1;
  localparam [8:0]  LAST_BEAT_OF_BLOCK = 9'd511;
  localparam [1:0]  BLOCKS_IN_BUFFER = 2'd2;

  reg  [63:0]  buffer [0:1023];
  reg  [9:0]   beats_in = 10'd0;
  reg  [10:0]  words_out = 11'd0;
  reg  [63:0]  buffer_beat = 64'd0;
  reg          high_word = 1'b0;

  reg  [1:0]   blocks_ordered = 2'd0;
  reg  [1:0]   blocks_arrived = 2'd0;
  reg          second_half = 1'b0;
  reg  [17:0]  written = 18'd0;
  reg  [17:0]  fetched = 18'd0;
  reg  [17:0]  sent = 18'd0;
  reg  [17:0]  oldest_kept = 18'd0;
  reg  [2:0]   stored_sync = 3'b000;
  reg  [2:0]   writer_busy_sync = 3'b000;

  wire         block_stored = stored_sync[2] != stored_sync[1];
  wire         nothing_on_its_way = blocks_ordered == blocks_arrived;
  wire         start_over = nothing_on_its_way && (rewind_pending || !capturing);
  wire         order_block = capturing && !rewind_pending && !address_valid && blocks_ordered != BLOCKS_IN_BUFFER &&
                             fetched != written;
  wire         half_ordered = address_valid && address_ready;
  wire         second_half_ordered = half_ordered && second_half;
  wire         block_arrived = beat_valid && beats_in[8:0] == LAST_BEAT_OF_BLOCK;
  wire         block_freed = block_sent && sent - oldest_kept >= {2'd0, kept_blocks};
  wire [10:0]  next_word = start_over ? 11'd0 : words_out + {10'd0, word_take || block_sent};

  assign address_half_block = {fetched[16:0] & SLOT_MASK, second_half};
  assign block_available = blocks_arrived != 2'd0 && capturing && !rewind_pending;
  assign word = high_word ? buffer_beat[63:32] : buffer_beat[31:0];

  always @(posedge clk) begin
    if (beat_valid) buffer[beats_in] <= beat;
    buffer_beat <= buffer[next_word[10:1]];
    high_word <= next_word[0];
    words_out <= next_word;
  end

  always @(posedge clk) begin
    stored_sync <= {stored_sync[1:0], block_stored_toggle};
    writer_busy_sync <= {writer_busy_sync[1:0], writer_busy};
    capturing <= running && (capturing || memory_ready && nothing_on_its_way && !writer_busy_sync[2]);

    address_valid <= order_block || address_valid && !second_half_ordered;
    second_half <= second_half ^ half_ordered;
    beats_in <= start_over ? 10'd0 : beats_in + {9'd0, beat_valid};
    blocks_ordered <= start_over ? 2'd0 : blocks_ordered + {1'b0, order_block} - {1'b0, block_sent};
    blocks_arrived <= start_over ? 2'd0 : blocks_arrived + {1'b0, block_arrived} - {1'b0, block_sent};

    if (block_stored) written <= written + 18'd1;
    if (second_half_ordered) fetched <= fetched + 18'd1;
    if (block_sent) sent <= sent + 18'd1;
    if (block_freed) begin
      oldest_kept <= oldest_kept + 18'd1;
      block_freed_toggle <= !block_freed_toggle;
    end
    if (start_over) begin
      fetched <= sent;
      rewind_pending <= 1'b0;
    end
    if (rewind) begin
      sent <= rewind_target;
      rewind_pending <= 1'b1;
    end
    if (!capturing) begin
      written <= 18'd0;
      sent <= 18'd0;
      oldest_kept <= 18'd0;
      rewind_pending <= 1'b0;
    end
  end

endmodule
