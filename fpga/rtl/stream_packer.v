/*
 * SPDX-License-Identifier: MIT
 */

module stream_packer (
    input  wire         clk,
    input  wire         enable,
    input  wire [2:0]   lanes_log2,
    input  wire         short_form,
    input  wire         lag_mode,
    input  wire [127:0] step_bytes,
    input  wire         step_valid,
    input  wire         flush,
    output reg  [127:0] line = 128'd0,
    output reg          line_valid = 1'b0,
    output reg          overflow = 1'b0
);

  localparam [4:0]  HELD_WORDS = 5'd12;
  localparam [14:0] QUIET_LIMIT = 15'h7FFF;
  localparam integer LAGS = 16;
  localparam [8:0]  LAG_BLOCK_LAST = 9'd511;
  localparam [19:0] LAG_RECORD_MARK = 20'hE_FFFF;

  wire [4:0] lanes = 5'd1 << lanes_log2;

  reg  [127:0] previous = 128'd0;
  reg  [3:0]   history_at = 4'd0;
  reg  [63:0]  history_written /* synthesis syn_preserve = 1 */ = 64'd0;
  wire [127:0] history_at_current;
  wire [127:0] history_at_candidate;
  reg  [63:0]  lag_next;
  reg  [63:0]  candidate_next;
  reg  [127:0] reference_current = 128'd0;
  reg  [127:0] reference_candidate = 128'd0;
  reg  [63:0]  lag_current = 64'd0;
  reg  [63:0]  lag_candidate = {16{4'd1}};
  reg  [159:0] misses_current = 160'd0;
  reg  [159:0] misses_candidate = 160'd0;
  reg  [15:0]  lag_switch = 16'd0;
  reg  [15:0]  lag_winner = 16'd0;
  reg  [3:0]   lag_winner_lane = 4'd0;
  reg  [3:0]   lag_winner_code = 4'd0;
  reg  [3:0]   lag_turn = 4'd0;
  reg  [8:0]   lag_step = 9'd0;
  reg          lag_at_last = 1'b0;
  reg          lag_any = 1'b0;
  reg  [127:0] a_bytes = 128'd0;
  reg  [15:0]  a_mask = 16'd0;
  reg  [15:0]  a_flat = 16'd0;
  reg          a_valid = 1'b0;
  reg          a_lags_change = 1'b0;
  reg          b_lags_change = 1'b0;
  reg          s_lags_change = 1'b0;
  reg  [191:0] s_lag_tail = 192'd0;
  reg  [2:0]   s_record_count = 3'd0;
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
  reg  [191:0] c_words = 192'd0;
  reg  [2:0]   c_count = 3'd0;
  reg  [14:0]  quiet = 15'd0;
  reg  [383:0] held = 384'd0;
  reg  [3:0]   held_count = 4'd0;
  reg          flush_pending = 1'b0;
  reg          pad_pending = 1'b0;

  wire         covers_next = short_form && b_valid && s_open && b_follows && b_count == 5'd1 && !s_lags_change;
  wire [15:0]  quiet_field = short_form ? {quiet, 1'b0} : {1'b0, quiet};
  wire [14:0]  quiet_flushed = quiet + {14'd0, s_open};
  wire [31:0]  lag_word = {4'd0, lag_winner_lane, lag_winner_code, LAG_RECORD_MARK};

  reg  [7:0]   lane_byte;
  reg  [3:0]   lane_number;
  reg  [4:0]   running_count;
  reg  [127:0] compact;
  reg  [383:0] joined;
  reg  [4:0]   held_total;
  reg  [3:0]   lag_code;
  reg  [3:0]   candidate_code;
  reg  [3:0]   turn_lane;
  reg  [3:0]   picked_lane;
  reg  [159:0] record_words;
  reg  [2:0]   record_count_next;
  integer lane;
  integer code_lane;
  integer turn;
  integer slot;

  always @* begin
    for (code_lane = 0; code_lane < 16; code_lane = code_lane + 1) begin
      lag_code = lag_current[code_lane*4 +: 4];
      candidate_code = lag_candidate[code_lane*4 +: 4];
      if (lag_at_last) begin
        if (lag_winner[code_lane]) lag_code = candidate_code;
        if (lag_winner[code_lane] || !lag_switch[code_lane]) begin
          candidate_code = candidate_code + 4'd1;
          if (candidate_code == lag_code) candidate_code = candidate_code + 4'd1;
        end
      end
      lag_next[code_lane*4 +: 4] = lag_code;
      candidate_next[code_lane*4 +: 4] = candidate_code;
    end
  end

  always @* begin
    picked_lane = lag_turn;
    for (turn = 15; turn >= 0; turn = turn - 1) begin
      turn_lane = lag_turn + turn[3:0];
      if (lag_switch[turn_lane]) picked_lane = turn_lane;
    end
  end

  genvar ring;
  genvar address_bit;
  genvar data_bit;
  generate
    for (ring = 0; ring < 16; ring = ring + 1) begin : lane_history
      reg [7:0] for_current [0:LAGS-1];
      reg [7:0] for_candidate [0:LAGS-1];
      wire [3:0] hold_delayed_write_at;
      wire [7:0] hold_delayed_byte;
      for (address_bit = 0; address_bit < 4; address_bit = address_bit + 1) begin : write_address
        GTP_LUT1 #(.INIT(2'b10)) u_hold_delay (.Z(hold_delayed_write_at[address_bit]),
                                               .I0(history_written[ring*4 + address_bit]));
      end
      for (data_bit = 0; data_bit < 8; data_bit = data_bit + 1) begin : write_data
        GTP_LUT1 #(.INIT(2'b10)) u_hold_delay (.Z(hold_delayed_byte[data_bit]), .I0(a_bytes[ring*8 + data_bit]));
      end
      always @(posedge clk) begin
        for_current[hold_delayed_write_at] <= hold_delayed_byte;
        for_candidate[hold_delayed_write_at] <= hold_delayed_byte;
      end
      assign history_at_current[ring*8 +: 8] = for_current[history_at - lag_next[ring*4 +: 4]];
      assign history_at_candidate[ring*8 +: 8] = for_candidate[history_at - lag_candidate[ring*4 +: 4]];
    end
  endgenerate

  always @(posedge clk) begin
    line_valid <= 1'b0;
    if (!enable) begin
      previous <= 128'd0;
      reference_current <= 128'd0;
      reference_candidate <= 128'd0;
      lag_current <= 64'd0;
      lag_candidate <= {16{4'd1}};
      misses_current <= 160'd0;
      misses_candidate <= 160'd0;
      lag_switch <= 16'd0;
      lag_winner <= 16'd0;
      lag_turn <= 4'd0;
      lag_step <= 9'd0;
      lag_at_last <= 1'b0;
      lag_any <= 1'b0;
      a_lags_change <= 1'b0;
      history_at <= 4'd0;
      a_valid <= 1'b0;
      b_valid <= 1'b0;
      s_open <= 1'b0;
      c_count <= 3'd0;
      c_words <= 192'd0;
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
        lag_step <= lag_step + 9'd1;
        history_at <= history_at + 4'd1;
        history_written <= {16{history_at}};
        lag_at_last <= lag_step == LAG_BLOCK_LAST - 9'd1;
        a_lags_change <= lag_mode && lag_at_last && lag_winner != 16'd0;
        if (lag_step == LAG_BLOCK_LAST - 9'd2) begin
          lag_winner_lane <= picked_lane;
          lag_any <= lag_switch != 16'd0;
        end
        if (lag_step == LAG_BLOCK_LAST - 9'd1) lag_winner <= lag_any ? 16'd1 << lag_winner_lane : 16'd0;
        if (lag_at_last) begin
          lag_turn <= lag_turn + 4'd1;
          lag_winner_code <= lag_candidate[lag_winner_lane*4 +: 4];
        end
        for (lane = 0; lane < 16; lane = lane + 1) begin
          lane_byte = step_bytes[lane*8 +: 8];
          a_mask[lane] <= lane < lanes && lane_byte != reference_current[lane*8 +: 8];
          a_flat[lane] <= lane_byte == {8{previous[lane*8+7]}};
          if (lane < lanes) previous[lane*8 +: 8] <= lane_byte;
          if (lag_step == LAG_BLOCK_LAST - 9'd3)
            lag_switch[lane] <= lag_mode && lane < lanes &&
                                misses_candidate[lane*10 +: 10] < misses_current[lane*10 +: 10];
          if (lag_at_last) begin
            lag_current[lane*4 +: 4] <= lag_next[lane*4 +: 4];
            lag_candidate[lane*4 +: 4] <= candidate_next[lane*4 +: 4];
            misses_current[lane*10 +: 10] <= 10'd0;
            misses_candidate[lane*10 +: 10] <= 10'd0;
          end else begin
            misses_current[lane*10 +: 10] <= misses_current[lane*10 +: 10] +
                                             {9'd0, lane_byte != reference_current[lane*8 +: 8]};
            misses_candidate[lane*10 +: 10] <= misses_candidate[lane*10 +: 10] +
                                               {9'd0, lane_byte != reference_candidate[lane*8 +: 8]};
          end
          reference_current[lane*8 +: 8] <= lag_next[lane*4 +: 4] == 4'd0 ? lane_byte
                                            : lag_next[lane*4 +: 4] == 4'd1 ? a_bytes[lane*8 +: 8]
                                            : history_at_current[lane*8 +: 8];
          reference_candidate[lane*8 +: 8] <= lag_candidate[lane*4 +: 4] == 4'd0 ? lane_byte
                                              : lag_candidate[lane*4 +: 4] == 4'd1 ? a_bytes[lane*8 +: 8]
                                              : history_at_candidate[lane*8 +: 8];
        end
      end

      b_valid <= a_valid;
      if (a_valid) begin
        b_bytes <= a_bytes;
        b_mask <= a_mask;
        b_lags_change <= a_lags_change;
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
        s_lags_change <= b_lags_change;
        s_count <= b_count;
        if (short_form && b_count == 5'd1)
          record_count_next = 3'd1;
        else
          record_count_next = 3'd1 + {1'b0, b_count[4:2]} + {2'd0, b_count[1:0] != 2'd0};
        s_record_count <= record_count_next;
        s_lag_tail <= {160'd0, lag_word} << (record_count_next * 32);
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
      c_words <= 192'd0;
      if (b_valid || flush_pending) begin
        if (s_open && s_count != 5'd0) begin
          compact = 128'd0;
          for (slot = 0; slot < 16; slot = slot + 1)
            for (lane = 0; lane < 16; lane = lane + 1)
              compact[slot*8 +: 8] = compact[slot*8 +: 8] | (s_bytes[lane*8 +: 8] & {8{s_select[slot*16 + lane]}});
          if (short_form && s_count == 5'd1)
            record_words = {128'd0, compact[7:0], s_lane, 3'd0, quiet, covers_next, 1'b1};
          else
            record_words = {compact, s_mask, quiet_field};
          if (b_valid && s_lags_change) begin
            c_words <= {32'd0, record_words} | s_lag_tail;
            c_count <= s_record_count + 3'd1;
          end else begin
            c_words <= {32'd0, record_words};
            c_count <= s_record_count;
          end
          quiet <= 15'd0;
        end else if (b_valid && s_lags_change && s_open && quiet == QUIET_LIMIT) begin
          c_words <= {96'd0, lag_word, 16'd0, short_form ? 16'd2 : 16'd1, 16'd0, quiet_field};
          c_count <= 3'd3;
          quiet <= 15'd0;
        end else if (b_valid && s_lags_change && (s_open || quiet != 15'd0)) begin
          c_words <= {128'd0, lag_word, 16'd0, short_form ? {quiet_flushed, 1'b0} : {1'b0, quiet_flushed}};
          c_count <= 3'd2;
          quiet <= 15'd0;
        end else if (b_valid && s_lags_change) begin
          c_words <= {160'd0, lag_word};
          c_count <= 3'd1;
        end else if (s_open && quiet == QUIET_LIMIT) begin
          c_words <= {160'd0, 16'd0, quiet_field};
          c_count <= 3'd1;
          quiet <= 15'd1;
        end else if (b_valid) begin
          if (s_open) quiet <= quiet + 15'd1;
        end else if (s_open || quiet != 15'd0) begin
          c_words <= {160'd0, 16'd0, short_form ? {quiet_flushed, 1'b0} : {1'b0, quiet_flushed}};
          c_count <= 3'd1;
          quiet <= 15'd0;
        end
        if (!b_valid && !(s_open && s_count == 5'd0 && quiet == QUIET_LIMIT)) begin
          flush_pending <= 1'b0;
          pad_pending <= 1'b1;
        end
      end

      joined = held | ({192'd0, c_words} << (held_count * 32));
      held_total = {1'b0, held_count} + {2'd0, c_count};
      if (held_total > HELD_WORDS) begin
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
