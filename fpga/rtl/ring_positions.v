/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ring_positions (
    input  wire         clk,
    input  wire         start,
    input  wire         running,
    input  wire         write_strobe,
    input  wire [15:0]  access_register,
    input  wire [15:0]  write_value,
    input  wire [7:0]   read_address,
    output reg  [15:0]  read_value = 16'd0,
    input  wire         block_sent,
    input  wire         link_idle,
    input  wire         overflow,
    output reg          rewind_pending = 1'b0,
    output reg          memory_fault = 1'b0,
    output reg          oldest_kept_toggle = 1'b0,
    output reg  [31:0]  oldest_kept_value = 32'd0,
    input  wire         oldest_kept_ack,
    output reg          rewind_toggle = 1'b0,
    output reg  [31:0]  rewind_request = 32'd0,
    input  wire         rewind_ack,
    input  wire [2:0]   rewind_block,
    input  wire         report_toggle,
    input  wire [135:0] report,
    output reg          report_ack = 1'b0,
    input  wire [3:0]   state_flags,
    input  wire [511:0] seen_lines,
    input  wire [15:0]  stray_words,
    input  wire [3:0]   phy_events,
    output reg          reread_toggle = 1'b0,
    output reg  [31:0]  reread_number = 32'd0,
    input  wire [15:0]  reread_result,
    output reg          restart_toggle = 1'b0,
    input  wire [7:0]   restarts,
    input  wire [31:0]  read_window,
    output reg          skip_enable = 1'b0,
    output reg  [2:0]   skip_target = 3'd0,
    input  wire [2:0]   fifo_read_block
);

  localparam [7:0] REG_REREAD_LOW = 8'hB4;
  localparam [7:0] REG_REREAD_HIGH = 8'hB5;
  localparam [7:0] REG_REREAD_RESULT = 8'hB6;
  localparam [7:0] REG_RESTART = 8'hB7;
  localparam [7:0] REG_WINDOW_FOUND = 8'hB8;
  localparam [7:0] REG_WINDOW_IN_USE = 8'hB9;
  localparam [7:0] REG_PHY_EVENTS = 8'hBA;
  localparam [7:0] REG_SEEN_INDEX = 8'hBC;
  localparam [7:0] REG_SEEN_WORD = 8'hBD;
  localparam [7:0] REG_STRAY_WORDS = 8'hBE;
  localparam [7:0] REG_STATE = 8'hC0;
  localparam [7:0] REG_WRITTEN_LOW = 8'hC1;
  localparam [7:0] REG_WRITTEN_HIGH = 8'hC2;
  localparam [7:0] REG_SENT_LOW = 8'hC3;
  localparam [7:0] REG_SENT_HIGH = 8'hC4;
  localparam [7:0] REG_OLDEST_KEPT_LOW = 8'hC5;
  localparam [7:0] REG_OLDEST_KEPT_HIGH = 8'hC6;
  localparam [7:0] REG_REWIND_LOW = 8'hC7;
  localparam [7:0] REG_REWIND_HIGH = 8'hC8;
  localparam [7:0] REG_FREEZE = 8'hC9;
  localparam [7:0] REG_HIGHEST_HELD_LOW = 8'hCA;
  localparam [7:0] REG_HIGHEST_HELD_HIGH = 8'hCB;
  localparam [7:0] REG_HIGHEST_UNFETCHED_LOW = 8'hCC;
  localparam [7:0] REG_HIGHEST_UNFETCHED_HIGH = 8'hCD;
  localparam [7:0] REG_CHECK_TICKS = 8'hCE;
  localparam [7:0] REG_CHECK_FAILURES = 8'hCF;
  localparam [7:0] REG_KEPT_BLOCKS = 8'hD1;
  localparam [7:0] REG_REWIND_SPACING = 8'hD2;
  localparam [7:0] REG_REWIND_DISTANCE = 8'hD3;
  localparam [7:0] REG_REWINDS = 8'hD4;
  localparam [7:0] REG_MEMORY_STATE = 8'hD5;
  localparam [7:0] REG_FIRST_FAILURE_LOW = 8'hD6;
  localparam [7:0] REG_FIRST_FAILURE_HIGH = 8'hD7;

  localparam [1:0] REWIND_IDLE = 2'd0;
  localparam [1:0] REWIND_WAIT_LINK = 2'd1;
  localparam [1:0] REWIND_WAIT_CORE = 2'd2;
  localparam [1:0] REWIND_SKIP = 2'd3;
  localparam [31:0] LFSR_TAPS = 32'h8020_0003;

  reg  [31:0]  sent = 32'd0;
  reg  [31:0]  oldest_kept = 32'd0;
  reg  [31:0]  accepted_target = 32'd0;
  reg  [15:0]  rewind_low = 16'd0;
  reg  [1:0]   rewind_phase = REWIND_IDLE;
  reg          rewind_again = 1'b0;
  reg          rewind_check = 1'b0;
  reg  [31:0]  rewind_candidate = 32'd0;
  reg  [31:0]  candidate_ahead = 32'd0;
  reg          rewind_refused = 1'b0;
  reg  [15:0]  kept_blocks = 16'd0;
  reg  [15:0]  rewind_spacing = 16'd0;
  reg  [15:0]  rewind_distance = 16'd0;
  reg  [15:0]  rewinds = 16'd0;
  reg  [4:0]   seen_index = 5'd0;
  reg  [31:0]  lfsr = 32'h1F2E_3D4C;
  reg          random_due = 1'b0;
  reg  [2:0]   oldest_kept_ack_sync = 3'b000;
  reg  [2:0]   rewind_ack_sync = 3'b000;
  reg  [2:0]   report_sync = 3'b000;
  reg  [3:0]   state_sync0 = 4'd0;
  reg  [3:0]   state_sync1 = 4'd0;
  reg  [135:0] report_value = 136'd0;
  reg  [31:0]  frozen_written = 32'd0;
  reg  [31:0]  frozen_sent = 32'd0;
  reg  [31:0]  frozen_oldest_kept = 32'd0;
  reg  [17:0]  frozen_highest_held = 18'd0;
  reg  [17:0]  frozen_highest_unfetched = 18'd0;
  reg  [15:0]  reread_low = 16'd0;
  reg  [15:0]  reread_result_sync0 = 16'd0;
  reg  [15:0]  reread_result_sync1 = 16'd0;
  reg  [7:0]   restarts_sync0 = 8'd0;
  reg  [7:0]   restarts_sync1 = 8'd0;

  wire         page_zero = access_register[15:8] == 8'd0;
  wire [7:0]   register_number = access_register[7:0];
  wire [31:0]  sent_ahead = sent - oldest_kept;
  wire         rewind_taken = candidate_ahead <= sent_ahead;
  wire         register_write = write_strobe && page_zero;
  wire         rewind_write = register_write && register_number == REG_REWIND_HIGH;
  wire [31:0]  random_offset = {16'd0, lfsr[31:16] & rewind_distance};
  wire [31:0]  random_target = random_offset <= sent_ahead ? sent - random_offset : oldest_kept;
  wire         random_rewind = random_due && running;
  wire         rewind_accept = (rewind_check && rewind_taken) || random_rewind;
  wire [31:0]  accept_target = random_rewind ? random_target : rewind_candidate;
  wire [31:0]  kept_distance = {16'd0, kept_blocks};
  wire         kept_step = running && !rewind_write && !rewind_check && !random_due && sent_ahead > kept_distance;
  wire         check_failed = state_sync1[1];
  wire         memory_ready = state_sync1[0];

  always @(posedge clk) begin
    lfsr <= lfsr[0] ? (lfsr >> 1) ^ LFSR_TAPS : lfsr >> 1;
    oldest_kept_ack_sync <= {oldest_kept_ack_sync[1:0], oldest_kept_ack};
    rewind_ack_sync <= {rewind_ack_sync[1:0], rewind_ack};
    report_sync <= {report_sync[1:0], report_toggle};
    state_sync0 <= state_flags;
    state_sync1 <= state_sync0;
    reread_result_sync0 <= reread_result;
    reread_result_sync1 <= reread_result_sync0;
    restarts_sync0 <= restarts;
    restarts_sync1 <= restarts_sync0;
    random_due <= 1'b0;
    rewind_check <= rewind_write && !start;
    rewind_candidate <= {write_value, rewind_low};
    candidate_ahead <= {write_value, rewind_low} - oldest_kept;

    if (report_sync[2] != report_ack) begin
      report_value <= report;
      report_ack <= report_sync[2];
    end

    if (block_sent) random_due <= rewind_spacing != 16'd0 && (lfsr[15:0] & rewind_spacing) == 16'd0;

    if (register_write) begin
      if (register_number == REG_REWIND_LOW) rewind_low <= write_value;
      if (register_number == REG_KEPT_BLOCKS) kept_blocks <= write_value;
      if (register_number == REG_REWIND_SPACING) rewind_spacing <= write_value;
      if (register_number == REG_REWIND_DISTANCE) rewind_distance <= write_value;
      if (register_number == REG_SEEN_INDEX) seen_index <= write_value[4:0];
      if (register_number == REG_REREAD_LOW) reread_low <= write_value;
      if (register_number == REG_REREAD_HIGH) begin
        reread_number <= {write_value, reread_low};
        reread_toggle <= !reread_toggle;
      end
      if (register_number == REG_RESTART) restart_toggle <= !restart_toggle;
      if (register_number == REG_FREEZE) begin
        frozen_written <= report_value[31:0];
        frozen_sent <= sent;
        frozen_oldest_kept <= oldest_kept;
        frozen_highest_held <= report_value[49:32];
        frozen_highest_unfetched <= report_value[67:50];
      end
    end

    if (start) begin
      sent <= 32'd0;
      oldest_kept <= 32'd0;
      accepted_target <= 32'd0;
      rewind_pending <= 1'b0;
      rewind_phase <= REWIND_IDLE;
      rewind_again <= 1'b0;
      rewind_refused <= 1'b0;
      rewinds <= 16'd0;
      skip_enable <= 1'b0;
      memory_fault <= check_failed;
    end else begin
      if (running && (state_sync1[3] || check_failed)) memory_fault <= 1'b1;
      if (rewind_accept) sent <= accept_target;
      else if (block_sent) sent <= sent + 32'd1;
      if (kept_step) oldest_kept <= sent - kept_distance;
      if (rewind_check) rewind_refused <= !rewind_taken;
      if (rewind_accept) begin
        accepted_target <= accept_target;
        rewind_pending <= 1'b1;
        if (rewind_phase != REWIND_IDLE) rewind_again <= 1'b1;
        if (rewind_phase == REWIND_IDLE) rewind_phase <= REWIND_WAIT_LINK;
      end

      if (oldest_kept_ack_sync[2] == oldest_kept_toggle && oldest_kept_value != oldest_kept) begin
        oldest_kept_value <= oldest_kept;
        oldest_kept_toggle <= !oldest_kept_toggle;
      end

      case (rewind_phase)
        REWIND_WAIT_LINK:
          if (link_idle && rewind_ack_sync[2] == rewind_toggle) begin
            rewind_request <= accepted_target;
            rewind_toggle <= !rewind_toggle;
            rewind_again <= rewind_accept;
            rewind_phase <= REWIND_WAIT_CORE;
          end
        REWIND_WAIT_CORE:
          if (rewind_ack_sync[2] == rewind_toggle) begin
            skip_target <= rewind_block;
            skip_enable <= 1'b1;
            rewind_phase <= REWIND_SKIP;
          end
        REWIND_SKIP:
          if (fifo_read_block == skip_target || !running) begin
            skip_enable <= 1'b0;
            if (rewind_again || rewind_accept) begin
              rewind_phase <= REWIND_WAIT_LINK;
            end else begin
              rewind_phase <= REWIND_IDLE;
              rewind_pending <= 1'b0;
              rewinds <= rewinds + 16'd1;
            end
          end
        default: ;
      endcase
    end

    case (read_address)
      REG_REREAD_LOW: read_value <= reread_number[15:0];
      REG_REREAD_HIGH: read_value <= reread_number[31:16];
      REG_REREAD_RESULT: read_value <= reread_result_sync1;
      REG_RESTART: read_value <= {8'd0, restarts_sync1};
      REG_SEEN_INDEX: read_value <= {11'd0, seen_index};
      REG_SEEN_WORD: read_value <= seen_lines[seen_index*16 +: 16];
      REG_STRAY_WORDS: read_value <= stray_words;
      REG_WINDOW_FOUND: read_value <= read_window[15:0];
      REG_WINDOW_IN_USE: read_value <= read_window[31:16];
      REG_PHY_EVENTS: read_value <= {12'd0, phy_events};
      REG_STATE: read_value <= {9'd0, rewind_refused, rewind_pending, memory_fault, overflow, state_sync1[2],
                                check_failed, memory_ready};
      REG_WRITTEN_LOW: read_value <= frozen_written[15:0];
      REG_WRITTEN_HIGH: read_value <= frozen_written[31:16];
      REG_SENT_LOW: read_value <= frozen_sent[15:0];
      REG_SENT_HIGH: read_value <= frozen_sent[31:16];
      REG_OLDEST_KEPT_LOW: read_value <= frozen_oldest_kept[15:0];
      REG_OLDEST_KEPT_HIGH: read_value <= frozen_oldest_kept[31:16];
      REG_REWIND_LOW: read_value <= accepted_target[15:0];
      REG_REWIND_HIGH: read_value <= accepted_target[31:16];
      REG_HIGHEST_HELD_LOW: read_value <= frozen_highest_held[15:0];
      REG_HIGHEST_HELD_HIGH: read_value <= {14'd0, frozen_highest_held[17:16]};
      REG_HIGHEST_UNFETCHED_LOW: read_value <= frozen_highest_unfetched[15:0];
      REG_HIGHEST_UNFETCHED_HIGH: read_value <= {14'd0, frozen_highest_unfetched[17:16]};
      REG_CHECK_TICKS: read_value <= report_value[83:68];
      REG_CHECK_FAILURES: read_value <= report_value[99:84];
      REG_KEPT_BLOCKS: read_value <= kept_blocks;
      REG_REWIND_SPACING: read_value <= rewind_spacing;
      REG_REWIND_DISTANCE: read_value <= rewind_distance;
      REG_REWINDS: read_value <= rewinds;
      REG_MEMORY_STATE: read_value <= report_value[135:120];
      REG_FIRST_FAILURE_LOW: read_value <= report_value[115:100];
      REG_FIRST_FAILURE_HIGH: read_value <= {12'd0, report_value[119:116]};
      default: read_value <= 16'd0;
    endcase
  end

endmodule
