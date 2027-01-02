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
    input  wire [9:0]   spacing,
    input  wire [2:0]   lanes_log2,
    input  wire         order_clk,
    input  wire         order_write,
    input  wire [3:0]   order_pair,
    input  wire [2*CHANNEL_BITS-1:0] order_channels,
    input  wire [CHANNELS*8-1:0] samples,
    output reg  [15:0]  pair = 16'd0,
    output reg          pair_valid = 1'b0
);

  reg  [2*CHANNEL_BITS-1:0] order [0:15];

  reg          take_8 = 1'b0;
  reg          take_4 = 1'b0;
  reg          take_2 = 1'b0;
  reg          take_2_or_1 = 1'b0;
  reg          one_lane = 1'b0;
  reg  [3:0]   last_pair = 4'd0;
  reg  [9:0]   until = 10'd0;
  reg  [2:0]   collected_count = 3'd0;
  reg          collected_all = 1'b0;
  reg  [CHANNELS*8-1:0] collected = {CHANNELS*8{1'b0}};
  reg  [CHANNELS*8-1:0] group = {CHANNELS*8{1'b0}};
  reg          group_valid = 1'b0;
  reg  [3:0]   pair_index = 4'd0;
  reg  [2*CHANNEL_BITS-1:0] pair_channels = {2*CHANNEL_BITS{1'b0}};
  reg          second_byte = 1'b0;

  wire         first = until < 10'd8;
  wire         second = take_2_or_1 && until < 10'd3;
  wire [3:0]   taken = take_8 ? 4'd8 : take_4 ? 4'd4 : take_2 ? 4'd2 : {2'd0, second, first && !second};
  wire [3:0]   collected_total = {1'b0, collected_count} + taken;
  wire         pair_due = group_valid || pair_index != 4'd0;
  wire [3:0]   next_pair = pair_due && pair_index != last_pair ? pair_index + 4'd1 : 4'd0;
  wire [7:0]   low_byte = group[pair_channels[0 +: CHANNEL_BITS]*8 +: 8];
  wire [7:0]   high_byte = group[pair_channels[CHANNEL_BITS +: CHANNEL_BITS]*8 +: 8];

  genvar channel;
  generate
    for (channel = 0; channel < CHANNELS; channel = channel + 1) begin : per_channel
      wire [7:0] now = samples[channel*8 +: 8];
      wire [6:0] kept = collected[channel*8+1 +: 7];
      wire       first_sample = now[until[2:0]];
      wire       second_sample = now[take_2_or_1 ? {1'b1, until[1:0] + 2'd1} : 3'd4];

      always @(posedge clk)
        if (taken != 4'd0)
          collected[channel*8 +: 8] <= taken[3] ? now :
                                       taken[2] ? {now[6], now[4], now[2], now[0], kept[6:3]} :
                                       taken[1] ? {second_sample, first_sample, kept[6:1]} : {first_sample, kept};
    end
  endgenerate

  always @(posedge order_clk)
    if (order_write) order[order_pair] <= order_channels;

  always @(posedge clk) begin
    take_8 <= spacing == 10'd1;
    take_4 <= spacing == 10'd2;
    take_2 <= spacing == 10'd4;
    take_2_or_1 <= spacing == 10'd5;
    one_lane <= lanes_log2 == 3'd0;
    last_pair <= ~(4'hF << (one_lane ? 3'd0 : lanes_log2 - 3'd1));

    collected_all <= enable && collected_total[3];
    if (collected_all) group <= collected;
    group_valid <= enable && collected_all;
    pair_channels <= order[next_pair];
    pair_index <= next_pair;
    pair <= one_lane ? {low_byte, pair[15:8]} : {high_byte, low_byte};
    pair_valid <= pair_due && (!one_lane || second_byte);
    if (group_valid) second_byte <= !second_byte;
    collected_count <= collected_total[2:0];
    if (!take_8 && !take_4 && !take_2) until <= until + (!first ? 10'h3F8 : second ? 10'd2 : spacing - 10'd8);

    if (!enable) begin
      until <= 10'd0;
      collected_count <= 3'd0;
      pair_index <= 4'd0;
      second_byte <= 1'b0;
      pair_valid <= 1'b0;
    end
  end

endmodule
