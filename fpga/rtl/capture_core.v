/*
 * SPDX-License-Identifier: MIT
 */

module capture_core (
    input  wire         clk,
    input  wire         enable,
    input  wire [3:0]   rate_code,
    input  wire [2:0]   lanes_log2,
    input  wire         packed,
    input  wire [63:0]  slot_channels,
    input  wire [127:0] samples,
    output reg  [31:0]  word = 32'd0,
    output reg          word_valid = 1'b0,
    output reg          rate_supported = 1'b0,
    output wire [127:0] step_bytes,
    output wire         step_valid
);

  reg  [9:0]   spacing = 10'd0;
  reg  [127:0] samples_q = 128'd0;
  reg  [9:0]   until = 10'd0;
  reg  [127:0] picked = 128'd0;
  reg  [3:0]   picked_count = 4'd0;
  reg  [255:0] collected = 256'd0;
  reg  [3:0]   collected_count = 4'd0;
  reg  [127:0] group = 128'd0;
  reg          group_valid = 1'b0;
  reg  [127:0] ordered = 128'd0;
  reg          ordered_valid = 1'b0;
  reg  [127:0] emit_bytes = 128'd0;
  reg  [2:0]   emit_words_left = 3'd0;
  reg  [23:0]  partial = 24'd0;
  reg  [1:0]   partial_bytes = 2'd0;

  wire [4:0]   lanes = 5'd1 << lanes_log2;
  wire [2:0]   words_per_group = lanes[4:2];
  wire [2:0]   bytes_after = {1'b0, partial_bytes} + lanes[2:0];
  wire [31:0]  lane_bytes = lanes == 5'd1 ? {24'd0, ordered[7:0]} : {16'd0, ordered[15:0]};
  wire [55:0]  partial_joined = {32'd0, partial} | ({24'd0, lane_bytes} << (partial_bytes * 8));
  wire         first_pick = until < 10'd8;
  wire         second_pick = spacing == 10'd5 && until <= 10'd2;
  wire [4:0]   collected_total = {1'b0, collected_count} + {1'b0, picked_count};

  assign step_bytes = ordered;
  assign step_valid = ordered_valid;

  reg  [7:0]   channel_samples;
  reg  [15:0]  joined;
  integer slot;
  integer channel;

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
    rate_supported <= spacing != 10'd0 && (packed || {7'd0, lanes} <= {spacing, 2'b00});

    samples_q <= samples;
    word_valid <= 1'b0;
    group_valid <= 1'b0;
    ordered_valid <= group_valid;

    for (slot = 0; slot < 16; slot = slot + 1) begin
      channel = slot_channels[slot*4 +: 4];
      ordered[slot*8 +: 8] <= group[channel*8 +: 8];
    end

    if (!enable || !rate_supported) begin
      until <= 10'd0;
      picked <= 128'd0;
      picked_count <= 4'd0;
      collected <= 256'd0;
      collected_count <= 4'd0;
      emit_words_left <= 3'd0;
      partial_bytes <= 2'd0;
      partial <= 24'd0;
      ordered_valid <= 1'b0;
    end else begin
      for (channel = 0; channel < 16; channel = channel + 1) begin
        channel_samples = samples_q[channel*8 +: 8];
        case (spacing)
          10'd1: picked[channel*8 +: 8] <= channel_samples;
          10'd2: picked[channel*8 +: 8] <= {4'd0, channel_samples[6], channel_samples[4], channel_samples[2],
                                            channel_samples[0]};
          10'd4: picked[channel*8 +: 8] <= {6'd0, channel_samples[4], channel_samples[0]};
          default: picked[channel*8 +: 8] <= {6'd0, second_pick && channel_samples[until[2:0] + 3'd5],
                                              first_pick && channel_samples[until[2:0]]};
        endcase
      end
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

      for (channel = 0; channel < 16; channel = channel + 1) begin
        joined = collected[channel*16 +: 16] | ({8'd0, picked[channel*8 +: 8]} << collected_count);
        if (collected_total >= 5'd8) begin
          group[channel*8 +: 8] <= joined[7:0];
          collected[channel*16 +: 16] <= {8'd0, joined[15:8]};
        end else begin
          collected[channel*16 +: 16] <= joined;
        end
      end
      if (collected_total >= 5'd8) begin
        group_valid <= 1'b1;
        collected_count <= collected_total[3:0] - 4'd8;
      end else begin
        collected_count <= collected_total[3:0];
      end

      if (ordered_valid) begin
        if (lanes >= 5'd4) begin
          word <= ordered[31:0];
          word_valid <= 1'b1;
          emit_bytes <= ordered >> 32;
          emit_words_left <= words_per_group - 3'd1;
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
