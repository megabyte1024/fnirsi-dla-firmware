/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module memory_ring (
    input  wire          clk_ref,
    input  wire          ref_locked,
    output wire          clk_core,
    input  wire          run_request,
    input  wire [10:0]   queue_level,
    input  wire [127:0]  queue_head,
    output wire          queue_take,
    output wire          queue_reset,
    output wire          fifo_reset,
    output wire          fifo_line_write,
    output wire [9:0]    fifo_line_address,
    output wire [127:0]  fifo_line,
    output reg           fifo_commit = 1'b0,
    input  wire [2:0]    fifo_read_block,
    input  wire          oldest_kept_toggle,
    input  wire [31:0]   oldest_kept_value,
    output reg           oldest_kept_ack = 1'b0,
    input  wire          rewind_toggle,
    input  wire [31:0]   rewind_target,
    output reg           rewind_ack = 1'b0,
    output reg  [2:0]    rewind_block = 3'd0,
    input  wire          report_ack,
    output reg           report_toggle = 1'b0,
    output reg  [135:0]  report = 136'd0,
    output wire [4:0]    state_flags,
    output reg  [511:0]  seen_lines = 512'd0,
    output reg  [15:0]   stray_words = 16'd0,
    output reg  [3:0]    phy_events = 4'd0,
    input  wire          reread_toggle,
    input  wire [31:0]   reread_number,
    output wire [15:0]   reread_result,
    input  wire          restart_toggle,
    output reg  [7:0]    restarts = 8'd0,
    output wire [31:0]   read_window,
    output wire          ddr_reset_n,
    output wire          ddr_cke,
    output wire          ddr_ck_p,
    output wire          ddr_ck_n,
    output wire          ddr_cs_n,
    output wire          ddr_ras_n,
    output wire          ddr_cas_n,
    output wire          ddr_we_n,
    output wire          ddr_odt,
    output wire [2:0]    ddr_ba,
    output wire [15:0]   ddr_addr,
    output wire [1:0]    ddr_dm,
    inout  wire [15:0]   ddr_dq,
    inout  wire [1:0]    ddr_dqs_p,
    inout  wire [1:0]    ddr_dqs_n
);

  localparam [2:0]  CODE_REFRESH = 3'b001;
  localparam [2:0]  CODE_PRECHARGE = 3'b010;
  localparam [2:0]  CODE_ACTIVATE = 3'b011;
  localparam [2:0]  CODE_WRITE = 3'b100;
  localparam [2:0]  CODE_READ = 3'b101;
  localparam [2:0]  CODE_NOP = 3'b111;

  localparam [1:0]  PHASE_IDLE = 2'd0;
  localparam [1:0]  PHASE_WRITE = 2'd1;
  localparam [1:0]  PHASE_READ = 2'd2;
  localparam [1:0]  PHASE_REFRESH = 2'd3;

  localparam [7:0]  FIRST_COLUMN_PERIOD = 8'd2;
  localparam [7:0]  COLUMN_PERIODS = 8'd128;
  localparam [7:0]  WRITE_PRECHARGE_PERIOD = FIRST_COLUMN_PERIOD + COLUMN_PERIODS + 8'd3;
  localparam [7:0]  READ_PRECHARGE_PERIOD = FIRST_COLUMN_PERIOD + COLUMN_PERIODS;
  localparam [7:0]  PRECHARGE_TO_END = 8'd2;
  localparam [7:0]  REFRESH_PERIODS = 8'd28;
  localparam [11:0] REFRESH_INTERVAL_CYCLES = 12'd1560;
  localparam [3:0]  REFRESH_DEBT_LIMIT = 4'd8;
  localparam [7:0]  TURNAROUND_PERIODS = 8'd64;

  localparam [7:0]  DATA_LINES = 8'd254;
  localparam [7:0]  TRAILER_LINE = 8'd254;
  localparam [7:0]  CHECK_LINE = 8'd255;
  localparam [10:0] BLOCK_DATA_LINES = 11'd254;
  localparam [31:0] BLOCK_MAGIC = 32'h5AC4_B10C;
  localparam [31:0] CHECK_NUMBER_MARK = 32'h8000_0000;
  localparam [17:0] CHECK_LAG_BLOCKS = 18'd64;
  localparam [17:0] RING_SLOTS = 18'd131072;
  localparam [31:0] CRC_START = 32'hFFFF_FFFF;
  localparam [11:0] READ_TIMEOUT_CYCLES = 12'd4095;

  localparam [3:0]  START_WAIT_PHY = 4'd0;
  localparam [3:0]  START_SETTLE = 4'd1;
  localparam [3:0]  START_EYE = 4'd2;
  localparam [3:0]  START_LIST = 4'd3;
  localparam [3:0]  START_TRAIN_LOW = 4'd4;
  localparam [3:0]  START_TRAIN_HIGH = 4'd5;
  localparam [3:0]  START_CHECK = 4'd6;
  localparam [3:0]  START_READY = 4'd7;
  localparam [3:0]  START_FAILED = 4'd8;
  localparam [3:0]  START_RESTART = 4'd9;
  localparam [3:0]  START_SEARCH = 4'd10;

  localparam [2:0]  EYE_LOAD = 3'd0;
  localparam [2:0]  EYE_HOLD = 3'd1;
  localparam [2:0]  EYE_LANE0 = 3'd2;
  localparam [2:0]  EYE_LANE1 = 3'd3;
  localparam [2:0]  EYE_IDLE = 3'd7;
  localparam [7:0]  EYE_LANE0_STEPS = 8'd2;
  localparam [7:0]  EYE_LANE1_STEPS = 8'd4;

  localparam [1:0]  CS_POSITION = 2'd1;
  localparam [2:0]  ADDR_DELAY = 3'd1;
  localparam [5:0]  WRITE_DELAY = 6'd19;
  localparam [1:0]  DQ_SKEW = 2'd0;
  localparam [1:0]  DQS_SKEW = 2'd1;
  localparam [3:0]  GATE_LENGTH = 4'd4;
  localparam [23:0] WRITE_LEVEL_STEPS = {8'd28, 8'd0, 8'd28};
  localparam [1:0]  VALID_SHIFT = 2'd1;

  function [63:0] init_entry(input [6:0] index);
    case (index)
      7'd0: init_entry = 64'h00004E2020380000;
      7'd1: init_entry = 64'h0000C35021380000;
      7'd2: init_entry = 64'h0000002821B80000;
      7'd3: init_entry = 64'h0000000421C20000;
      7'd4: init_entry = 64'h0000000421C30000;
      7'd5: init_entry = 64'h0000000421C10004;
      7'd6: init_entry = 64'h0000001421C01520;
      7'd7: init_entry = 64'h000000C821F00400;
      default: init_entry = 64'h8000000A21B80000;
    endcase
  endfunction

  function [63:0] xorshift(input [63:0] value);
    reg [63:0] step;
    begin
      step = value ^ (value << 13);
      step = step ^ (step >> 7);
      xorshift = step ^ (step << 17);
    end
  endfunction

  wire        core_ready;
  wire [5:0]  phy_status;
  reg  [3:0]  phy_watched_sync0 = 4'd0;
  reg  [3:0]  phy_watched_sync1 = 4'd0;
  wire        issue_take;

  reg  [2:0]  run_sync = 3'b000;
  reg  [3:0]  start_state = START_WAIT_PHY;
  reg  [16:0] start_timer = 17'd0;
  reg         training_reset_n = 1'b1;
  reg         list_start = 1'b0;
  reg         list_toggle_at_start = 1'b0;
  reg         eye_go = 1'b0;
  reg         eye_done = 1'b0;
  reg  [2:0]  eye_stage = EYE_IDLE;
  reg  [16:0] eye_timer = 17'd0;
  reg  [1:0]  load_n = 2'b11;
  reg  [7:0]  move_remaining = 8'd0;
  reg  [3:0]  move_counter = 4'd0;
  reg  [1:0]  move_lanes = 2'b00;
  reg  [1:0]  r_move = 2'b00;

  wire        list_done_toggle;
  wire [6:0]  list_entry_index;
  reg  [63:0] list_entry_raw = 64'd0;
  reg  [63:0] list_entry = 64'd0;
  wire        list_issue;
  wire [2:0]  list_code;
  wire [2:0]  list_ba;
  wire [15:0] list_addr;
  wire        list_odt;
  wire        list_write;
  wire        list_dqs_only;
  wire        list_slow;
  wire [127:0] list_data;
  wire        list_cke;
  wire        list_reset_n;

  reg         engine_active = 1'b0;
  reg         check_mode = 1'b0;
  reg         searching = 1'b0;
  reg         search_start = 1'b0;
  reg         search_write_done = 1'b0;
  reg         search_read_done = 1'b0;
  reg         search_read_right = 1'b0;
  reg         search_stray = 1'b0;
  wire        search_write_request;
  wire        search_read_request;
  wire        search_training_reset_n;
  wire        search_clear;
  wire        search_done;
  wire [5:0]  window_position;
  wire [5:0]  window_first;
  wire [4:0]  window_count;
  reg         ready = 1'b0;
  reg         check_failed = 1'b0;
  reg         ring_run = 1'b0;
  reg         memory_fault = 1'b0;
  reg  [1:0]  phase = PHASE_IDLE;
  reg  [7:0]  period = 8'd0;
  reg         half = 1'b0;
  reg  [16:0] batch_slot = 17'd0;
  reg  [31:0] written = 32'd0;
  reg  [31:0] fetched = 32'd0;
  reg  [31:0] oldest_kept = 32'd0;
  reg  [31:0] write_number = 32'd0;
  reg  [2:0]  committed = 3'd0;
  reg  [11:0] refresh_timer = 12'd0;
  reg  [3:0]  refresh_debt = 4'd0;
  reg         fresh = 1'b0;
  reg         batch_end_q = 1'b0;
  reg         refresh_end_q = 1'b0;
  reg         store_allowed = 1'b0;
  reg         check_lag_allowed = 1'b0;
  reg         decide_refresh = 1'b0;
  reg         decide_write = 1'b0;
  reg         decide_read = 1'b0;
  reg         block_end_take = 1'b0;
  reg  [31:0] held = 32'd0;
  reg  [31:0] unfetched = 32'd0;
  reg         held_small = 1'b0;
  reg         unfetched_small = 1'b0;
  reg  [17:0] held_low = 18'd0;
  reg  [17:0] unfetched_low = 18'd0;
  reg  [2:0]  ring_run_age = 3'd0;
  reg  [17:0] highest_held = 18'd0;
  reg  [17:0] highest_unfetched = 18'd0;
  reg         last_batch_write = 1'b0;
  reg  [7:0]  turnaround_wait = 8'd0;
  reg  [31:0] check_cycles = 32'd0;
  reg  [15:0] check_failures = 16'd0;
  reg  [19:0] first_failure = 20'd0;
  reg         failure_seen = 1'b0;
  reg  [2:0]  oldest_kept_sync = 3'b000;
  reg  [2:0]  rewind_sync = 3'b000;
  reg  [2:0]  report_sync = 3'b000;
  reg         align_clear = 1'b1;
  reg  [2:0]  restart_sync = 3'b000;
  reg         restart_ack = 1'b0;
  reg         phy_restart = 1'b0;
  reg  [2:0]  reread_sync = 3'b000;
  reg         reread_ack = 1'b0;
  reg         reread_mode = 1'b0;
  reg  [31:0] reread_target = 32'd0;
  reg         decide_reread = 1'b0;
  reg  [6:0]  reread_verdict = 7'd0;
  reg  [7:0]  reread_count = 8'd0;

  reg         ev_issue = 1'b0;
  reg  [2:0]  ev_code = CODE_NOP;
  reg  [2:0]  ev_ba = 3'd0;
  reg  [15:0] ev_addr = 16'd0;
  reg         ev_odt = 1'b0;
  reg         ev_write = 1'b0;
  reg         ev_data_line = 1'b0;
  reg         ev_trailer_line = 1'b0;
  reg         ev_check_line = 1'b0;

  reg  [127:0] head_line = 128'd0;
  reg  [63:0]  generator_low = 64'd1;
  reg  [63:0]  generator_high = 64'd1;
  reg  [127:0] source_line_q = 128'd0;
  reg  [127:0] write_parts = 128'd0;
  reg  [31:0]  write_term = 32'd0;
  reg  [2:0]   write_crc_step = 3'b000;
  reg  [31:0]  write_crc = CRC_START;

  reg          reader_busy = 1'b0;
  reg  [31:0]  read_number = 32'd0;
  reg  [16:0]  read_slot = 17'd0;
  reg  [1:0]   read_fifo_slot = 2'd0;
  reg  [8:0]   read_word = 9'd0;
  reg          read_words_done = 1'b0;
  reg  [63:0]  read_low = 64'd0;
  reg  [11:0]  read_timer = 12'd0;
  reg          read_timed_out = 1'b0;
  reg          rx_valid = 1'b0;
  reg  [7:0]   rx_index = 8'd0;
  reg          rx_first_line = 1'b1;
  reg          rx_second_line = 1'b0;
  reg          rx_trailer_line = 1'b0;
  reg          rx_check_line = 1'b0;
  reg  [127:0] rx_line = 128'd0;
  reg  [127:0] read_parts = 128'd0;
  reg          read_part_valid = 1'b0;
  reg  [31:0]  read_term = 32'd0;
  reg          read_crc_step = 1'b0;
  reg  [31:0]  read_crc = CRC_START;
  reg  [3:0]   trailer_parts = 4'd0;
  reg          trailer_due = 1'b0;
  reg          trailer_ok = 1'b0;
  reg  [3:0]   check_parts = 4'd0;
  reg          check_parts_ok = 1'b0;
  reg          verdict_step = 1'b0;
  reg          read_starts = 1'b0;
  reg          check_finished = 1'b0;
  reg          check_due = 1'b0;
  reg          transfer_broken = 1'b0;
  reg          seen_frozen = 1'b0;

  wire        word_valid;
  wire [63:0] word;
  wire [1:0]  align_overflow;

  wire [1:0]  cmd_cs_n;
  wire [1:0]  cmd_ras_n;
  wire [1:0]  cmd_cas_n;
  wire [1:0]  cmd_we_n;
  wire [1:0]  cmd_odt;
  wire [2:0]  cmd_ba;
  wire [15:0] cmd_addr;
  wire [63:0] dq_out;
  wire [7:0]  dm_out;
  wire [3:0]  dq_oe;
  wire [7:0]  dqs_out;
  wire [3:0]  dqs_oe;
  wire [3:0]  gate;
  wire [127:0] dq_in;
  wire [1:0]  read_valid;

  wire        take = issue_take && fresh && engine_active;
  wire        in_batch = phase == PHASE_WRITE || phase == PHASE_READ;
  wire        writing = phase == PHASE_WRITE;
  wire [7:0]  precharge_period = writing ? WRITE_PRECHARGE_PERIOD : READ_PRECHARGE_PERIOD;
  wire        column_period = period >= FIRST_COLUMN_PERIOD && period < FIRST_COLUMN_PERIOD + COLUMN_PERIODS;
  wire [6:0]  column = period[6:0] - FIRST_COLUMN_PERIOD[6:0];
  wire [7:0]  batch_line = {half, column};
  wire        issue_activate = in_batch && period == 8'd0;
  wire        issue_column = in_batch && column_period;
  wire        issue_precharge = in_batch && period == precharge_period;
  wire        issue_refresh = phase == PHASE_REFRESH && period == 8'd0;
  wire [17:0] batch_index = {batch_slot, half};
  wire        refresh_due = engine_active && refresh_timer == REFRESH_INTERVAL_CYCLES - 12'd1 &&
                            refresh_debt != REFRESH_DEBT_LIMIT;
  wire        restart_go = restart_sync[2] != restart_ack && !ring_run && (ready || check_failed) &&
                           phase == PHASE_IDLE && !reader_busy;
  wire        idle_decision = take && phase == PHASE_IDLE && !block_end_take && !restart_go;
  wire        refresh_start = idle_decision && decide_refresh;
  wire        fifo_free = committed - fifo_read_block < 3'd4;
  wire        rewind_outstanding = rewind_sync[2] != rewind_ack;
  wire        turnaround_done = turnaround_wait == 8'd0;
  wire        blocks_unfetched = fetched[17:0] != written[17:0];
  wire        want_write = (searching ? search_write_request && !search_write_done :
                            check_mode ? !written[17] && check_lag_allowed :
                            ring_run && queue_level >= BLOCK_DATA_LINES && store_allowed) &&
                           !reader_busy && (last_batch_write || turnaround_done);
  wire        want_read = (check_mode ? blocks_unfetched && !reader_busy && !searching :
                           ring_run && blocks_unfetched && !reader_busy && fifo_free && !rewind_outstanding &&
                           !memory_fault) && (!last_batch_write || turnaround_done);
  wire [31:0] number_to_write = check_mode ? CHECK_NUMBER_MARK | written : written;
  wire [31:0] number_to_read = check_mode ? CHECK_NUMBER_MARK | fetched : fetched;
  wire        data_line_take = take && ev_data_line;
  wire [127:0] source_line = check_mode ? {generator_high, generator_low} : head_line;
  wire [127:0] trailer_line = {32'd0, BLOCK_MAGIC, ~write_number, write_number};
  wire [127:0] check_line = {write_crc, 32'd0, ~write_number, write_number};
  wire [127:0] event_data = ev_trailer_line ? trailer_line : ev_check_line ? check_line : source_line;
  wire [127:0] write_part_terms;
  wire [31:0] write_state_term;
  wire [127:0] read_part_terms;
  wire [31:0] read_state_term;
  wire        verdict_due = verdict_step && reader_busy;
  wire        verdict_ok = trailer_ok && check_parts_ok && !transfer_broken;
  wire        stray_word = word_valid && (!reader_busy || read_words_done);
  wire        ring_may_start = !ring_run && run_sync[2] && ready && phase == PHASE_IDLE && !reader_busy &&
                              restart_sync[2] == restart_ack && reread_sync[2] == reread_ack && !decide_reread;

  assign queue_take = data_line_take && !check_mode;
  assign queue_reset = !ring_run;
  assign fifo_reset = !ring_run;
  assign state_flags = {ring_run, memory_fault, !ready && !check_failed, check_failed, ready};
  assign reread_result = {reread_count, 1'b0, reread_verdict};
  assign read_window = {10'd0, window_position, 3'd0, window_count, 2'd0, window_first};

  read_window_search u_search (
      .clk(clk_core),
      .start(search_start),
      .memory_idle(phase == PHASE_IDLE && !reader_busy),
      .write_done(search_write_done),
      .read_done(search_read_done),
      .read_right(search_read_right),
      .write_request(search_write_request),
      .read_request(search_read_request),
      .training_reset_n(search_training_reset_n),
      .clear(search_clear),
      .done(search_done),
      .position(window_position),
      .first(window_first),
      .count(window_count)
  );

  genvar part;
  generate
    for (part = 0; part < 4; part = part + 1) begin : crc_part
      crc_terms u_write_part (
          .line(source_line_q & (128'hFFFF_FFFF << (part * 32))),
          .state(32'd0),
          .data_term(write_part_terms[part*32 +: 32]),
          .state_term()
      );

      crc_terms u_read_part (
          .line(rx_line & (128'hFFFF_FFFF << (part * 32))),
          .state(32'd0),
          .data_term(read_part_terms[part*32 +: 32]),
          .state_term()
      );
    end
  endgenerate

  crc_terms u_write_state (
      .line(128'd0),
      .state(write_crc),
      .data_term(),
      .state_term(write_state_term)
  );

  crc_terms u_read_state (
      .line(128'd0),
      .state(read_crc),
      .data_term(),
      .state_term(read_state_term)
  );

  always @(posedge clk_core) begin
    run_sync <= {run_sync[1:0], run_request};
    list_entry_raw <= init_entry(list_entry_index);
    list_entry <= list_entry_raw;
  end

  always @(posedge clk_core) begin
    eye_done <= 1'b0;
    if (move_remaining != 8'd0) begin
      move_counter <= move_counter + 4'd1;
      if (move_counter == 4'd15) move_remaining <= move_remaining - 8'd1;
    end
    r_move <= (move_remaining != 8'd0 && !move_counter[3]) ? move_lanes : 2'b00;
    if (eye_stage != EYE_IDLE) eye_timer <= eye_timer + 17'd1;
    if (eye_go) begin
      eye_stage <= EYE_LOAD;
      eye_timer <= 17'd0;
      load_n <= 2'b11;
    end else if (eye_stage != EYE_IDLE && eye_timer[16]) begin
      eye_timer <= 17'd0;
      case (eye_stage)
        EYE_LOAD: begin
          load_n <= 2'b00;
          eye_stage <= EYE_HOLD;
        end
        EYE_HOLD: begin
          move_remaining <= EYE_LANE0_STEPS;
          move_counter <= 4'd0;
          move_lanes <= 2'b01;
          eye_stage <= EYE_LANE0;
        end
        EYE_LANE0: begin
          move_remaining <= EYE_LANE1_STEPS;
          move_counter <= 4'd0;
          move_lanes <= 2'b10;
          eye_stage <= EYE_LANE1;
        end
        default: begin
          eye_stage <= EYE_IDLE;
          eye_done <= 1'b1;
        end
      endcase
    end
  end

  always @(posedge clk_core) begin
    eye_go <= 1'b0;
    list_start <= 1'b0;
    if (restart_go) start_state <= START_RESTART;
    else case (start_state)
      START_RESTART:
        if (!core_ready) start_state <= START_WAIT_PHY;
      START_WAIT_PHY:
        if (core_ready) begin
          start_timer <= 17'd0;
          start_state <= START_SETTLE;
        end
      START_SETTLE: begin
        start_timer <= start_timer + 17'd1;
        if (start_timer[16]) begin
          eye_go <= 1'b1;
          start_state <= START_EYE;
        end
      end
      START_EYE:
        if (eye_done) begin
          list_start <= 1'b1;
          list_toggle_at_start <= list_done_toggle;
          start_state <= START_LIST;
        end
      START_LIST:
        if (!list_start && list_done_toggle != list_toggle_at_start) begin
          training_reset_n <= 1'b0;
          eye_go <= 1'b1;
          start_state <= START_TRAIN_LOW;
        end
      START_TRAIN_LOW:
        if (eye_done) begin
          training_reset_n <= 1'b1;
          eye_go <= 1'b1;
          start_state <= START_TRAIN_HIGH;
        end
      START_TRAIN_HIGH:
        if (eye_done) start_state <= START_SEARCH;
      START_SEARCH: begin
        training_reset_n <= search_training_reset_n;
        if (search_done) start_state <= START_CHECK;
      end
      START_CHECK:
        if (ready) start_state <= START_READY;
        else if (check_failed) start_state <= START_FAILED;
      default: ;
    endcase
  end

  always @(posedge clk_core) begin
    ev_issue <= issue_activate || issue_column || issue_precharge || issue_refresh;
    ev_code <= issue_activate ? CODE_ACTIVATE :
               issue_column ? (writing ? CODE_WRITE : CODE_READ) :
               issue_precharge ? CODE_PRECHARGE :
               issue_refresh ? CODE_REFRESH : CODE_NOP;
    ev_ba <= batch_index[2:0];
    ev_addr <= issue_activate ? {1'b0, batch_index[17:3]} : issue_column ? {3'b000, 1'b1, 2'b00, column, 3'b000} : 16'd0;
    ev_odt <= writing;
    ev_write <= issue_column && writing;
    ev_data_line <= issue_column && writing && batch_line < DATA_LINES;
    ev_trailer_line <= batch_line == TRAILER_LINE;
    ev_check_line <= batch_line == CHECK_LINE;
    batch_end_q <= in_batch && period == precharge_period + PRECHARGE_TO_END - 8'd1;
    refresh_end_q <= period == REFRESH_PERIODS - 8'd1;
    fresh <= !take;
    head_line <= queue_head;
    source_line_q <= source_line;
    write_parts <= write_part_terms;
    write_term <= write_parts[31:0] ^ write_parts[63:32] ^ write_parts[95:64] ^ write_parts[127:96];
    write_crc_step <= {write_crc_step[1:0], data_line_take};
    held <= written - oldest_kept;
    unfetched <= written - fetched;
    held_small <= held[31:18] == 14'd0;
    unfetched_small <= unfetched[31:18] == 14'd0;
    held_low <= held[17:0];
    unfetched_low <= unfetched[17:0];
    ring_run_age <= {ring_run_age[1:0], ring_run};
    store_allowed <= written[17:0] - oldest_kept[17:0] < RING_SLOTS;
    check_lag_allowed <= written[17:0] - fetched[17:0] < CHECK_LAG_BLOCKS;
    decide_refresh <= refresh_debt != 4'd0;
    decide_write <= want_write;
    decide_read <= want_read;
    reread_target <= searching ? write_number : reread_number;
    decide_reread <= searching ? search_read_request && !search_read_done && !reader_busy &&
                                 (!last_batch_write || turnaround_done) :
                     reread_sync[2] != reread_ack && !ring_run && !check_mode && (ready || check_failed) &&
                     !reader_busy;
  end

  always @(posedge clk_core) begin
    oldest_kept_sync <= {oldest_kept_sync[1:0], oldest_kept_toggle};
    rewind_sync <= {rewind_sync[1:0], rewind_toggle};
    report_sync <= {report_sync[1:0], report_ack};
    restart_sync <= {restart_sync[1:0], restart_toggle};
    reread_sync <= {reread_sync[1:0], reread_toggle};
    align_clear <= !engine_active || searching && search_clear;
    search_start <= 1'b0;
    search_write_done <= 1'b0;
    search_read_done <= 1'b0;
    fifo_commit <= 1'b0;
    rx_valid <= 1'b0;
    read_part_valid <= rx_valid && rx_index < DATA_LINES;
    read_term <= read_parts[31:0] ^ read_parts[63:32] ^ read_parts[95:64] ^ read_parts[127:96];
    read_crc_step <= read_part_valid;
    read_starts <= rx_valid && rx_first_line;
    verdict_step <= check_due;
    check_parts_ok <= &check_parts;
    check_finished <= check_mode && !searching && !check_finished && written[17] && fetched[17] &&
                      phase == PHASE_IDLE && !reader_busy;
    read_timed_out <= reader_busy && !check_due && !verdict_step && read_timer == READ_TIMEOUT_CYCLES - 12'd1;
    trailer_due <= 1'b0;
    check_due <= 1'b0;

    if (engine_active)
      refresh_timer <= refresh_timer == REFRESH_INTERVAL_CYCLES - 12'd1 ? 12'd0 : refresh_timer + 12'd1;
    refresh_debt <= refresh_debt + {3'd0, refresh_due} - {3'd0, refresh_start};

    if (start_state == START_TRAIN_HIGH && eye_done) begin
      engine_active <= 1'b1;
      check_mode <= 1'b1;
      searching <= 1'b1;
      search_start <= 1'b1;
      written <= 32'd0;
      fetched <= 32'd0;
    end
    if (searching && search_done) begin
      searching <= 1'b0;
      written <= 32'd0;
      fetched <= 32'd0;
      stray_words <= 16'd0;
    end
    if (check_mode && !searching) check_cycles <= check_cycles + 32'd1;

    if (take && !turnaround_done) turnaround_wait <= turnaround_wait - 8'd1;
    if (take) block_end_take <= in_batch && batch_end_q && half;
    if (take) begin
      if (in_batch && batch_end_q) begin
        period <= 8'd0;
        if (!half) begin
          half <= 1'b1;
        end else begin
          half <= 1'b0;
          phase <= PHASE_IDLE;
          last_batch_write <= writing;
          turnaround_wait <= TURNAROUND_PERIODS;
          search_write_done <= searching && writing;
          if (writing) written <= written + 32'd1;
          else fetched <= fetched + 32'd1;
        end
      end else if (phase == PHASE_REFRESH) begin
        if (refresh_end_q) begin
          period <= 8'd0;
          phase <= PHASE_IDLE;
        end else begin
          period <= period + 8'd1;
        end
      end else if (idle_decision) begin
        period <= 8'd0;
        half <= 1'b0;
        if (decide_refresh) begin
          phase <= PHASE_REFRESH;
        end else if (decide_write) begin
          phase <= PHASE_WRITE;
          batch_slot <= written[16:0];
          write_number <= number_to_write;
          write_crc <= CRC_START;
        end else if (decide_read && !rewind_outstanding) begin
          phase <= PHASE_READ;
          batch_slot <= fetched[16:0];
          reader_busy <= 1'b1;
          read_number <= number_to_read;
          read_slot <= fetched[16:0];
          read_fifo_slot <= committed[1:0];
          read_word <= 9'd0;
          read_words_done <= 1'b0;
          read_timer <= 12'd0;
          trailer_ok <= 1'b0;
          transfer_broken <= 1'b0;
        end else if (decide_reread) begin
          phase <= PHASE_READ;
          batch_slot <= reread_target[16:0];
          reader_busy <= 1'b1;
          reread_mode <= 1'b1;
          if (!searching) reread_ack <= reread_sync[2];
          read_number <= reread_target;
          read_slot <= reread_target[16:0];
          read_fifo_slot <= committed[1:0];
          read_word <= 9'd0;
          read_words_done <= 1'b0;
          read_timer <= 12'd0;
          trailer_ok <= 1'b0;
          transfer_broken <= 1'b0;
        end
      end else if (in_batch) begin
        period <= period + 8'd1;
      end
    end

    if (phase == PHASE_IDLE) begin
      generator_low <= {number_to_write, 32'h5A5B_C3C5};
      generator_high <= {~number_to_write, 32'hA5A4_3C3A};
    end else if (data_line_take && check_mode) begin
      generator_low <= xorshift(generator_low);
      generator_high <= xorshift(generator_high);
    end
    if (write_crc_step[2]) write_crc <= write_state_term ^ write_term;

    if (reader_busy && !check_due && !verdict_step) read_timer <= read_timer + 12'd1;
    if (word_valid && reader_busy && !read_words_done) begin
      if (!read_word[0]) begin
        read_low <= word;
      end else begin
        rx_line <= {word, read_low};
        rx_valid <= 1'b1;
        rx_index <= read_word[8:1];
        rx_first_line <= read_word[8:1] == 8'd0;
        rx_second_line <= read_word[8:1] == 8'd1;
        rx_trailer_line <= read_word[8:1] == TRAILER_LINE;
        rx_check_line <= read_word[8:1] == CHECK_LINE;
      end
      read_word <= read_word + 9'd1;
      if (read_word == 9'd511) read_words_done <= 1'b1;
    end
    if (stray_word || align_overflow != 2'b00) transfer_broken <= 1'b1;
    if (search_clear) search_stray <= 1'b0;
    else if (stray_word) search_stray <= 1'b1;
    if (stray_word && stray_words != 16'hFFFF) stray_words <= stray_words + 16'd1;
    phy_watched_sync0 <= {phy_status[5], phy_status[2:0]};
    phy_watched_sync1 <= phy_watched_sync0;
    if (engine_active) begin
      if (!phy_watched_sync1[0]) phy_events[0] <= 1'b1;
      if (!phy_watched_sync1[1]) phy_events[1] <= 1'b1;
      if (!phy_watched_sync1[2]) phy_events[2] <= 1'b1;
      if (!phy_watched_sync1[3]) phy_events[3] <= 1'b1;
    end

    if (rx_valid) begin
      read_parts <= read_part_terms;
      if (!seen_frozen || reread_mode) begin
        if (rx_first_line) seen_lines[127:0] <= rx_line;
        if (rx_second_line) seen_lines[255:128] <= rx_line;
        if (rx_trailer_line) seen_lines[383:256] <= rx_line;
        if (rx_check_line) seen_lines[511:384] <= rx_line;
      end
      trailer_due <= rx_trailer_line;
      check_due <= rx_check_line;
      trailer_parts <= {rx_line[127:96] == 32'd0, rx_line[95:64] == BLOCK_MAGIC, rx_line[63:32] == ~read_number,
                        rx_line[31:0] == read_number};
      check_parts <= {rx_line[127:96] == read_crc, rx_line[95:64] == 32'd0, rx_line[63:32] == ~read_number,
                      rx_line[31:0] == read_number};
    end
    if (read_starts) read_crc <= CRC_START;
    else if (read_crc_step) read_crc <= read_state_term ^ read_term;
    if (trailer_due) trailer_ok <= &trailer_parts;

    if (verdict_due || read_timed_out) begin
      reader_busy <= 1'b0;
      if (reread_mode) begin
        reread_mode <= 1'b0;
        search_read_done <= searching;
        search_read_right <= verdict_due && verdict_ok && !search_stray;
        if (!searching) begin
          reread_verdict <= {!verdict_due, transfer_broken, trailer_ok, check_parts};
          reread_count <= reread_count + 8'd1;
        end
      end else if (verdict_due && verdict_ok) begin
        if (!check_mode) begin
          fifo_commit <= 1'b1;
          committed <= committed + 3'd1;
        end
      end else begin
        if (check_mode && check_failures != 16'hFFFF) check_failures <= check_failures + 16'd1;
        if (!check_mode) memory_fault <= 1'b1;
        seen_frozen <= 1'b1;
        if (!failure_seen) begin
          failure_seen <= 1'b1;
          first_failure <= {!verdict_due || transfer_broken, verdict_due && !check_parts_ok, verdict_due && !trailer_ok,
                            read_slot};
        end
      end
    end
    if (!check_mode && ring_run && !reader_busy && (stray_word || align_overflow != 2'b00)) memory_fault <= 1'b1;
    if (check_mode && !searching && !reader_busy && stray_word && check_failures != 16'hFFFF)
      check_failures <= check_failures + 16'd1;

    if (check_finished) begin
      check_mode <= 1'b0;
      written <= 32'd0;
      fetched <= 32'd0;
      if (check_failures == 16'd0) ready <= 1'b1;
      else check_failed <= 1'b1;
    end

    if (oldest_kept_sync[2] != oldest_kept_ack) begin
      oldest_kept <= oldest_kept_value;
      oldest_kept_ack <= oldest_kept_sync[2];
    end

    if (rewind_outstanding && (!ring_run || (phase != PHASE_READ && !reader_busy))) begin
      if (ring_run) fetched <= rewind_target;
      rewind_block <= committed;
      rewind_ack <= rewind_sync[2];
    end

    if (ring_run) begin
      if (ring_run_age[2] && held_small && held_low > highest_held) highest_held <= held_low;
      if (ring_run_age[2] && unfetched_small && unfetched_low > highest_unfetched) highest_unfetched <= unfetched_low;
      if (!run_sync[2]) begin
        ring_run <= 1'b0;
        memory_fault <= 1'b0;
      end
    end else if (ring_may_start) begin
      ring_run <= 1'b1;
      written <= 32'd0;
      fetched <= 32'd0;
      oldest_kept <= 32'd0;
      committed <= 3'd0;
      memory_fault <= 1'b0;
      highest_held <= 18'd0;
      highest_unfetched <= 18'd0;
      align_clear <= 1'b1;
      failure_seen <= 1'b0;
      first_failure <= 20'd0;
      seen_frozen <= 1'b0;
    end

    if (restart_go) begin
      restart_ack <= restart_sync[2];
      phy_restart <= !phy_restart;
      restarts <= restarts + 8'd1;
      engine_active <= 1'b0;
      check_mode <= 1'b0;
      searching <= 1'b0;
      ready <= 1'b0;
      check_failed <= 1'b0;
      check_failures <= 16'd0;
      check_cycles <= 32'd0;
      failure_seen <= 1'b0;
      first_failure <= 20'd0;
      seen_frozen <= 1'b0;
      phy_events <= 4'd0;
    end

    if (report_sync[2] == report_toggle) begin
      report <= {start_state, phy_status, align_overflow, reader_busy, phase, engine_active, first_failure,
                 check_failures, check_cycles[31:16], highest_unfetched, highest_held, written};
      report_toggle <= !report_toggle;
    end
  end

  fifo_line_feed u_line_feed (
      .clk(clk_core),
      .line_valid(rx_valid),
      .line_index(rx_index),
      .line(rx_line),
      .fifo_slot(read_fifo_slot),
      .send(!check_mode && !reread_mode),
      .fifo_line_write(fifo_line_write),
      .fifo_line_address(fifo_line_address),
      .fifo_line(fifo_line)
  );

  ddr3_list u_list (
      .clk(clk_core),
      .start(list_start),
      .busy(),
      .done_toggle(list_done_toggle),
      .entry_index(list_entry_index),
      .entry(list_entry),
      .bursts(512'd0),
      .event_take(issue_take && !engine_active),
      .event_issue(list_issue),
      .event_code(list_code),
      .event_ba(list_ba),
      .event_addr(list_addr),
      .event_odt(list_odt),
      .event_write(list_write),
      .event_dqs_only(list_dqs_only),
      .event_slow(list_slow),
      .event_data(list_data),
      .cke(list_cke),
      .reset_n(list_reset_n),
      .capture_start()
  );

  ddr3_issue u_issue (
      .clk(clk_core),
      .run(core_ready),
      .cs_position(CS_POSITION),
      .addr_delay(ADDR_DELAY),
      .write_delay(WRITE_DELAY),
      .dq_skew(DQ_SKEW),
      .dqs_skew(DQS_SKEW),
      .gate_delay({2'd0, window_position[5:2]}),
      .gate_length(GATE_LENGTH),
      .gate_force(1'b0),
      .event_take(issue_take),
      .event_issue(engine_active ? ev_issue : list_issue),
      .event_code(engine_active ? ev_code : list_code),
      .event_ba(engine_active ? ev_ba : list_ba),
      .event_addr(engine_active ? ev_addr : list_addr),
      .event_odt(engine_active ? ev_odt : list_odt),
      .event_write(engine_active ? ev_write : list_write),
      .event_dqs_only(!engine_active && list_dqs_only),
      .event_slow(!engine_active && list_slow),
      .event_data(engine_active ? event_data : list_data),
      .cmd_cs_n(cmd_cs_n),
      .cmd_ras_n(cmd_ras_n),
      .cmd_cas_n(cmd_cas_n),
      .cmd_we_n(cmd_we_n),
      .cmd_odt(cmd_odt),
      .cmd_ba(cmd_ba),
      .addr(cmd_addr),
      .dq_out(dq_out),
      .dm_out(dm_out),
      .dq_oe(dq_oe),
      .dqs_out(dqs_out),
      .dqs_oe(dqs_oe),
      .gate(gate)
  );

  ddr3_read_align u_align (
      .clk(clk_core),
      .clear(align_clear),
      .read_half(1'b1),
      .read_reverse(1'b0),
      .valid_shift(VALID_SHIFT),
      .dq_in(dq_in),
      .read_valid(read_valid),
      .word_valid(word_valid),
      .word(word),
      .overflow(align_overflow)
  );

  ddr3_phy #(.WL_STEP_START(WRITE_LEVEL_STEPS)) u_phy (
      .clk_ref(clk_ref),
      .ref_locked(ref_locked),
      .restart_toggle(phy_restart),
      .clk_core(clk_core),
      .core_ready(core_ready),
      .status(phy_status),
      .slot_reverse(1'b0),
      .cmd_cs_n(cmd_cs_n),
      .cmd_ras_n(cmd_ras_n),
      .cmd_cas_n(cmd_cas_n),
      .cmd_we_n(cmd_we_n),
      .cmd_odt(cmd_odt),
      .cmd_ba(cmd_ba),
      .addr(cmd_addr),
      .cke(list_cke),
      .reset_n(list_reset_n),
      .dq_out(dq_out),
      .dm_out(dm_out),
      .dq_oe(dq_oe),
      .dqs_out(dqs_out),
      .dqs_oe(dqs_oe),
      .gate(gate),
      .read_clk_ctrl({2{1'b0, window_position[1:0]}}),
      .wl_step(WRITE_LEVEL_STEPS),
      .r_load_n(load_n),
      .r_move(r_move),
      .r_direction(2'b00),
      .training_reset_n(training_reset_n),
      .dq_in(dq_in),
      .read_valid(read_valid),
      .gate_status(),
      .dll_step(),
      .read_delay_end(),
      .write_delay_end(),
      .ddr_addr(ddr_addr),
      .ddr_cke(ddr_cke),
      .ddr_reset_n(ddr_reset_n),
      .ddr_ba(ddr_ba),
      .ddr_ras_n(ddr_ras_n),
      .ddr_cas_n(ddr_cas_n),
      .ddr_we_n(ddr_we_n),
      .ddr_cs_n(ddr_cs_n),
      .ddr_odt(ddr_odt),
      .ddr_ck_p(ddr_ck_p),
      .ddr_ck_n(ddr_ck_n),
      .ddr_dm(ddr_dm),
      .ddr_dq(ddr_dq),
      .ddr_dqs_p(ddr_dqs_p),
      .ddr_dqs_n(ddr_dqs_n)
  );

endmodule
