/*
 * SPDX-License-Identifier: MIT
 */

module ddr3_memory #(
    parameter integer CK_TICKS = 2
) (
    input  wire        clk,
    input  wire        command_toggle,
    input  wire [1:0]  command,
    input  wire [15:0] seed,
    input  wire        read_clk,
    input  wire [7:0]  capture_index,
    output reg  [17:0] capture_word = 18'd0,
    output wire [2:0]  status,
    input  wire        buffer_run,
    input  wire        buffer_enable,
    input  wire        spill_force,
    input  wire        block_mode,
    input  wire        corrupt_request,
    output reg         memory_error = 1'b0,
    input  wire        in_valid,
    input  wire        in_urgent,
    input  wire [127:0] in_data,
    output reg         in_take = 1'b0,
    input  wire [12:0] out_level,
    output reg         out_write = 1'b0,
    output reg  [127:0] out_data = 128'd0,
    output wire        ddr_reset_n,
    output wire        ddr_cke,
    output wire        ddr_ck_p,
    output wire        ddr_ck_n,
    output wire        ddr_cs_n,
    output wire        ddr_ras_n,
    output wire        ddr_cas_n,
    output wire        ddr_we_n,
    output wire        ddr_odt,
    output wire [2:0]  ddr_ba,
    output wire [15:0] ddr_addr,
    output wire [1:0]  ddr_dm,
    inout  wire [15:0] ddr_dq,
    inout  wire [1:0]  ddr_dqs_p,
    inout  wire [1:0]  ddr_dqs_n
);

  localparam [1:0] COMMAND_INIT = 2'd1;
  localparam [3:0] CMD_MRS = 4'b0000;
  localparam [3:0] CMD_PRECHARGE = 4'b0010;
  localparam [3:0] CMD_ACTIVATE = 4'b0011;
  localparam [3:0] CMD_WRITE = 4'b0100;
  localparam [3:0] CMD_READ = 4'b0101;
  localparam [3:0] CMD_ZQ = 4'b0110;
  localparam [3:0] CMD_REFRESH = 4'b0001;
  localparam [3:0] CMD_NOP = 4'b0111;
  localparam [15:0] MR0_BL8_CL6_WR5 = 16'h0220;
  localparam [15:0] MR1_DLL_OFF = 16'h0001;
  localparam [15:0] MR2_CWL6 = 16'h0008;
  localparam [15:0] MR3_NORMAL = 16'h0000;
  localparam [15:0] A10 = 16'h0400;
  localparam integer HALF_TICKS = CK_TICKS / 2;
  localparam integer HALF_LOG2 = CK_TICKS == 4 ? 1 : 0;
  localparam integer BEAT_TICKS = HALF_TICKS;
  localparam integer DQ_LATE_HALF = CK_TICKS == 2 ? 1 : 0;
  localparam integer CWL = 6;
  localparam [15:0] RESET_CYCLES = 40000 / CK_TICKS;
  localparam [15:0] CKE_CYCLES = 100000 / CK_TICKS;
  localparam [15:0] XPR_CYCLES = 80 / CK_TICKS;
  localparam [15:0] MRD_CYCLES = 16'd8;
  localparam [15:0] MOD_CYCLES = 16'd16;
  localparam [15:0] ZQ_CYCLES = 16'd600;
  localparam [7:0]  DQS_FIRST_EDGE_TICK = HALF_TICKS + CWL * CK_TICKS - 1;
  localparam [7:0]  DQS_ON_TICK = DQS_FIRST_EDGE_TICK - CK_TICKS;
  localparam [7:0]  DQS_LAST_EDGE_TICK = DQS_FIRST_EDGE_TICK + 7 * HALF_TICKS;
  localparam [7:0]  DQS_OFF_TICK = DQS_LAST_EDGE_TICK + HALF_TICKS;
  localparam [7:0]  DQ_ON_TICK = DQS_FIRST_EDGE_TICK - (DQ_LATE_HALF ? 1 : HALF_TICKS / 2);
  localparam [7:0]  DQ_OFF_TICK = DQ_ON_TICK + 8 * HALF_TICKS;
  localparam [7:0]  BURST_END_TICK = DQS_OFF_TICK + (CK_TICKS == 2 ? 3 : 7);
  localparam [15:0] RCD_CYCLES = 16'd2;
  localparam [15:0] BURST_SPACING_CYCLES = 16'd3;
  localparam [15:0] RECOVERY_CYCLES = 16'd8;
  localparam [15:0] RP_CYCLES = 16'd2;
  localparam [15:0] RFC_CYCLES = 56 / CK_TICKS;
  localparam [7:0]  READ_SAMPLE_BASE = CK_TICKS == 2 ? 8'd12 : 8'd25;
  localparam [7:0]  READ_LAST_TICK = 8 * BEAT_TICKS - 1;
  localparam [7:0]  BUFFER_FIGURES_AT = 8'd240;
  localparam [12:0] SPILL_LEVEL = 13'd3072;
  localparam [12:0] DIRECT_LIMIT = 13'd4000;
  localparam [12:0] READ_LIMIT = 13'd3968;
  localparam [25:0] MEMORY_BURSTS = 26'h2000000;
  localparam [10:0] REFRESH_TICKS = 11'd1500;
  localparam [5:0]  BATCH_BURSTS = 6'd32;
  localparam [6:0]  LINE_WAIT_CYCLES = 7'd64;
  localparam [15:0] CRC_OF_ZERO_LINE = 16'h6A0A;
  localparam [7:0]  LAST_BLOCK_LINE = 8'd254;
  localparam [31:0] BLOCK_MAGIC = 32'h5AC4_B10C;
  localparam [12:0] INSERT_LEVEL = 13'd2048;
  localparam [9:0]  WHOLE_BLOCK_LINES = 10'd255;
  localparam [9:0]  HELD_READ_LIMIT = 10'd448;

  localparam [4:0] S_IDLE = 5'd0;
  localparam [4:0] S_RESET = 5'd1;
  localparam [4:0] S_WAIT_CKE = 5'd2;
  localparam [4:0] S_XPR = 5'd3;
  localparam [4:0] S_MR2 = 5'd4;
  localparam [4:0] S_MR3 = 5'd5;
  localparam [4:0] S_MR1 = 5'd6;
  localparam [4:0] S_MR0 = 5'd7;
  localparam [4:0] S_ZQ = 5'd8;
  localparam [4:0] S_INIT_DONE = 5'd9;
  localparam [4:0] S_CAL_WRITE = 5'd10;
  localparam [4:0] S_CAL_READ = 5'd11;
  localparam [4:0] S_CAL_WAIT = 5'd12;
  localparam [4:0] S_CAL_PICK = 5'd13;
  localparam [4:0] S_CAL_DONE = 5'd14;
  localparam [15:0] CAL_SAMPLES_DONE_CYCLES = 16'd20;
  localparam [15:0] CAL_WRITE_TO_READ_CYCLES = 16'd16;
  localparam [3:0]  CAL_WATCHED_POSITION = 4'd8;
  localparam [4:0] S_BF_IDLE = 5'd20;
  localparam [4:0] S_BF_WRITE = 5'd21;
  localparam [4:0] S_BF_READ = 5'd22;
  localparam [4:0] S_BF_PRECHARGE = 5'd23;

  reg  [2:0]  phase = 3'd0;
  reg  [2:0]  toggle_sync = 3'd0;
  reg  [1:0]  command_q = COMMAND_INIT;
  reg         command_pending = 1'b1;
  reg  [15:0] seed_q = 16'd0;
  reg  [4:0]  state = S_IDLE;
  reg  [15:0] wait_cycles = 16'd0;
  reg         init_done = 1'b0;
  reg         test_done = 1'b0;
  reg  [7:0]  wtick0 = 8'd0;
  reg         wrun0 = 1'b0;
  reg  [17:0] wid0 = 18'd0;
  reg  [7:0]  rtick0 = 8'd0;
  reg         rrun0 = 1'b0;
  reg  [17:0] rid0 = 18'd0;
  reg  [7:0]  wtick1 = 8'd0;
  reg         wrun1 = 1'b0;
  reg  [17:0] wid1 = 18'd0;
  reg  [7:0]  rtick1 = 8'd0;
  reg         rrun1 = 1'b0;
  reg  [17:0] rid1 = 18'd0;
  reg  [7:0]  wtick2 = 8'd0;
  reg         wrun2 = 1'b0;
  reg  [17:0] wid2 = 18'd0;
  reg  [7:0]  rtick2 = 8'd0;
  reg         rrun2 = 1'b0;
  reg  [17:0] rid2 = 18'd0;
  reg  [7:0]  rtick3 = 8'd0;
  reg         rrun3 = 1'b0;
  reg  [17:0] rid3 = 18'd0;
  reg         pin_reset_n = 1'b0;
  reg         pin_cke = 1'b0;
  reg         pin_ck_p = 1'b0;
  reg         pin_ck_n = 1'b1;
  reg         pin_cs_n = 1'b1;
  reg         pin_ras_n = 1'b1;
  reg         pin_cas_n = 1'b1;
  reg         pin_we_n = 1'b1;
  reg  [2:0]  pin_ba = 3'd0;
  reg  [15:0] pin_addr = 16'd0;
  reg  [15:0] dq_before = 16'd0;
  reg         dq_oe_before = 1'b0;
  reg  [1:0]  wnext = 2'd0;
  reg  [127:0] wline0 = 128'd0;
  reg  [127:0] wline1 = 128'd0;
  reg  [127:0] wline2 = 128'd0;
  reg  [2:0]  run_sync = 3'd0;
  reg  [1:0]  enable_sync = 2'd0;
  reg  [1:0]  force_sync = 2'd0;
  reg         run_before = 1'b0;
  reg         buffer_mode = 1'b0;
  reg         spill = 1'b0;
  reg         last_write = 1'b0;
  reg         stage_valid = 1'b0;
  reg  [127:0] stage_data = 128'd0;
  reg  [15:0] stage_crc = 16'd0;
  reg  [2:0]  group_count = 3'd0;
  reg  [6:0]  line_wait = 7'd0;
  reg         group_waits = 1'b0;
  reg         group_closes = 1'b0;
  reg         close_due = 1'b0;
  reg         write_request = 1'b0;
  reg  [17:0] write_request_id = 18'd0;
  reg  [127:0] write_request_line = 128'd0;
  reg         read_request = 1'b0;
  reg  [17:0] read_request_id = 18'd0;
  reg  [63:0] stage_crc_quarters = 64'd0;
  reg  [63:0] line_b_crc_quarters = 64'd0;
  reg         line_c_valid = 1'b0;
  reg  [127:0] line_c = 128'd0;
  reg  [15:0] line_c_crc = 16'd0;
  reg  [15:0] line_c_expected = 16'd0;
  reg         direct_go = 1'b0;
  reg  [111:0] group_crcs = 112'd0;
  reg  [2:0]  read_slot = 3'd0;
  reg  [2:0]  check_count = 3'd0;
  reg  [111:0] check_crcs = 112'd0;
  reg         check_take = 1'b0;
  reg         slot_is_check = 1'b1;
  reg         slot_is_line = 1'b0;
  reg         line_a_valid = 1'b0;
  reg  [2:0]  line_a_slot = 3'd0;
  reg  [127:0] line_a = 128'd0;
  reg         line_b_valid = 1'b0;
  reg  [127:0] line_b = 128'd0;
  reg  [15:0] line_b_expected = 16'd0;
  reg  [2:0]  corrupt_sync = 3'd0;
  reg         corrupt_pending = 1'b0;
  reg  [20:0] lines_written = 21'd0;
  reg         corrupt_now = 1'b0;
  reg         direct_room = 1'b0;
  reg  [25:0] write_pointer = 26'd0;
  reg  [25:0] read_pointer = 26'd0;
  reg  [25:0] reads_issued = 26'd0;
  reg  [25:0] reads_done = 26'd0;
  reg  [25:0] highest_fill = 26'd0;
  reg  [127:0] assembled = 128'd0;
  reg  [5:0]  batch = 6'd0;
  reg  [10:0] refresh_ticks = 11'd0;
  reg  [3:0]  refreshes_due = 4'd0;
  reg  [3:0]  refreshes_done = 4'd0;
  reg         refresh_owed = 1'b0;
  reg  [3:0]  figure_index = 4'd0;
  reg  [15:0] memory_errors = 16'd0;
  reg  [15:0] last_error_expected = 16'd0;
  reg  [15:0] last_error_got = 16'd0;
  reg  [15:0] last_error_at = 16'd0;
  reg  [1:0]  rnext = 2'd0;
  reg  [15:0] dq_out = 16'd0;
  reg         dq_oe = 1'b0;
  reg         dqs_level = 1'b0;
  reg         dqs_oe = 1'b0;
  wire [15:0] sampled;
  reg  [17:0] capture_ram [0:255];
  reg         ram_we = 1'b0;
  reg  [7:0]  ram_addr = 8'd0;
  reg  [17:0] ram_data = 18'd0;
  reg  [7:0]  read_sample_first = 8'd26;
  reg         read_half_earlier = 1'b1;
  wire [15:0] sampled_half;
  reg         check_due = 1'b0;
  reg  [15:0] check_got = 16'd0;
  reg  [2:0]  check_beat = 3'd0;
  reg         cal_mode = 1'b0;
  reg  [3:0]  cal_burst = 4'd0;
  reg  [3:0]  cal_position = 4'd0;
  reg  [15:0] cal_failed = 16'd0;
  reg         cal_due = 1'b0;
  reg  [15:0] cal_got = 16'd0;
  reg         read_sample_q = 1'b0;
  reg  [2:0]  read_beat_q = 3'd0;
  reg  [7:0]  read_id_q = 8'd0;
  reg  [15:0] sampled_q = 16'd0;
  reg  [15:0] sampled_half_q = 16'd0;
  reg  [2:0]  cal_beat = 3'd0;
  reg  [7:0]  cal_id = 8'd0;
  reg  [3:0]  cal_scan = 4'd0;
  reg  [3:0]  run_start = 4'd0;
  reg  [4:0]  run_length = 5'd0;
  reg  [3:0]  best_start = 4'd0;
  reg  [4:0]  best_length = 5'd0;
  reg  [3:0]  cal_choice = 4'd0;
  reg         cal_ok = 1'b0;
  reg  [7:0]  cal_runs = 8'd0;
  reg         cal_watched_seen = 1'b0;
  reg  [15:0] cal_watched_got = 16'd0;
  reg  [6:0]  cal_watched_where = 7'd0;
  reg         cal_due2 = 1'b0;
  reg  [15:0] cal_got2 = 16'd0;
  reg  [15:0] cal_expected = 16'd0;
  reg  [6:0]  cal_where2 = 7'd0;
  reg  [3:0]  cal_position2 = 4'd0;
  reg         memory_started = 1'b0;
  reg  [127:0] cal_write_line = 128'd0;
  reg         count_bad = 1'b0;
  reg  [15:0] count_seen = 16'd0;
  reg         calibrated_this_run = 1'b0;
  reg  [1:0]  block_mode_sync = 2'd0;
  reg         block_mode_q = 1'b0;
  reg  [7:0]  block_line = 8'd0;
  reg  [31:0] block_number = 32'd0;
  reg         block_to_memory = 1'b0;
  reg  [7:0]  stage_index = 8'd0;
  reg         direct_open = 1'b0;
  reg         inserting = 1'b0;
  reg  [7:0]  insert_count = 8'd0;
  reg         insert_room = 1'b0;
  reg  [127:0] held_lines [0:511];
  reg  [9:0]  held_write = 10'd0;
  reg  [9:0]  held_read = 10'd0;
  reg  [9:0]  held_count = 10'd0;
  reg  [127:0] held_line = 128'd0;
  reg         held_line_valid = 1'b0;
  reg         held_write_go = 1'b0;
  reg         header_due = 1'b1;
  reg         held_room = 1'b0;
  reg         fill_zero = 1'b1;
  reg  [127:0] held_write_line = 128'd0;

  wire command_edge = toggle_sync[2] != toggle_sync[1];
  wire spill_now = block_mode_q ? block_to_memory : spill;
  wire memory_idle = block_mode_q && !block_to_memory;
  wire insert_start = block_mode_q && run_sync[2] && !inserting && !held_line_valid && !direct_open && !direct_go &&
                      held_count >= WHOLE_BLOCK_LINES && insert_room;
  wire falling_ck = phase == HALF_TICKS;

  function [15:0] line_crc(input [127:0] line);
    integer bit_index;
    reg [15:0] value;
    begin
      value = 16'hFFFF;
      for (bit_index = 127; bit_index >= 0; bit_index = bit_index - 1)
        value = {value[14:0], 1'b0} ^ ((value[15] ^ line[bit_index]) ? 16'h1021 : 16'h0000);
      line_crc = value;
    end
  endfunction

  function [63:0] quarter_crcs(input [127:0] line);
    quarter_crcs = {line_crc({line[127:96], 96'd0}), line_crc({32'd0, line[95:64], 64'd0}),
                    line_crc({64'd0, line[63:32], 32'd0}), line_crc({96'd0, line[31:0]})};
  endfunction

  function [15:0] combined_crc(input [63:0] quarters);
    combined_crc = quarters[63:48] ^ quarters[47:32] ^ quarters[31:16] ^ quarters[15:0] ^ CRC_OF_ZERO_LINE;
  endfunction

  wire [7:0]  wdq_from0 = wtick0 - DQ_ON_TICK;
  wire [7:0]  wedge_from0 = wtick0 - DQS_FIRST_EDGE_TICK;
  wire [7:0]  wbeat_index0 = wdq_from0 >> HALF_LOG2;
  wire [2:0]  wbeat0 = wbeat_index0[2:0];
  wire        wdqs_oe0 = wrun0 && wtick0 >= DQS_ON_TICK && wtick0 < DQS_OFF_TICK;
  wire        wdqs_high0 = wrun0 && wtick0 >= DQS_FIRST_EDGE_TICK && wtick0 < DQS_LAST_EDGE_TICK &&
                             (wedge_from0 & HALF_TICKS) == 0;
  wire        wdq_oe0 = wrun0 && wtick0 >= DQ_ON_TICK && wtick0 < DQ_OFF_TICK;
  wire [15:0] wword0 = wline0[{wbeat0, 4'd0} +: 16];
  wire        rsample0 = rrun0 && rtick0 <= READ_LAST_TICK && (BEAT_TICKS == 1 || !rtick0[0]);
  wire [7:0]  wdq_from1 = wtick1 - DQ_ON_TICK;
  wire [7:0]  wedge_from1 = wtick1 - DQS_FIRST_EDGE_TICK;
  wire [7:0]  wbeat_index1 = wdq_from1 >> HALF_LOG2;
  wire [2:0]  wbeat1 = wbeat_index1[2:0];
  wire        wdqs_oe1 = wrun1 && wtick1 >= DQS_ON_TICK && wtick1 < DQS_OFF_TICK;
  wire        wdqs_high1 = wrun1 && wtick1 >= DQS_FIRST_EDGE_TICK && wtick1 < DQS_LAST_EDGE_TICK &&
                             (wedge_from1 & HALF_TICKS) == 0;
  wire        wdq_oe1 = wrun1 && wtick1 >= DQ_ON_TICK && wtick1 < DQ_OFF_TICK;
  wire [15:0] wword1 = wline1[{wbeat1, 4'd0} +: 16];
  wire        rsample1 = rrun1 && rtick1 <= READ_LAST_TICK && (BEAT_TICKS == 1 || !rtick1[0]);
  wire [7:0]  wdq_from2 = wtick2 - DQ_ON_TICK;
  wire [7:0]  wedge_from2 = wtick2 - DQS_FIRST_EDGE_TICK;
  wire [7:0]  wbeat_index2 = wdq_from2 >> HALF_LOG2;
  wire [2:0]  wbeat2 = wbeat_index2[2:0];
  wire        wdqs_oe2 = wrun2 && wtick2 >= DQS_ON_TICK && wtick2 < DQS_OFF_TICK;
  wire        wdqs_high2 = wrun2 && wtick2 >= DQS_FIRST_EDGE_TICK && wtick2 < DQS_LAST_EDGE_TICK &&
                             (wedge_from2 & HALF_TICKS) == 0;
  wire        wdq_oe2 = wrun2 && wtick2 >= DQ_ON_TICK && wtick2 < DQ_OFF_TICK;
  wire [15:0] wword2 = wline2[{wbeat2, 4'd0} +: 16];
  wire        rsample2 = rrun2 && rtick2 <= READ_LAST_TICK && (BEAT_TICKS == 1 || !rtick2[0]);
  wire        rsample3 = rrun3 && rtick3 <= READ_LAST_TICK && (BEAT_TICKS == 1 || !rtick3[0]);
  wire        read_sample = rsample0 | rsample1 | rsample2 | rsample3;
  wire [7:0]  read_tick = rsample0 ? rtick0 : rsample1 ? rtick1 : rsample2 ? rtick2 : rtick3;
  wire [2:0]  read_beat = BEAT_TICKS == 1 ? read_tick[2:0] : read_tick[3:1];
  wire [17:0] read_id = rsample0 ? rid0 : rsample1 ? rid1 : rsample2 ? rid2 : rid3;
  wire        writing = wrun0 | wrun1 | wrun2;
  wire        buffer_on = run_sync[2] && enable_sync[1] && init_done;
  reg  [25:0] fill = 26'd0;
  reg  [25:0] reads_open = 26'd0;
  wire [3:0]  refreshes_owed = refreshes_due - refreshes_done;
  reg         want_write = 1'b0;
  reg         want_read = 1'b0;
  reg         nothing_open = 1'b0;
  reg         step_now = 1'b0;
  reg         write_go = 1'b0;
  reg         read_go = 1'b0;

  assign status = {!writing && state == S_IDLE, test_done, init_done};
  wire [28:0] out_pins = {pin_reset_n, pin_cke, pin_cs_n, pin_ras_n, pin_cas_n, pin_we_n, pin_ba, pin_addr,
                         1'b0, 2'b00, pin_ck_n};
  wire [28:0] out_pads;
  assign {ddr_reset_n, ddr_cke, ddr_cs_n, ddr_ras_n, ddr_cas_n, ddr_we_n, ddr_ba, ddr_addr, ddr_odt, ddr_dm,
          ddr_ck_n} = out_pads;
  wire ck_p_pad;
  assign ddr_ck_p = ck_p_pad;

  genvar pin;
  generate
    for (pin = 0; pin < 29; pin = pin + 1) begin : g_out
      GTP_ODDR_E2 #(.GRS_EN("FALSE")) u_oddr (
          .Q(out_pads[pin]), .TQ(), .D0(out_pins[pin]), .D1(out_pins[pin]), .T(1'b0), .CLK(clk), .RS(1'b0));
    end
    GTP_ODDR_E2 #(.GRS_EN("FALSE")) u_ck_oddr (
        .Q(ck_p_pad), .TQ(), .D0(pin_ck_p), .D1(pin_ck_p), .T(1'b0), .CLK(clk), .RS(1'b0));
    for (pin = 0; pin < 16; pin = pin + 1) begin : g_dq
      wire q;
      wire tq;
      wire from_pad;
      GTP_ODDR_E2 #(.GRS_EN("FALSE")) u_oddr (
          .Q(q), .TQ(tq), .D0(DQ_LATE_HALF ? dq_before[pin] : dq_out[pin]), .D1(dq_out[pin]),
          .T(!(dq_oe || (DQ_LATE_HALF && dq_oe_before))), .CLK(clk), .RS(1'b0));
      GTP_IOBUF #(.IOSTANDARD("DEFAULT")) u_buf (.O(from_pad), .IO(ddr_dq[pin]), .I(q), .T(tq));
      GTP_IDDR_E2 #(.GRS_EN("FALSE")) u_iddr (
          .Q0(sampled_half[pin]), .Q1(sampled[pin]), .D(from_pad), .RS(1'b0), .CLK(clk));
    end
    for (pin = 0; pin < 4; pin = pin + 1) begin : g_dqs
      wire q;
      wire tq;
      wire level = pin < 2 ? dqs_level : !dqs_level;
      GTP_ODDR_E2 #(.GRS_EN("FALSE")) u_oddr (
          .Q(q), .TQ(tq), .D0(level), .D1(level), .T(!dqs_oe), .CLK(clk), .RS(1'b0));
      if (pin < 2) begin : g_p
        GTP_IOBUF #(.IOSTANDARD("DEFAULT")) u_buf (.O(), .IO(ddr_dqs_p[pin]), .I(q), .T(tq));
      end else begin : g_n
        GTP_IOBUF #(.IOSTANDARD("DEFAULT")) u_buf (.O(), .IO(ddr_dqs_n[pin - 2]), .I(q), .T(tq));
      end
    end
  endgenerate

  function [15:0] cal_word(input [3:0] burst, input [2:0] beat);
    case (burst[3:2])
      2'd0: cal_word = {burst[1:0], beat, ~burst[1:0], ~beat, burst[1:0], beat, beat[0]};
      2'd1: cal_word = {16{beat[0] ^ burst[0]}};
      2'd2: cal_word = (beat[0] ^ burst[0]) ? 16'hAAAA : 16'h5555;
      default: cal_word = (16'd1 << {burst[1:0], beat[1:0]}) ^ {16{beat[2]}};
    endcase
  endfunction

  function [127:0] cal_line(input [3:0] burst);
    cal_line = {cal_word(burst, 3'd7), cal_word(burst, 3'd6), cal_word(burst, 3'd5), cal_word(burst, 3'd4),
                cal_word(burst, 3'd3), cal_word(burst, 3'd2), cal_word(burst, 3'd1), cal_word(burst, 3'd0)};
  endfunction

  task issue(input [3:0] code, input [2:0] bank, input [15:0] address);
    begin
      {pin_cs_n, pin_ras_n, pin_cas_n, pin_we_n} <= code;
      pin_ba <= bank;
      pin_addr <= address;
    end
  endtask

  task begin_calibration;
    begin
      cal_mode <= 1'b1;
      cal_failed <= 16'd0;
      cal_watched_seen <= 1'b0;
      cal_burst <= 4'd0;
      issue(CMD_ACTIVATE, 3'd0, 16'd0);
      wait_cycles <= RCD_CYCLES;
      state <= S_CAL_WRITE;
    end
  endtask

  task start_write(input [17:0] id, input [127:0] line);
    begin
      write_request <= 1'b1;
      write_request_id <= id;
      write_request_line <= line;
    end
  endtask

  task start_read(input [17:0] id);
    begin
      read_request <= 1'b1;
      read_request_id <= id;
    end
  endtask

  always @(posedge clk) begin
    phase <= phase == CK_TICKS - 1 ? 3'd0 : phase + 3'd1;
    pin_ck_p <= phase < HALF_TICKS;
    pin_ck_n <= phase >= HALF_TICKS;
    toggle_sync <= {toggle_sync[1:0], command_toggle};

    if (command_edge) begin
      command_q <= command;
      command_pending <= 1'b1;
      seed_q <= seed;
      read_sample_first <= READ_SAMPLE_BASE + {5'd0, capture_index[2:0]};
      read_half_earlier <= capture_index[3];
    end

    if (wrun0) begin
      wtick0 <= wtick0 + 8'd1;
      if (wtick0 == BURST_END_TICK) wrun0 <= 1'b0;
    end
    if (rrun0) begin
      rtick0 <= rtick0 + 8'd1;
      if (rtick0 == READ_LAST_TICK) rrun0 <= 1'b0;
    end
    if (wrun1) begin
      wtick1 <= wtick1 + 8'd1;
      if (wtick1 == BURST_END_TICK) wrun1 <= 1'b0;
    end
    if (rrun1) begin
      rtick1 <= rtick1 + 8'd1;
      if (rtick1 == READ_LAST_TICK) rrun1 <= 1'b0;
    end
    if (wrun2) begin
      wtick2 <= wtick2 + 8'd1;
      if (wtick2 == BURST_END_TICK) wrun2 <= 1'b0;
    end
    if (rrun2) begin
      rtick2 <= rtick2 + 8'd1;
      if (rtick2 == READ_LAST_TICK) rrun2 <= 1'b0;
    end
    if (rrun3) begin
      rtick3 <= rtick3 + 8'd1;
      if (rtick3 == READ_LAST_TICK) rrun3 <= 1'b0;
    end
    write_request <= 1'b0;
    read_request <= 1'b0;
    if (write_request) begin
      case (wnext)
        2'd0: begin
          wtick0 <= 8'd1;
          wrun0 <= 1'b1;
          wid0 <= write_request_id;
          wline0 <= write_request_line;
        end
        2'd1: begin
          wtick1 <= 8'd1;
          wrun1 <= 1'b1;
          wid1 <= write_request_id;
          wline1 <= write_request_line;
        end
        2'd2: begin
          wtick2 <= 8'd1;
          wrun2 <= 1'b1;
          wid2 <= write_request_id;
          wline2 <= write_request_line;
        end
        default: ;
      endcase
      wnext <= wnext == 2'd2 ? 2'd0 : wnext + 2'd1;
    end
    if (read_request) begin
      case (rnext)
        2'd0: begin
          rtick0 <= 8'd1 - read_sample_first;
          rrun0 <= 1'b1;
          rid0 <= read_request_id;
        end
        2'd1: begin
          rtick1 <= 8'd1 - read_sample_first;
          rrun1 <= 1'b1;
          rid1 <= read_request_id;
        end
        2'd2: begin
          rtick2 <= 8'd1 - read_sample_first;
          rrun2 <= 1'b1;
          rid2 <= read_request_id;
        end
        default: begin
          rtick3 <= 8'd1 - read_sample_first;
          rrun3 <= 1'b1;
          rid3 <= read_request_id;
        end
      endcase
      rnext <= rnext + 2'd1;
    end
    dqs_oe <= wdqs_oe0 | wdqs_oe1 | wdqs_oe2;
    dqs_level <= wdqs_high0 | wdqs_high1 | wdqs_high2;
    dq_oe <= wdq_oe0 | wdq_oe1 | wdq_oe2;
    dq_out <= wdq_oe0 ? wword0 : wdq_oe1 ? wword1 : wword2;
    dq_before <= dq_out;
    dq_oe_before <= dq_oe;

    cal_write_line <= cal_line(cal_burst);
    read_sample_q <= read_sample;
    read_beat_q <= read_beat;
    read_id_q <= read_id[7:0];
    sampled_q <= sampled[15:0];
    sampled_half_q <= sampled_half;
    cal_due <= read_sample_q && cal_mode;
    cal_got <= read_id_q[4] ? sampled_q : sampled_half_q;
    cal_beat <= read_beat_q;
    cal_id <= read_id_q;
    cal_due2 <= cal_due;
    cal_got2 <= cal_got;
    cal_expected <= cal_word(cal_id[3:0], cal_beat);
    cal_where2 <= {cal_id[3:0], cal_beat};
    cal_position2 <= cal_id[7:4];
    if (cal_due2 && cal_got2 != cal_expected) begin
      cal_failed[cal_position2] <= 1'b1;
      if (cal_position2 == CAL_WATCHED_POSITION && !cal_watched_seen) begin
        cal_watched_seen <= 1'b1;
        cal_watched_got <= cal_got2;
        cal_watched_where <= cal_where2;
      end
    end
    check_due <= read_sample_q && buffer_mode;
    check_got <= read_half_earlier ? sampled_half_q : sampled_q;
    check_beat <= read_beat_q;

    run_sync <= {run_sync[1:0], buffer_run};
    enable_sync <= {enable_sync[0], buffer_enable};
    force_sync <= {force_sync[0], spill_force};
    out_write <= 1'b0;
    in_take <= 1'b0;
    corrupt_sync <= {corrupt_sync[1:0], corrupt_request};
    stage_crc_quarters <= quarter_crcs(stage_data);
    stage_crc <= combined_crc(stage_crc_quarters);
    corrupt_now <= corrupt_pending && lines_written[20];
    direct_room <= out_level < DIRECT_LIMIT;
    direct_go <= run_sync[2] && stage_valid && !spill_now && direct_room && !direct_go &&
                 !(block_mode_q && (inserting || insert_start || held_line_valid));
    insert_room <= out_level < INSERT_LEVEL;
    block_mode_sync <= {block_mode_sync[0], block_mode};
    slot_is_check <= read_slot == 3'd0;
    slot_is_line <= read_slot != 3'd0 && read_slot <= check_count;
    check_take <= 1'b0;
    count_bad <= 1'b0;
    if (count_bad) begin
      memory_error <= 1'b1;
      if (!memory_error) begin
        if (memory_errors != 16'hFFFF) memory_errors <= memory_errors + 16'd1;
        last_error_expected <= {10'd0, ~count_seen[2:0], count_seen[2:0]};
        last_error_got <= count_seen;
        last_error_at <= read_pointer[25:10];
      end
    end
    if (check_take) check_crcs <= assembled[111:0];
    if (corrupt_sync[1] && !corrupt_sync[2]) corrupt_pending <= 1'b1;
    line_a_valid <= 1'b0;
    if (check_due && buffer_mode) begin
      assembled[{check_beat, 4'd0} +: 16] <= check_got;
      if (check_beat == 3'd7) begin
        reads_done <= reads_done + 26'd1;
        read_slot <= read_slot + 3'd1;
        if (slot_is_check) begin
          check_count <= check_got[2:0];
          count_bad <= check_got[15:6] != 10'd0 || check_got[5:3] != ~check_got[2:0] || check_got[2:0] == 3'd0;
          count_seen <= check_got;
          check_take <= 1'b1;
        end else if (slot_is_line) begin
          line_a_valid <= 1'b1;
          line_a_slot <= read_slot;
          line_a <= {check_got, assembled[111:0]};
        end
      end
    end
    line_b_valid <= line_a_valid;
    line_b <= line_a;
    line_b_crc_quarters <= quarter_crcs(line_a);
    line_b_expected <= check_crcs[{line_a_slot - 3'd1, 4'd0} +: 16];
    line_c_valid <= line_b_valid;
    line_c <= line_b;
    line_c_crc <= combined_crc(line_b_crc_quarters);
    line_c_expected <= line_b_expected;
    if (line_c_valid) begin
      if (line_c_crc != line_c_expected) begin
        memory_error <= 1'b1;
        if (!memory_error) begin
          if (memory_errors != 16'hFFFF) memory_errors <= memory_errors + 16'd1;
          last_error_expected <= line_c_expected;
          last_error_got <= line_c_crc;
          last_error_at <= read_pointer[25:10];
        end
      end else if (!memory_error && !block_mode_q) begin
        out_write <= 1'b1;
        out_data <= line_c;
      end
    end
    held_write_go <= line_c_valid && line_c_crc == line_c_expected && !memory_error && block_mode_q;
    held_write_line <= line_c;
    if (held_write_go) begin
      held_lines[held_write[8:0]] <= held_write_line;
      held_write <= held_write + 10'd1;
    end
    held_line <= held_lines[held_read[8:0]];
    held_line_valid <= inserting;
    if (held_line_valid) begin
      out_write <= 1'b1;
      out_data <= held_line;
    end
    if (insert_start) begin
      inserting <= 1'b1;
      insert_count <= 8'd0;
    end
    if (inserting) begin
      held_read <= held_read + 10'd1;
      insert_count <= insert_count + 8'd1;
      if (insert_count == LAST_BLOCK_LINE) inserting <= 1'b0;
    end
    held_count <= held_write - held_read;
    if (!run_sync[2]) begin
      stage_valid <= 1'b0;
    end else if (!stage_valid && block_mode_q && header_due) begin
      header_due <= 1'b0;
      stage_data <= {32'd0, BLOCK_MAGIC, ~block_number, block_number};
      stage_valid <= 1'b1;
      stage_index <= 8'd0;
      block_number <= block_number + 32'd1;
      block_line <= 8'd1;
      block_to_memory <= buffer_on && (force_sync[1] || out_level >= SPILL_LEVEL);
    end else if (!stage_valid && in_valid && !in_take) begin
      stage_data <= in_data;
      stage_valid <= 1'b1;
      in_take <= 1'b1;
      stage_index <= block_line;
      block_line <= block_line == LAST_BLOCK_LINE ? 8'd0 : block_line + 8'd1;
      if (block_line == LAST_BLOCK_LINE) header_due <= 1'b1;
    end else if (direct_go && stage_valid) begin
      out_write <= 1'b1;
      out_data <= stage_data;
      stage_valid <= 1'b0;
      if (block_mode_q && stage_index == 8'd0) direct_open <= 1'b1;
      if (stage_index == LAST_BLOCK_LINE) direct_open <= 1'b0;
    end
    if (!buffer_on) begin
      spill <= 1'b0;
    end else if (force_sync[1] || out_level >= SPILL_LEVEL) begin
      spill <= 1'b1;
    end else if (nothing_open && state == S_BF_IDLE && !falling_ck) begin
      spill <= 1'b0;
    end
    fill <= write_pointer - read_pointer;
    fill_zero <= write_pointer == read_pointer;
    held_room <= reads_open[25:10] == 16'd0 && {1'b0, held_count} + {1'b0, reads_open[9:0]} < {1'b0, HELD_READ_LIMIT};
    reads_open <= reads_issued - reads_done;
    if (fill > highest_fill) highest_fill <= fill;
    want_write <= spill_now && stage_valid && fill < MEMORY_BURSTS - 26'd16;
    want_read <= !fill_zero && (block_mode_q ? held_room : out_level + reads_open[12:0] < READ_LIMIT);
    nothing_open <= fill == 26'd0 && group_count == 3'd0 && reads_open == 26'd0 &&
                    !line_a_valid && !line_b_valid && !line_c_valid;
    write_go <= want_write && (group_count != 3'd0 ? group_count != 3'd7 :
                               batch < BATCH_BURSTS && !(batch != 6'd0 && write_pointer[6:0] == 7'd0));
    read_go <= want_read && batch != BATCH_BURSTS && !(batch != 6'd0 && read_pointer[6:0] == 7'd0);
    refresh_owed <= refreshes_due != refreshes_done;
    close_due <= group_count != 3'd0 && (fill_zero || memory_idle);
    group_closes <= group_count == 3'd7 || (group_count != 3'd0 && (fill_zero || memory_idle));
    group_waits <= group_count != 3'd0 && group_count != 3'd7 && fill_zero && spill_now &&
                   line_wait != LINE_WAIT_CYCLES;
    if (!buffer_mode) begin
      refresh_ticks <= 11'd0;
      refreshes_due <= refreshes_done;
    end else if (refresh_ticks == REFRESH_TICKS) begin
      refresh_ticks <= 11'd0;
      if (refreshes_owed != 4'd8) refreshes_due <= refreshes_due + 4'd1;
    end else begin
      refresh_ticks <= refresh_ticks + 11'd1;
    end

    ram_we <= 1'b0;
    begin
      ram_we <= 1'b1;
      ram_addr <= BUFFER_FIGURES_AT + {4'd0, figure_index};
      case (figure_index)
        4'd0: ram_data <= {2'd0, memory_errors};
        4'd1: ram_data <= {2'd0, last_error_expected};
        4'd2: ram_data <= {2'd0, last_error_got};
        4'd3: ram_data <= {2'd0, last_error_at};
        4'd4: ram_data <= {2'd0, ~cal_failed};
        4'd5: ram_data <= {2'd0, cal_ok, 2'd0, best_length, 4'd0, cal_choice};
        4'd6: ram_data <= {cal_watched_where, 3'd0, cal_runs};
        4'd7: ram_data <= {1'b0, cal_watched_seen, cal_watched_got};
        4'd8: ram_data <= {2'd0, write_pointer[15:0]};
        4'd9: ram_data <= {8'd0, write_pointer[25:16]};
        4'd10: ram_data <= {2'd0, highest_fill[15:0]};
        4'd11: ram_data <= {8'd0, highest_fill[25:16]};
        4'd12: ram_data <= {2'd0, block_mode_q, held_count, memory_error, spill_now, buffer_on, buffer_mode,
                            init_done};
        4'd13: ram_data <= {5'd0, out_level};
        4'd14: ram_data <= {2'd0, read_pointer[15:0]};
        4'd15: ram_data <= {8'd0, read_pointer[25:16]};
        default: ram_data <= 18'd0;
      endcase
      figure_index <= figure_index + 4'd1;
    end
    if (ram_we) capture_ram[ram_addr] <= ram_data;

    step_now <= phase == HALF_TICKS - 1 && wait_cycles == 16'd0;
    if (falling_ck) begin
      issue(CMD_NOP, 3'd0, 16'd0);
      if (!step_now) begin
        wait_cycles <= wait_cycles - 16'd1;
      end else begin
        case (state)
          S_IDLE: begin
            if (!command_edge) command_pending <= 1'b0;
            if (command_pending && command_q == COMMAND_INIT) begin
              init_done <= 1'b0;
              memory_started <= 1'b0;
              pin_reset_n <= 1'b0;
              pin_cke <= 1'b0;
              wait_cycles <= RESET_CYCLES;
              state <= S_RESET;
            end else if (run_sync[2] && enable_sync[1] && memory_started && !calibrated_this_run) begin
              calibrated_this_run <= 1'b1;
              begin_calibration;
            end else if (buffer_on) begin
              buffer_mode <= 1'b1;
              state <= S_BF_IDLE;
            end
          end
          S_RESET: begin
            pin_reset_n <= 1'b1;
            wait_cycles <= CKE_CYCLES;
            state <= S_WAIT_CKE;
          end
          S_WAIT_CKE: begin
            pin_cke <= 1'b1;
            wait_cycles <= XPR_CYCLES;
            state <= S_XPR;
          end
          S_XPR: begin
            issue(CMD_MRS, 3'd2, MR2_CWL6);
            wait_cycles <= MRD_CYCLES;
            state <= S_MR2;
          end
          S_MR2: begin
            issue(CMD_MRS, 3'd3, MR3_NORMAL);
            wait_cycles <= MRD_CYCLES;
            state <= S_MR3;
          end
          S_MR3: begin
            issue(CMD_MRS, 3'd1, MR1_DLL_OFF);
            wait_cycles <= MRD_CYCLES;
            state <= S_MR1;
          end
          S_MR1: begin
            issue(CMD_MRS, 3'd0, MR0_BL8_CL6_WR5);
            wait_cycles <= MOD_CYCLES;
            state <= S_MR0;
          end
          S_MR0: begin
            issue(CMD_ZQ, 3'd0, A10);
            wait_cycles <= ZQ_CYCLES;
            state <= S_ZQ;
          end
          S_ZQ: begin
            memory_started <= 1'b1;
            begin_calibration;
          end
          S_CAL_WRITE: begin
            issue(CMD_WRITE, 3'd0, {9'd0, cal_burst, 3'd0});
            start_write(18'd0, cal_write_line);
            cal_burst <= cal_burst + 4'd1;
            wait_cycles <= BURST_SPACING_CYCLES;
            if (cal_burst == 4'd15) begin
              cal_position <= 4'd0;
              wait_cycles <= CAL_WRITE_TO_READ_CYCLES;
              state <= S_CAL_READ;
            end
          end
          S_CAL_READ: begin
            read_sample_first <= READ_SAMPLE_BASE + {5'd0, cal_position[3:1]};
            read_half_earlier <= !cal_position[0];
            issue(CMD_READ, 3'd0, {9'd0, cal_burst, 3'd0});
            start_read({10'd0, cal_position, cal_burst});
            cal_burst <= cal_burst + 4'd1;
            wait_cycles <= BURST_SPACING_CYCLES;
            if (cal_burst == 4'd15) begin
              cal_position <= cal_position + 4'd1;
              if (cal_position == 4'd15) begin
                wait_cycles <= CAL_SAMPLES_DONE_CYCLES;
                state <= S_CAL_WAIT;
              end
            end
          end
          S_CAL_WAIT: begin
            issue(CMD_PRECHARGE, 3'd0, A10);
            wait_cycles <= RP_CYCLES;
            cal_scan <= 4'd0;
            run_length <= 5'd0;
            best_length <= 5'd0;
            best_start <= 4'd0;
            state <= S_CAL_PICK;
          end
          S_CAL_PICK: begin
            if (!cal_failed[cal_scan]) begin
              run_length <= run_length + 5'd1;
              if (run_length == 5'd0) run_start <= cal_scan;
              if (run_length + 5'd1 > best_length) begin
                best_length <= run_length + 5'd1;
                best_start <= run_length == 5'd0 ? cal_scan : run_start;
              end
            end else begin
              run_length <= 5'd0;
            end
            cal_scan <= cal_scan + 4'd1;
            if (cal_scan == 4'd15) state <= S_CAL_DONE;
          end
          S_CAL_DONE: begin
            cal_choice <= best_start + best_length[4:1];
            cal_ok <= best_length != 5'd0;
            cal_mode <= 1'b0;
            if (cal_runs != 8'hFF) cal_runs <= cal_runs + 8'd1;
            state <= S_INIT_DONE;
          end
          S_INIT_DONE: begin
            if (cal_ok) begin
              read_sample_first <= READ_SAMPLE_BASE + {5'd0, cal_choice[3:1]};
              read_half_earlier <= !cal_choice[0];
            end
            init_done <= cal_ok;
            state <= S_IDLE;
          end
          S_BF_IDLE: begin
            if (!buffer_on) begin
              buffer_mode <= 1'b0;
              state <= S_IDLE;
            end else if (refresh_owed) begin
              issue(CMD_REFRESH, 3'd0, 16'd0);
              refreshes_done <= refreshes_done + 4'd1;
              wait_cycles <= RFC_CYCLES;
            end else if (close_due || (want_write && (!want_read || !last_write || in_urgent))) begin
              issue(CMD_ACTIVATE, write_pointer[9:7], {1'b0, write_pointer[24:10]});
              batch <= 6'd0;
              wait_cycles <= RCD_CYCLES;
              state <= S_BF_WRITE;
            end else if (want_read) begin
              issue(CMD_ACTIVATE, read_pointer[9:7], {1'b0, read_pointer[24:10]});
              batch <= 6'd0;
              wait_cycles <= RCD_CYCLES;
              state <= S_BF_READ;
            end
          end
          S_BF_WRITE: begin
            if (write_go) begin
              issue(CMD_WRITE, write_pointer[9:7], {6'd0, write_pointer[6:3], group_count + 3'd1, 3'd0});
              start_write(18'd0, {stage_data[127:1], stage_data[0] ^ corrupt_now});
              if (corrupt_now) corrupt_pending <= 1'b0;
              if (!lines_written[20]) lines_written <= lines_written + 21'd1;
              group_crcs[{group_count, 4'd0} +: 16] <= stage_crc;
              group_count <= group_count + 3'd1;
              stage_valid <= 1'b0;
              batch <= batch + 6'd1;
              line_wait <= 7'd0;
              wait_cycles <= BURST_SPACING_CYCLES;
            end else if (group_waits) begin
              line_wait <= line_wait + 7'd1;
            end else if (group_closes) begin
              line_wait <= 7'd0;
              issue(CMD_WRITE, write_pointer[9:7], {6'd0, write_pointer[6:3], 3'd0, 3'd0});
              start_write(18'd0, {10'd0, ~group_count, group_count, group_crcs});
              write_pointer <= write_pointer + 26'd8;
              group_count <= 3'd0;
              batch <= batch + 6'd1;
              wait_cycles <= BURST_SPACING_CYCLES;
            end else begin
              last_write <= 1'b1;
              wait_cycles <= RECOVERY_CYCLES;
              state <= S_BF_PRECHARGE;
            end
          end
          S_BF_READ: begin
            if (read_go) begin
              issue(CMD_READ, read_pointer[9:7], {6'd0, read_pointer[6:0], 3'd0});
              start_read(18'd0);
              read_pointer <= read_pointer + 26'd1;
              reads_issued <= reads_issued + 26'd1;
              batch <= batch + 6'd1;
              wait_cycles <= BURST_SPACING_CYCLES;
            end else begin
              last_write <= 1'b0;
              wait_cycles <= RECOVERY_CYCLES;
              state <= S_BF_PRECHARGE;
            end
          end
          S_BF_PRECHARGE: begin
            issue(CMD_PRECHARGE, 3'd0, A10);
            wait_cycles <= RP_CYCLES;
            state <= S_BF_IDLE;
          end
          default: state <= S_IDLE;
        endcase
      end
    end

    run_before <= run_sync[2];
    if (!run_sync[2]) calibrated_this_run <= 1'b0;
    if (!run_sync[2]) memory_error <= 1'b0;
    if (!run_sync[2]) begin
      block_mode_q <= block_mode_sync[1];
      block_line <= 8'd0;
      header_due <= 1'b1;
      block_number <= 32'd0;
      block_to_memory <= 1'b0;
      direct_open <= 1'b0;
      inserting <= 1'b0;
      held_write <= 10'd0;
      held_read <= 10'd0;
      held_line_valid <= 1'b0;
      held_write_go <= 1'b0;
    end
    if (run_sync[2] && !run_before) begin
      fill <= 26'd0;
      group_count <= 3'd0;
      read_slot <= 3'd0;
      lines_written <= 21'd0;
      write_pointer <= 26'd0;
      read_pointer <= 26'd0;
      reads_issued <= 26'd0;
      reads_done <= 26'd0;
      highest_fill <= 26'd0;
    end
  end

  always @(posedge read_clk) capture_word <= capture_ram[capture_index];

endmodule
