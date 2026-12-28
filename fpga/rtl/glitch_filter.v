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

  reg  [79:0]  still_needed_after = 80'd0;
  reg  [7:0]   width_is = 8'd0;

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

  integer run;

  always @(posedge clk) begin
    for (run = 1; run <= 8; run = run + 1) begin
      still_needed_after[(run - 1)*10 +: 10] <= width > run[9:0] ? width - run[9:0] : 10'd0;
      width_is[run - 1] <= width == run[9:0] || (run == 1 && width == 10'd0);
    end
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
  genvar length;
  generate
    for (channel = 0; channel < CHANNELS; channel = channel + 1) begin : per_channel
      reg  [7:0] word = 8'd0;
      reg  [7:0] compared_word = 8'd0;
      reg  [7:0] same_as_before = 8'd0;
      reg  [7:0] counted_word = 8'd0;
      reg  [7:0] same_since_word_start = 8'd0;
      reg  [7:0] long_enough_in_word = 8'd0;
      reg  [9:0] needed_after_change = 10'd0;
      reg  [9:0] still_needed = 10'd0;
      reg  [7:0] judged_word = 8'd0;
      reg  [7:0] long_enough = 8'd0;
      reg  [7:0] level_known = 8'd0;
      reg  [7:0] level = 8'd0;
      reg        held_level = 1'b0;
      reg  [7:0] unfiltered_word = 8'd0;

      wire [15:0] two_words = {delayed_word_later[channel*8 +: 8], delayed_word_before[channel*8 +: 8]};
      wire [3:0]  oldest_bit = 4'd8 - {1'b0, delay_samples};
      wire [7:0]  filtered_word = (level & level_known) | (~level_known & {8{held_level}});
      wire [7:0] since_word_start;
      wire [7:0] in_word;
      wire [7:0] ends_run;
      wire [7:0] long_enough_with_earlier;
      wire [7:0] known_next;
      wire [7:0] level_next;
      wire [9:0] needed_choice [0:8];

      assign needed_choice[0] = 10'd0;

      for (bit_number = 0; bit_number < 8; bit_number = bit_number + 1) begin : per_bit
        wire [bit_number:0] fits;

        assign fits[0] = width_is[0];
        for (length = 2; length <= bit_number + 1; length = length + 1) begin : per_length
          assign fits[length - 1] = width_is[length - 1] && (&same_as_before[bit_number -: length - 1]);
        end
        assign in_word[bit_number] = |fits;
        assign since_word_start[bit_number] = &same_as_before[bit_number:0];
        assign long_enough_with_earlier[bit_number] =
            same_since_word_start[bit_number] && still_needed <= 10'd1 + bit_number;

        if (bit_number == 7) begin : last_run
          assign ends_run[7] = !same_as_before[7];
        end else begin : earlier_run
          assign ends_run[bit_number] = !same_as_before[bit_number] && (&same_as_before[7:bit_number + 1]);
        end
        assign needed_choice[bit_number + 1] =
            needed_choice[bit_number] | (still_needed_after[(7 - bit_number)*10 +: 10] & {10{ends_run[bit_number]}});

        if (bit_number == 0) begin : first_level
          assign known_next[0] = long_enough[0];
          assign level_next[0] = judged_word[0];
        end else begin : later_level
          assign known_next[bit_number] = |long_enough[bit_number:0];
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
        needed_after_change <= needed_choice[8];

        judged_word <= counted_word;
        long_enough <= long_enough_in_word | long_enough_with_earlier;
        if (!same_since_word_start[7]) still_needed <= needed_after_change;
        else still_needed <= still_needed > 10'd8 ? still_needed - 10'd8 : 10'd0;

        level_known <= known_next;
        level <= level_next;

        held_level <= filtered_word[7];
        unfiltered_word <= two_words[oldest_bit +: 8];

        filtered[channel*8 +: 8] <= passes_unfiltered[channel] ? unfiltered_word : filtered_word;
      end
    end
  endgenerate

endmodule
