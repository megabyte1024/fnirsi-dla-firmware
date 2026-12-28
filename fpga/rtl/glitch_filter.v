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

  reg  [CHANNELS*8-1:0] recent_words [0:127];
  reg  [6:0]   write_index = 7'd0;
  reg  [CHANNELS*8-1:0] word_to_store = {CHANNELS*8{1'b0}};
  reg  [6:0]   delay_words = 7'd0;
  reg  [2:0]   delay_samples = 3'd0;
  reg  [CHANNELS-1:0] passes_unfiltered = {CHANNELS{1'b0}};
  reg  [CHANNELS*8-1:0] delayed_word = {CHANNELS*8{1'b0}};
  reg  [CHANNELS*8-1:0] delayed_word_later = {CHANNELS*8{1'b0}};
  reg  [CHANNELS*8-1:0] delayed_word_before = {CHANNELS*8{1'b0}};

  wire [9:0]   filter_delay = width > 10'd1 ? width - 10'd1 : 10'd0;

  integer back;

  always @(posedge clk) begin
    more_than_one <= filter_delay;
    more_than_one_later <= more_than_one;
    for (back = 0; back < 8; back = back + 1) needs_same[back] <= width > back[9:0] + 10'd1;
    {delay_words, delay_samples} <= filter_delay;
    passes_unfiltered <= unfiltered;
  end

  always @(posedge clk) begin
    word_to_store <= samples;
    write_index <= write_index + 7'd1;
    recent_words[write_index] <= word_to_store;
    delayed_word <= recent_words[write_index - 7'd1 - delay_words];
    delayed_word_later <= delayed_word;
    delayed_word_before <= delayed_word_later;
  end

  genvar channel;
  genvar bit_number;
  genvar distance;
  generate
    for (channel = 0; channel < CHANNELS; channel = channel + 1) begin : per_channel
      reg  [7:0] word = 8'd0;
      reg  [7:0] compared_word = 8'd0;
      reg  [7:0] same_as_before = 8'd0;
      reg  [7:0] counted_word = 8'd0;
      reg  [7:0] same_since_word_start = 8'd0;
      reg  [7:0] long_enough_in_word = 8'd0;
      reg  [2:0] last_change = 3'd0;
      reg  [10:0] short_by = 11'h7FF;
      reg  [7:0] judged_word = 8'd0;
      reg  [7:0] long_enough = 8'd0;
      reg  [7:0] known_in_half = 8'd0;
      reg  [7:0] level_in_half = 8'd0;
      reg        held_level = 1'b0;
      reg  [7:0] unfiltered_word = 8'd0;

      wire [15:0] two_words = {delayed_word_later[channel*8 +: 8], delayed_word_before[channel*8 +: 8]};
      wire [3:0]  oldest_bit = 4'd8 - {1'b0, delay_samples};
      wire [3:0]  first_half = (level_in_half[3:0] & known_in_half[3:0]) | (~known_in_half[3:0] & {4{held_level}});
      wire [3:0]  second_half = (level_in_half[7:4] & known_in_half[7:4]) | (~known_in_half[7:4] & {4{first_half[3]}});
      wire [7:0]  filtered_word = {second_half, first_half};
      wire        enough_already = short_by[10];
      wire        enough_in_this_word = short_by[9:3] == 7'd0;
      wire [7:0]  enough_from = 8'hFF << short_by[2:0];
      wire [9:0]  short_before = same_since_word_start[7] ? short_by[9:0] & {10{!enough_already}} : more_than_one_later;
      wire [2:0]  change_after_4 = same_as_before[7] ? same_as_before[6] ? same_as_before[5] ? 3'd4 : 3'd5 : 3'd6 : 3'd7;
      wire [2:0]  change_before_4 = same_as_before[3] ? same_as_before[2] ? same_as_before[1] ? 3'd0 : 3'd1 : 3'd2 : 3'd3;
      wire [7:0] since_word_start;
      wire [7:0] in_word;
      wire [7:0] long_enough_with_earlier;
      wire [7:0] known_next;
      wire [7:0] level_next;

      for (bit_number = 0; bit_number < 8; bit_number = bit_number + 1) begin : per_bit
        wire [bit_number:0] same_or_not_needed;

        assign same_or_not_needed[0] = !needs_same[bit_number];
        for (distance = 0; distance < bit_number; distance = distance + 1) begin : per_distance
          assign same_or_not_needed[distance + 1] = same_as_before[bit_number - distance] || !needs_same[distance];
        end
        assign in_word[bit_number] = &same_or_not_needed;
        assign since_word_start[bit_number] = &same_as_before[bit_number:0];
        assign long_enough_with_earlier[bit_number] =
            same_since_word_start[bit_number] &&
            (enough_already || (enough_in_this_word && enough_from[bit_number]));

        if (bit_number % 4 == 0) begin : first_of_half
          assign known_next[bit_number] = long_enough[bit_number];
          assign level_next[bit_number] = judged_word[bit_number];
        end else begin : later_of_half
          assign known_next[bit_number] = |long_enough[bit_number:bit_number / 4 * 4];
          assign level_next[bit_number] =
              long_enough[bit_number] ? judged_word[bit_number] : level_next[bit_number - 1];
        end
      end

      always @(posedge clk) begin
        word <= samples[channel*8 +: 8];

        compared_word <= word;
        same_as_before <= ~(word ^ {word[6:0], compared_word[7]});

        counted_word <= compared_word;
        same_since_word_start <= since_word_start;
        long_enough_in_word <= in_word;
        last_change <= &same_as_before[7:4] ? change_before_4 : change_after_4;

        judged_word <= counted_word;
        long_enough <= long_enough_in_word | long_enough_with_earlier;
        short_by <= {1'b0, short_before} + {8'hFF, last_change};

        known_in_half <= known_next;
        level_in_half <= level_next;

        held_level <= filtered_word[7];
        unfiltered_word <= two_words[oldest_bit +: 8];

        filtered[channel*8 +: 8] <= passes_unfiltered[channel] ? unfiltered_word : filtered_word;
      end
    end
  endgenerate

endmodule
