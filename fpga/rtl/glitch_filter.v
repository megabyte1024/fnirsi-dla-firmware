/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module glitch_filter #(
    parameter integer CHANNELS = 16
) (
    input  wire         clk,
    input  wire [9:0]   width,
    input  wire [CHANNELS-1:0] unfiltered,
    input  wire [CHANNELS*8-1:0] samples,
    output reg  [CHANNELS*8-1:0] filtered = {CHANNELS*8{1'b0}}
);

  reg  [9:0]   more_than_one = 10'd0;
  reg  [9:0]   more_than_one_later = 10'd0;
  reg  [7:0]   needs_same = 8'hFF;
  reg  [CHANNELS-1:0] passes_unfiltered = {CHANNELS{1'b0}};

  reg  [CHANNELS*8-1:0] recent_words [0:127];
  reg  [6:0]   write_index = 7'd0;
  reg  [CHANNELS*8-1:0] newest_word = {CHANNELS*8{1'b0}};
  reg  [CHANNELS*8-1:0] delayed_word = {CHANNELS*8{1'b0}};
  reg  [CHANNELS*8-1:0] delayed_word_before = {CHANNELS*8{1'b0}};

  wire [2:0]   delay_samples = more_than_one[2:0];

  integer back;

  always @(posedge clk) begin
    more_than_one <= width > 10'd1 ? width - 10'd1 : 10'd0;
    more_than_one_later <= more_than_one;
    for (back = 0; back < 8; back = back + 1) needs_same[back] <= width > back[9:0] + 10'd1;
    passes_unfiltered <= unfiltered;

    newest_word <= samples;
    write_index <= write_index + 7'd1;
    recent_words[write_index] <= newest_word;
    delayed_word <= recent_words[write_index - 7'd1 - more_than_one[9:3]];
    delayed_word_before <= delayed_word;
  end

  genvar channel;
  genvar bit_number;
  genvar distance;
  generate
    for (channel = 0; channel < CHANNELS; channel = channel + 1) begin : per_channel
      reg        sample_before = 1'b0;
      reg  [7:0] same_as_before = 8'd0;
      reg  [7:0] same_since_word_start = 8'd0;
      reg  [7:0] long_enough_in_word = 8'd0;
      reg  [2:0] last_change = 3'd0;
      reg  [10:0] short_by = 11'h7FF;
      reg  [7:0] long_enough = 8'd0;
      reg  [7:0] level = 8'd0;

      wire [7:0]  word = newest_word[channel*8 +: 8];
      wire [15:0] two_words = {delayed_word[channel*8 +: 8], delayed_word_before[channel*8 +: 8]};
      wire [3:0]  oldest_bit = 4'd8 - {1'b0, delay_samples};
      wire        enough_already = short_by[10];
      wire        enough_in_this_word = short_by[9:3] == 7'd0;
      wire [7:0]  enough_from = 8'hFF << short_by[2:0];
      wire [9:0]  short_before = same_since_word_start[7] ? short_by[9:0] & {10{!enough_already}} : more_than_one_later;
      wire [2:0]  change_after_4 = same_as_before[7] ? same_as_before[6] ? same_as_before[5] ? 3'd4 : 3'd5 : 3'd6 : 3'd7;
      wire [2:0]  change_before_4 = same_as_before[3] ? same_as_before[2] ? same_as_before[1] ? 3'd0 : 3'd1 : 3'd2 : 3'd3;
      wire [7:0]  since_word_start;
      wire [7:0]  in_word;
      wire [8:0]  level_held;

      assign level_held[0] = filtered[channel*8 + 7];
      for (bit_number = 0; bit_number < 8; bit_number = bit_number + 1) begin : per_bit
        wire [bit_number:0] same_or_not_needed;

        assign same_or_not_needed[0] = !needs_same[bit_number];
        for (distance = 0; distance < bit_number; distance = distance + 1) begin : per_distance
          assign same_or_not_needed[distance + 1] = same_as_before[bit_number - distance] || !needs_same[distance];
        end
        assign in_word[bit_number] = &same_or_not_needed;
        assign since_word_start[bit_number] = &same_as_before[bit_number:0];
        assign level_held[bit_number + 1] = long_enough[bit_number] ? level[bit_number] : level_held[bit_number];
      end

      always @(posedge clk) begin
        sample_before <= word[7];
        same_as_before <= ~(word ^ {word[6:0], sample_before});

        same_since_word_start <= since_word_start;
        long_enough_in_word <= in_word;
        last_change <= &same_as_before[7:4] ? change_before_4 : change_after_4;

        short_by <= {1'b0, short_before} + {8'hFF, last_change};
        long_enough <= {8{passes_unfiltered[channel]}} | long_enough_in_word |
                       (same_since_word_start & ({8{enough_already}} | ({8{enough_in_this_word}} & enough_from)));
        level <= two_words[oldest_bit +: 8];

        filtered[channel*8 +: 8] <= level_held[8:1];
      end
    end
  endgenerate

endmodule
