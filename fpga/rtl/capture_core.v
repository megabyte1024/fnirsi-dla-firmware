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

  localparam integer LANES_PER_WORD = 4;
  localparam integer WORD_CHANNEL_BITS = LANES_PER_WORD * CHANNEL_BITS;
  localparam integer HISTORY = 7;

  reg  [9:0]   spacing = 10'd0;
  reg  [9:0]   phase = 10'd0;
  reg          every_sample = 1'b0;
  reg          one_word_apart = 1'b0;
  reg          two_picks_possible = 1'b0;
  reg  [9:0]   step_after_pick = 10'd0;
  reg  [2:0]   first_pick_start = 3'd0;
  reg  [2:0]   second_pick_start = 3'd0;
  reg  [CHANNELS*8-1:0] samples_q = {CHANNELS*8{1'b0}};
  reg  [9:0]   until = 10'd0;
  reg  [CHANNELS*8-1:0] picked = {CHANNELS*8{1'b0}};
  reg  [3:0]   picked_count = 4'd0;
  reg  [CHANNELS*HISTORY-1:0] history = {CHANNELS*HISTORY{1'b0}};
  reg  [2:0]   collected_count = 3'd0;
  reg  [CHANNELS*8-1:0] group = {CHANNELS*8{1'b0}};
  reg          group_valid = 1'b0;
  reg  [2:0]   group_word = 3'd0;
  reg  [WORD_CHANNEL_BITS-1:0] word_channels = {WORD_CHANNEL_BITS{1'b0}};
  reg  [31:0]  ordered = 32'd0;
  reg          ordered_valid = 1'b0;
  reg  [23:0]  partial = 24'd0;
  reg  [1:0]   partial_bytes = 2'd0;

  wire [5:0]   lanes = 6'd1 << lanes_log2;
  wire [2:0]   bytes_after = {1'b0, partial_bytes} + lanes[2:0];
  wire [31:0]  lane_bytes = lanes == 6'd1 ? {24'd0, ordered[7:0]} : {16'd0, ordered[15:0]};
  wire [31:0]  partial_joined = {8'd0, partial} | (lane_bytes << (partial_bytes * 8));
  wire         first_pick = until < 10'd8;
  wire         second_pick = two_picks_possible && until <= 10'd2;
  wire [2:0]   first_pick_at = first_pick_start | (one_word_apart ? until[2:0] : 3'd0);
  wire [2:0]   second_pick_at = one_word_apart ? until[2:0] + 3'd5 : second_pick_start;
  wire [3:0]   collected_total = {1'b0, collected_count} + picked_count;
  wire         last_two_picks_fit = collected_count != 3'd7;
  wire         more_words = group_word != 3'd0;
  wire [2:0]   last_word = lanes == 6'd32 ? 3'd7 : lanes == 6'd16 ? 3'd3 : lanes == 6'd8 ? 3'd1 : 3'd0;
  wire [2:0]   next_word = (group_valid || more_words) && group_word != last_word ? group_word + 3'd1 : 3'd0;

  wire [CHANNELS*8-1:0] picks;
  wire [CHANNELS*HISTORY-1:0] history_next;
  wire [CHANNELS*8-1:0] completed;
  wire [WORD_CHANNEL_BITS-1:0] next_channels;
  wire [31:0]  ordered_next;

  genvar lane;
  generate
    for (lane = 0; lane < CHANNELS; lane = lane + 1) begin : per_lane
      wire [7:0]  now = samples_q[lane*8 +: 8];
      wire [7:0]  newer = picked[lane*8 +: 8];
      wire [HISTORY-1:0] earlier = history[lane*HISTORY +: HISTORY];

      assign picks[lane*8 +: 8] = {now[7:4],
                                   every_sample ? now[3] : first_pick_start[0] ? now[7] : now[6],
                                   every_sample ? now[2] : first_pick_start[0] ? now[5] : now[4],
                                   now[second_pick_at], now[first_pick_at]};
      assign history_next[lane*HISTORY +: HISTORY] =
          picked_count[2] ? {newer[3:0], earlier[6:4]} :
          picked_count[1] ? {newer[1:0], earlier[6:2]} : {newer[0], earlier[6:1]};
      assign completed[lane*8 +: 8] =
          picked_count[3] ? newer :
          picked_count[2] ? {newer[3:0], earlier[6:3]} :
          picked_count[1] && last_two_picks_fit ? {newer[1:0], earlier[6:1]} : {newer[0], earlier};
    end

    for (lane = 0; lane < LANES_PER_WORD; lane = lane + 1) begin : per_ordered_lane
      wire [CHANNEL_BITS-1:0] source_channel = word_channels[lane*CHANNEL_BITS +: CHANNEL_BITS];
      assign ordered_next[lane*8 +: 8] = group[source_channel*8 +: 8];
    end

    if (CHANNELS == 32) begin : up_to_32_lanes
      assign next_channels = lanes == 6'd32 ? {next_word, 2'd3, next_word, 2'd2, next_word, 2'd1, next_word, 2'd0}
                                            : slot_channels[next_word[1:0]*WORD_CHANNEL_BITS +: WORD_CHANNEL_BITS];
    end else begin : up_to_16_lanes
      assign next_channels = slot_channels[next_word[1:0]*WORD_CHANNEL_BITS +: WORD_CHANNEL_BITS];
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
    every_sample <= spacing == 10'd1;
    one_word_apart <= spacing > 10'd4;
    two_picks_possible <= spacing == 10'd5;
    step_after_pick <= spacing - 10'd8;
    first_pick_start <= spacing == 10'd2 ? {2'd0, phase[0]} : spacing == 10'd4 ? {1'b0, phase[1:0]} : 3'd0;
    second_pick_start <= spacing == 10'd1 ? 3'd1 : spacing == 10'd2 ? {2'd1, phase[0]} : {1'b1, phase[1:0]};

    samples_q <= samples;
    word_valid <= 1'b0;
    group_valid <= 1'b0;
    ordered_valid <= group_valid || more_words;

    ordered <= ordered_next;
    word_channels <= next_channels;
    picked <= picks;
    if (picked_count != 4'd0) history <= history_next;
    if (collected_total[3]) group <= completed;

    if (!enable || !rate_supported) begin
      until <= phase;
      picked_count <= 4'd0;
      collected_count <= 3'd0;
      group_word <= 3'd0;
      partial_bytes <= 2'd0;
      partial <= 24'd0;
      ordered_valid <= 1'b0;
    end else begin
      group_word <= next_word;
      group_valid <= collected_total[3];
      collected_count <= collected_total[2:0];
      case (spacing)
        10'd1: picked_count <= 4'd8;
        10'd2: picked_count <= 4'd4;
        10'd4: picked_count <= 4'd2;
        default: picked_count <= {3'd0, first_pick} + {3'd0, second_pick};
      endcase
      if (one_word_apart) begin
        if (!first_pick) until <= until - 10'd8;
        else if (second_pick) until <= until + 10'd2;
        else until <= until + step_after_pick;
      end

      if (ordered_valid) begin
        if (lanes >= 6'd4) begin
          word <= ordered;
          word_valid <= 1'b1;
        end else if (bytes_after == 3'd4) begin
          word <= partial_joined;
          word_valid <= 1'b1;
          partial_bytes <= 2'd0;
          partial <= 24'd0;
        end else begin
          partial <= partial_joined[23:0];
          partial_bytes <= bytes_after[1:0];
        end
      end
    end
  end

endmodule
