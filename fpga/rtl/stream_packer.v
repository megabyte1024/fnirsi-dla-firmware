/*
 * SPDX-License-Identifier: MIT
 */

module stream_packer (
    input  wire         clk,
    input  wire         enable,
    input  wire [2:0]   lanes_log2,
    input  wire         short_form,
    input  wire [127:0] step_bytes,
    input  wire         step_valid,
    input  wire         flush,
    output reg  [127:0] line = 128'd0,
    output reg          line_valid = 1'b0,
    output reg          overflow = 1'b0
);

  localparam [3:0]  HELD_WORDS = 4'd12;
  localparam [14:0] QUIET_LIMIT = 15'h7FFF;

  wire [4:0] lanes = 5'd1 << lanes_log2;

  reg  [127:0] previous = 128'd0;
  reg  [127:0] a_bytes = 128'd0;
  reg  [15:0]  a_mask = 16'd0;
  reg  [15:0]  a_flat = 16'd0;
  reg          a_valid = 1'b0;
  reg  [127:0] b_bytes = 128'd0;
  reg  [15:0]  b_mask = 16'd0;
  reg  [63:0]  b_position = 64'd0;
  reg  [4:0]   b_count = 5'd0;
  reg          b_follows = 1'b0;
  reg          b_valid = 1'b0;
  reg  [127:0] s_bytes = 128'd0;
  reg  [15:0]  s_mask = 16'd0;
  reg  [255:0] s_select = 256'd0;
  reg  [4:0]   s_count = 5'd0;
  reg  [3:0]   s_lane = 4'd0;
  reg          s_open = 1'b0;
  reg  [159:0] c_words = 160'd0;
  reg  [2:0]   c_count = 3'd0;
  reg  [14:0]  quiet = 15'd0;
  reg  [383:0] held = 384'd0;
  reg  [3:0]   held_count = 4'd0;
  reg          flush_pending = 1'b0;
  reg          pad_pending = 1'b0;

  wire         covers_next = short_form && b_valid && s_open && b_follows && b_count == 5'd1;
  wire [15:0]  quiet_field = short_form ? {quiet, 1'b0} : {1'b0, quiet};
  wire [14:0]  quiet_flushed = quiet + {14'd0, s_open};

  reg  [7:0]   lane_byte;
  reg  [3:0]   lane_number;
  reg  [4:0]   running_count;
  reg  [127:0] compact;
  reg  [383:0] joined;
  reg  [4:0]   held_total;
  integer lane;
  integer slot;

  always @(posedge clk) begin
    line_valid <= 1'b0;
    if (!enable) begin
      previous <= 128'd0;
      a_valid <= 1'b0;
      b_valid <= 1'b0;
      s_open <= 1'b0;
      c_count <= 3'd0;
      c_words <= 160'd0;
      quiet <= 15'd0;
      held <= 384'd0;
      held_count <= 4'd0;
      overflow <= 1'b0;
      flush_pending <= 1'b0;
      pad_pending <= 1'b0;
    end else begin
      if (flush) flush_pending <= 1'b1;
      a_valid <= step_valid;
      if (step_valid) begin
        a_bytes <= step_bytes;
        for (lane = 0; lane < 16; lane = lane + 1) begin
          lane_byte = step_bytes[lane*8 +: 8];
          a_mask[lane] <= lane < lanes && lane_byte != previous[lane*8 +: 8];
          a_flat[lane] <= lane_byte == {8{previous[lane*8+7]}};
          if (lane < lanes) previous[lane*8 +: 8] <= lane_byte;
        end
      end

      b_valid <= a_valid;
      if (a_valid) begin
        b_bytes <= a_bytes;
        b_mask <= a_mask;
        b_follows <= a_mask == b_mask && (a_mask & a_flat) != 16'd0;
        running_count = 5'd0;
        for (lane = 0; lane < 16; lane = lane + 1) begin
          b_position[lane*4 +: 4] <= running_count[3:0];
          running_count = running_count + {4'd0, a_mask[lane]};
        end
        b_count <= running_count;
      end

      if (b_valid) begin
        s_bytes <= b_bytes;
        s_mask <= b_mask;
        s_count <= b_count;
        s_open <= !covers_next;
        lane_number = 4'd0;
        for (lane = 0; lane < 16; lane = lane + 1)
          lane_number = lane_number | ({4{b_mask[lane]}} & lane[3:0]);
        s_lane <= lane_number;
        for (slot = 0; slot < 16; slot = slot + 1)
          for (lane = 0; lane < 16; lane = lane + 1)
            s_select[slot*16 + lane] <= b_mask[lane] && b_position[lane*4 +: 4] == slot;
      end else if (flush_pending) begin
        s_open <= 1'b0;
      end

      c_count <= 3'd0;
      c_words <= 160'd0;
      if (b_valid || flush_pending) begin
        if (s_open && s_count != 5'd0) begin
          compact = 128'd0;
          for (slot = 0; slot < 16; slot = slot + 1)
            for (lane = 0; lane < 16; lane = lane + 1)
              compact[slot*8 +: 8] = compact[slot*8 +: 8] | (s_bytes[lane*8 +: 8] & {8{s_select[slot*16 + lane]}});
          if (short_form && s_count == 5'd1) begin
            c_words <= {128'd0, compact[7:0], s_lane, 3'd0, quiet, covers_next, 1'b1};
            c_count <= 3'd1;
          end else begin
            c_words <= {compact, s_mask, quiet_field};
            c_count <= 3'd1 + {1'b0, s_count[4:2]} + {2'd0, s_count[1:0] != 2'd0};
          end
          quiet <= 15'd0;
        end else if (s_open && quiet == QUIET_LIMIT) begin
          c_words <= {128'd0, 16'd0, quiet_field};
          c_count <= 3'd1;
          quiet <= 15'd1;
        end else if (b_valid) begin
          if (s_open) quiet <= quiet + 15'd1;
        end else if (s_open || quiet != 15'd0) begin
          c_words <= {128'd0, 16'd0, short_form ? {quiet_flushed, 1'b0} : {1'b0, quiet_flushed}};
          c_count <= 3'd1;
          quiet <= 15'd0;
        end
        if (!b_valid && !(s_open && s_count == 5'd0 && quiet == QUIET_LIMIT)) begin
          flush_pending <= 1'b0;
          pad_pending <= 1'b1;
        end
      end

      joined = held | ({224'd0, c_words} << (held_count * 32));
      held_total = {1'b0, held_count} + {2'd0, c_count};
      if (held_total > {1'b0, HELD_WORDS}) begin
        overflow <= 1'b1;
      end else if (pad_pending && c_count == 3'd0 && held_count != 4'd0 && held_count < 4'd4) begin
        line <= held[127:0];
        line_valid <= 1'b1;
        held <= 384'd0;
        held_count <= 4'd0;
        pad_pending <= 1'b0;
      end else if (pad_pending && c_count == 3'd0 && held_count == 4'd0) begin
        pad_pending <= 1'b0;
      end else if (held_total >= 5'd4) begin
        line <= joined[127:0];
        line_valid <= 1'b1;
        held <= joined >> 128;
        held_count <= held_total[3:0] - 4'd4;
      end else begin
        held <= joined;
        held_count <= held_total[3:0];
      end
    end
  end

endmodule
