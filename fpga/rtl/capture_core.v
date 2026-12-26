/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module capture_core #(
    parameter integer CHANNELS = 16,
    parameter integer CHANNEL_BITS = 4
) (
    input  wire         clk,
    input  wire         enable,
    input  wire [3:0]   rate_code,
    input  wire [2:0]   lanes_log2,
    input  wire [9:0]   sample_phase,
    input  wire [16*CHANNEL_BITS-1:0] slot_channels,
    input  wire [CHANNELS*8-1:0] samples,
    output reg  [31:0]  word = 32'd0,
    output reg          word_valid = 1'b0,
    output reg          rate_supported = 1'b0
);

  localparam integer ORDERED_LANES = CHANNELS == 32 ? 4 : 16;

  reg  [9:0]   spacing = 10'd0;
  reg  [9:0]   phase = 10'd0;
  reg  [1:0]   pick_shift = 2'd0;
  reg  [CHANNELS*8-1:0] samples_q = {CHANNELS*8{1'b0}};
  reg  [9:0]   until = 10'd0;
  reg  [CHANNELS*8-1:0] picked = {CHANNELS*8{1'b0}};
  reg  [3:0]   picked_count = 4'd0;
  reg  [CHANNELS*16-1:0] collected = {CHANNELS*16{1'b0}};
  reg  [3:0]   collected_count = 4'd0;
  reg  [CHANNELS*8-1:0] group = {CHANNELS*8{1'b0}};
  reg          group_valid = 1'b0;
  reg  [ORDERED_LANES*8-1:0] ordered = {ORDERED_LANES*8{1'b0}};
  reg          ordered_valid = 1'b0;
  reg  [ORDERED_LANES*8-1:0] emit_bytes = {ORDERED_LANES*8{1'b0}};
  reg  [2:0]   emit_words_left = 3'd0;
  reg  [23:0]  partial = 24'd0;
  reg  [1:0]   partial_bytes = 2'd0;

  wire [5:0]   lanes = 6'd1 << lanes_log2;
  wire [2:0]   words_ordered = CHANNELS == 32 ? 3'd1 : lanes[4:2];
  wire [2:0]   bytes_after = {1'b0, partial_bytes} + lanes[2:0];
  wire [31:0]  lane_bytes = lanes == 6'd1 ? {24'd0, ordered[7:0]} : {16'd0, ordered[15:0]};
  wire [31:0]  partial_joined = {8'd0, partial} | (lane_bytes << (partial_bytes * 8));
  wire         first_pick = until < 10'd8;
  wire         second_pick = spacing == 10'd5 && until <= 10'd2;
  wire [4:0]   collected_total = {1'b0, collected_count} + {1'b0, picked_count};

  wire [CHANNELS*8-1:0] picks;
  wire [CHANNELS*16-1:0] joined;
  wire [CHANNELS*8-1:0] joined_low;
  wire [CHANNELS*16-1:0] joined_carry;
  wire [ORDERED_LANES*8-1:0] ordered_next;
  wire [ORDERED_LANES*CHANNEL_BITS-1:0] source_channels;
  wire         more_words;

  genvar lane;
  generate
    for (lane = 0; lane < CHANNELS; lane = lane + 1) begin : per_lane
      wire [7:0]  channel_samples = samples_q[lane*8 +: 8];
      wire [15:0] padded_samples = {8'd0, channel_samples};
      wire [3:0]  shift = {2'd0, pick_shift};
      wire [15:0] lane_joined = collected[lane*16 +: 16] | ({8'd0, picked[lane*8 +: 8]} << collected_count);

      assign picks[lane*8 +: 8] =
          spacing == 10'd1 ? channel_samples :
          spacing == 10'd2 ? {4'd0, padded_samples[shift + 4'd6], padded_samples[shift + 4'd4],
                              padded_samples[shift + 4'd2], padded_samples[shift]} :
          spacing == 10'd4 ? {6'd0, padded_samples[shift + 4'd4], padded_samples[shift]} :
          {6'd0, second_pick && channel_samples[until[2:0] + 3'd5], first_pick && channel_samples[until[2:0]]};
      assign joined[lane*16 +: 16] = lane_joined;
      assign joined_low[lane*8 +: 8] = lane_joined[7:0];
      assign joined_carry[lane*16 +: 16] = {8'd0, lane_joined[15:8]};
    end

    for (lane = 0; lane < ORDERED_LANES; lane = lane + 1) begin : per_ordered_lane
      wire [CHANNEL_BITS-1:0] source_channel = source_channels[lane*CHANNEL_BITS +: CHANNEL_BITS];
      assign ordered_next[lane*8 +: 8] = group[source_channel*8 +: 8];
    end

    if (CHANNELS == 32) begin : word_by_word
      reg  [2:0]  group_word = 3'd0;
      reg  [19:0] word_channels = {5'd3, 5'd2, 5'd1, 5'd0};
      wire [2:0]  last_word = lanes >= 6'd4 ? lanes[5:2] - 4'd1 : 3'd0;
      wire [2:0]  next_word = (group_valid || more_words) && group_word != last_word ? group_word + 3'd1 : 3'd0;

      assign more_words = group_word != 3'd0;
      assign source_channels = word_channels;

      always @(posedge clk) begin
        group_word <= enable && rate_supported ? next_word : 3'd0;
        word_channels <= lanes == 6'd32 ? {next_word, 2'd3, next_word, 2'd2, next_word, 2'd1, next_word, 2'd0}
                                        : slot_channels[next_word[1:0]*20 +: 20];
      end
    end else begin : whole_group
      assign more_words = 1'b0;
      assign source_channels = slot_channels;
    end
  endgenerate

  always @(posedge clk) begin
    case (rate_code)
      4'd0: spacing <= 10'd1;
      4'd1: spacing <= 10'd2;
      4'd2: spacing <= 10'd4;
      4'd3: spacing <= 10'd5;
      4'd4: spacing <= 10'd8;
      4'd5: spacing <= 10'd10;
      4'd6: spacing <= 10'd20;
      4'd7: spacing <= 10'd25;
      4'd8: spacing <= 10'd40;
      4'd9: spacing <= 10'd50;
      4'd10: spacing <= 10'd100;
      4'd11: spacing <= 10'd200;
      4'd12: spacing <= 10'd250;
      4'd13: spacing <= 10'd500;
      4'd14: spacing <= 10'd1000;
      default: spacing <= 10'd0;
    endcase
    rate_supported <= spacing != 10'd0 && {5'd0, lanes} <= {spacing, 1'b0};
    phase <= sample_phase < spacing ? sample_phase : 10'd0;
    pick_shift <= spacing == 10'd2 ? {1'b0, phase[0]} : spacing == 10'd4 ? phase[1:0] : 2'd0;

    samples_q <= samples;
    word_valid <= 1'b0;
    group_valid <= 1'b0;
    ordered_valid <= group_valid || more_words;

    ordered <= ordered_next;

    if (!enable || !rate_supported) begin
      until <= phase;
      picked <= {CHANNELS*8{1'b0}};
      picked_count <= 4'd0;
      collected <= {CHANNELS*16{1'b0}};
      collected_count <= 4'd0;
      emit_words_left <= 3'd0;
      partial_bytes <= 2'd0;
      partial <= 24'd0;
      ordered_valid <= 1'b0;
    end else begin
      picked <= picks;
      case (spacing)
        10'd1: picked_count <= 4'd8;
        10'd2: picked_count <= 4'd4;
        10'd4: picked_count <= 4'd2;
        default: picked_count <= {3'd0, first_pick} + {3'd0, second_pick};
      endcase
      if (spacing > 10'd4) begin
        if (!first_pick) until <= until - 10'd8;
        else if (second_pick) until <= until + 10'd2;
        else until <= until + spacing - 10'd8;
      end

      if (collected_total >= 5'd8) begin
        group <= joined_low;
        collected <= joined_carry;
        group_valid <= 1'b1;
        collected_count <= collected_total[3:0] - 4'd8;
      end else begin
        collected <= joined;
        collected_count <= collected_total[3:0];
      end

      if (ordered_valid) begin
        if (lanes >= 6'd4) begin
          word <= ordered[31:0];
          word_valid <= 1'b1;
          emit_bytes <= ordered >> 32;
          emit_words_left <= words_ordered - 3'd1;
        end else if (bytes_after == 3'd4) begin
          word <= partial_joined[31:0];
          word_valid <= 1'b1;
          partial_bytes <= 2'd0;
          partial <= 24'd0;
        end else begin
          partial <= partial_joined[23:0];
          partial_bytes <= bytes_after[1:0];
        end
      end else if (emit_words_left != 3'd0) begin
        word <= emit_bytes[31:0];
        word_valid <= 1'b1;
        emit_bytes <= emit_bytes >> 32;
        emit_words_left <= emit_words_left - 3'd1;
      end
    end
  end

endmodule
