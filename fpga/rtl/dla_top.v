/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module dla_top #(
    parameter integer CHANNELS = 16
) (
    input  wire        clk_50m_in,
    input  wire        hspi_clk_in,
    input  wire        hspi_request_in,
    input  wire        hspi_valid_in,
    input  wire        hspi_ready_in,
    input  wire        mcu_credit_in,
    output wire        hspi_clk_out,
    output wire        hspi_request_out,
    output wire        hspi_valid_out,
    output wire        hspi_ready_out,
    inout  wire [31:0] hspi_data,
    output wire        led_red_n,
    output wire        led_green_n,
    output wire        led_blue_n,
    input  wire [CHANNELS-1:0] input_p,
    input  wire [CHANNELS-1:0] input_n,
    output wire [3:0]  pwm_out,
    output wire        threshold_level,
    output wire        threshold_sign,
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

  localparam integer CHANNEL_BITS = CHANNELS == 32 ? 5 : 4;
  localparam [15:0] DESIGN_ID_DLA16 = 16'd16010;
  localparam [15:0] DESIGN_ID_DLA32 = 16'd32010;
  localparam [15:0] DESIGN_ID = CHANNELS == 32 ? DESIGN_ID_DLA32 : DESIGN_ID_DLA16;
  localparam [79:0] INPUTS_IN_ORDER = CHANNELS == 32 ? 80'h7B9A_C5A9_2839_8A41_8820 : 80'hFEDC_BA98_7654_3210;
  localparam [15:0] REG_RATE = 16'h000A;
  localparam [15:0] REG_CONTROL = 16'h000B;
  localparam [15:0] REG_CHANNEL_COUNT = 16'h0019;
  localparam [15:0] REG_CHANNEL_ORDER_FIRST = 16'h001A;
  localparam [15:0] REG_CHANNEL_ORDER_LAST = 16'h0021;
  localparam [15:0] REG_LIGHT = 16'h0042;
  localparam [15:0] REG_ARM = 16'h0097;
  localparam [7:0]  REG_RING_FIRST = 8'hB4;
  localparam [7:0]  REG_RING_LAST = 8'hD7;
  localparam [15:0] REG_ADC_ADDRESS = 16'h00D8;
  localparam [15:0] REG_ADC_VALUE = 16'h00D9;
  localparam [15:0] REG_ADC_STATE = 16'h00DA;
  localparam [15:0] REG_ADC_HIGHEST = 16'h00DB;
  localparam [15:0] REG_ADC_LOWEST = 16'h00DC;
  localparam [15:0] REG_DESIGN_ID = 16'h00E1;
  localparam [15:0] REG_GLITCH_WIDTH = 16'h00E2;
  localparam [15:0] REG_UNFILTERED_INPUTS = 16'h00E3;
  localparam [15:0] REG_UNFILTERED_INPUTS_HIGH = 16'h00E4;
  localparam [15:0] REG_SAMPLE_PHASE = 16'h00E6;
  localparam [15:0] REG_BAD_WINDOW_WORDS = 16'h00E7;
  localparam [15:0] REG_BAD_HEADER_LOW = 16'h00E8;
  localparam [15:0] REG_BAD_HEADER_HIGH = 16'h00E9;
  localparam [15:0] REG_BAD_PAYLOAD_LOW = 16'h00EA;
  localparam [15:0] REG_BAD_PAYLOAD_HIGH = 16'h00EB;
  localparam [15:0] REG_BAD_THIRD_LOW = 16'h00EC;
  localparam [15:0] REG_BAD_THIRD_HIGH = 16'h00ED;
  localparam [15:0] REG_BAD_FOURTH_LOW = 16'h00EE;
  localparam [15:0] REG_BAD_FOURTH_HIGH = 16'h00EF;
  localparam [15:0] REG_GOOD_PACKETS = 16'h00F0;
  localparam [15:0] REG_BAD_PACKETS = 16'h00F1;
  localparam [15:0] REG_BAD_WORDS = 16'h00F2;
  localparam [15:0] REG_BAD_WORD_LOW = 16'h00F3;
  localparam [15:0] REG_BAD_WORD_HIGH = 16'h00F4;
  localparam [15:0] REG_STREAM_STATE = 16'h00F5;
  localparam [15:0] REG_STREAM_BLOCKS = 16'h00F6;
  localparam [15:0] REG_BLOCKS_SENT = 16'h00F7;
  localparam [15:0] REG_STRAY_ACKS = 16'h00F8;
  localparam [10:0] BLOCK_DATA_WORDS = 11'd1020;
  localparam [2:0]  BLOCKS_IN_FLIGHT = 3'd1;
  localparam [2:0]  LIGHT_RED = 3'b110;
  localparam [7:0]  ADC_DIE_TEMPERATURE = 8'h18;
  localparam integer PWM_COUNT = 6;
  localparam integer PWM_WORDS = PWM_COUNT * 4;
  localparam integer GENERATOR_COUNT = 4;
  localparam integer THRESHOLD_PWM_BITS = 11;
  localparam integer GENERATOR_PWM_BITS = 28;

  wire        clk_200m;
  wire        clk_ref;
  wire        clk_core;
  wire        pll_locked;
  wire        rclk;
  wire [CHANNELS*8-1:0] fast_samples;
  wire [CHANNELS*8-1:0] filtered_samples;
  wire        fast_ready;

  wire        bus_drive;
  wire [31:0] bus_out;
  wire        write_strobe;
  wire [15:0] access_register;
  wire [15:0] write_value;
  wire [15:0] good_packets;
  wire [15:0] bad_packets;
  wire [2:0]  bad_words;
  wire [31:0] bad_last_word;
  wire [31:0] bad_header;
  wire [31:0] bad_payload;
  wire [7:0]  bad_window_words;
  wire [31:0] bad_third;
  wire [31:0] bad_fourth;
  wire        stream_take;
  wire        stream_block_sent;
  wire        stream_flag_sent;
  wire        stream_fault;
  wire [15:0] stream_blocks;
  wire [15:0] blocks_sent;
  wire [15:0] stray_acks;
  wire        link_idle;
  wire        block_sent = stream_block_sent && !stream_flag_sent;

  wire [31:0] capture_word;
  wire        capture_word_valid;
  wire        capture_rate_supported;
  reg  [2:0]  capture_run_sync = 3'b000;
  reg  [127:0] gathered_line = 128'd0;
  reg         gathered_valid = 1'b0;
  reg  [1:0]  gathered_count = 2'd0;

  wire        queue_take;
  wire        queue_reset;
  wire [10:0] queue_level;
  wire [127:0] queue_head;
  wire        queue_overflow;
  wire        fifo_reset;
  wire        fifo_line_write;
  wire [9:0]  fifo_line_address;
  wire [127:0] fifo_line;
  wire        fifo_commit;
  wire [2:0]  fifo_read_block_at_write;
  wire [31:0] fifo_word;
  wire        fifo_block_available;
  wire [2:0]  fifo_read_block;
  wire        oldest_kept_toggle;
  wire [31:0] oldest_kept_value;
  wire        oldest_kept_ack;
  wire        rewind_toggle;
  wire [31:0] rewind_request;
  wire        rewind_ack;
  wire [2:0]  rewind_block;
  wire        report_toggle;
  wire [135:0] report;
  wire        report_ack;
  wire [4:0]  ring_flags;
  wire [511:0] seen_lines;
  wire [15:0] stray_words;
  wire [3:0]  phy_events;
  wire        reread_toggle;
  wire [31:0] reread_number;
  wire [15:0] reread_result;
  wire        restart_toggle;
  wire [7:0]  restarts;
  wire [31:0] read_window;
  wire        ring_run = ring_flags[4];
  wire        skip_enable;
  wire [2:0]  skip_target;
  wire        rewind_pending;
  wire        memory_fault_seen;
  wire [15:0] ring_read_value;

  reg         armed = 1'b0;
  reg         running = 1'b0;
  reg  [3:0]  rate_code = 4'd14;
  reg  [2:0]  lanes_log2 = 3'd4;
  reg  [16*CHANNEL_BITS-1:0] slot_channels = INPUTS_IN_ORDER[16*CHANNEL_BITS-1:0];
  reg  [9:0]  sample_phase = 10'd0;
  reg  [9:0]  glitch_width = 10'd0;
  reg  [31:0] unfiltered_inputs = 32'd0;
  reg  [2:0]  credit_sync = 3'b000;
  reg  [2:0]  credits = BLOCKS_IN_FLIGHT;
  wire        credit_edge = credit_sync[2] ^ credit_sync[1];
  reg  [1:0]  overflow_sync = 2'b00;
  reg  [1:0]  fast_ready_sync = 2'b00;
  reg  [1:0]  rate_supported_sync = 2'b00;
  reg         overflow_seen = 1'b0;
  reg         flag_reported = 1'b0;
  reg         capture_broken = 1'b0;
  reg         start_pulse = 1'b0;
  wire        block_flagged = overflow_seen || memory_fault_seen;
  wire [3:0]  order_index = access_register[3:0] - REG_CHANNEL_ORDER_FIRST[3:0];

  reg  [7:0]  adc_address = ADC_DIE_TEMPERATURE;
  reg  [7:0]  adc_address_read = ADC_DIE_TEMPERATURE /* synthesis syn_preserve = 1 */;
  wire [15:0] adc_value;
  wire [14:0] adc_reads;
  wire [15:0] adc_highest;
  wire [15:0] adc_lowest;
  wire        adc_over_temp;
  reg  [15:0] adc_value_sync1 = 16'd0;
  reg  [15:0] adc_value_sync2 = 16'd0;
  reg  [15:0] adc_state_sync1 = 16'd0;
  reg  [15:0] adc_state_sync2 = 16'd0;
  reg  [15:0] adc_highest_sync1 = 16'd0;
  reg  [15:0] adc_highest_sync2 = 16'd0;
  reg  [15:0] adc_lowest_sync1 = 16'd0;
  reg  [15:0] adc_lowest_sync2 = 16'd0;

  reg  [2:0]  light = LIGHT_RED;
  wire [2:0]  led_n;
  reg  [15:0] read_value = 16'd0;
  reg  [7:0]  read_address = 8'd0;
  reg         read_page_zero = 1'b1;

  reg  [PWM_WORDS*16-1:0] pwm_config = {PWM_WORDS*16{1'b0}};
  reg  [PWM_WORDS*16-1:0] pwm_active = {PWM_WORDS*16{1'b0}};
  reg  [PWM_COUNT-1:0]    pwm_config_toggle = {PWM_COUNT{1'b0}};
  reg  [PWM_COUNT*5-1:0]  pwm_toggle_sync = {PWM_COUNT*5{1'b0}};
  reg                     pwm_write = 1'b0;
  reg  [5:0]              pwm_write_index = 6'd0;
  reg  [15:0]             pwm_write_value = 16'd0;
  reg  [PWM_WORDS-1:0]    pwm_word_hit = {PWM_WORDS{1'b0}};
  reg  [15:0]             pwm_word_value = 16'd0;
  reg  [PWM_COUNT-1:0]    pwm_config_complete = {PWM_COUNT{1'b0}};
  reg  [PWM_COUNT-1:0]    pwm_update_q /* synthesis syn_preserve = 1 */ = {PWM_COUNT{1'b0}};
  wire [PWM_COUNT-1:0]    pwm_update = pwm_toggle_sync[PWM_COUNT*4 +: PWM_COUNT] ^
                                       pwm_toggle_sync[PWM_COUNT*3 +: PWM_COUNT];
  wire [PWM_COUNT-1:0]    pwm_level;

  integer pwm_chunk;
  integer pwm_channel_number;
  integer pwm_word;
  integer gathered_word;
  integer order_slot;

  function [5:0] pwm_word_index(input [15:0] register_number);
    begin
      if (register_number >= 16'h002E && register_number <= 16'h0035) pwm_word_index = register_number[5:0] - 6'h2E;
      else if (register_number >= 16'h005C && register_number <= 16'h005E)
        pwm_word_index = 6'd8 + register_number[5:0] - 6'h1C;
      else if (register_number == 16'h0060) pwm_word_index = 6'd11;
      else if (register_number >= 16'h0061 && register_number <= 16'h0064)
        pwm_word_index = 6'd12 + register_number[5:0] - 6'h21;
      else if (register_number >= 16'h0036 && register_number <= 16'h003D)
        pwm_word_index = 6'd16 + register_number[5:0] - 6'h36;
      else pwm_word_index = 6'h3F;
    end
  endfunction

  wire [5:0] pwm_index_low = pwm_word_index(access_register);
  wire pwm_register = (access_register >= 16'h002E && access_register <= 16'h003D) ||
                      (access_register >= 16'h005C && access_register <= 16'h005E) ||
                      (access_register >= 16'h0060 && access_register <= 16'h0064);

  clock_200m u_clock (
      .clk_50m(clk_50m_in),
      .clk_200m(clk_200m),
      .clk_ref(clk_ref),
      .locked(pll_locked)
  );

  fast_inputs #(.CHANNELS(CHANNELS)) u_fast (
      .clk_ref(clk_ref),
      .ref_locked(pll_locked),
      .pads(input_p),
      .rclk(rclk),
      .samples(fast_samples),
      .ready(fast_ready)
  );

  glitch_filter #(.CHANNELS(CHANNELS)) u_glitch_filter (
      .clk(rclk),
      .width(glitch_width),
      .unfiltered(unfiltered_inputs[CHANNELS-1:0]),
      .samples(fast_samples),
      .filtered(filtered_samples)
  );

  capture_core #(.CHANNELS(CHANNELS), .CHANNEL_BITS(CHANNEL_BITS)) u_capture (
      .clk(rclk),
      .enable(capture_run_sync[2]),
      .rate_code(rate_code),
      .lanes_log2(lanes_log2),
      .sample_phase(sample_phase),
      .slot_channels(slot_channels),
      .samples(filtered_samples),
      .word(capture_word),
      .word_valid(capture_word_valid),
      .rate_supported(capture_rate_supported)
  );

  always @(posedge rclk) begin
    capture_run_sync <= {capture_run_sync[1:0], ring_run && fast_ready};
    gathered_valid <= 1'b0;
    if (!capture_run_sync[2]) begin
      gathered_count <= 2'd0;
    end else if (capture_word_valid) begin
      for (gathered_word = 0; gathered_word < 4; gathered_word = gathered_word + 1)
        if (gathered_count == gathered_word[1:0]) gathered_line[gathered_word*32 +: 32] <= capture_word;
      gathered_count <= gathered_count + 2'd1;
      if (gathered_count == 2'd3) gathered_valid <= 1'b1;
    end
  end

  line_queue #(.LINE_BITS(10)) u_queue (
      .write_clk(rclk),
      .write_reset(!capture_run_sync[2]),
      .write_valid(gathered_valid),
      .write_data(gathered_line),
      .overflow(queue_overflow),
      .read_clk(clk_core),
      .read_reset(queue_reset),
      .read_take(queue_take),
      .read_level(queue_level),
      .read_head(queue_head)
  );

  memory_ring u_ring (
      .clk_ref(clk_ref),
      .ref_locked(pll_locked),
      .clk_core(clk_core),
      .run_request(running),
      .queue_level(queue_level),
      .queue_head(queue_head),
      .queue_take(queue_take),
      .queue_reset(queue_reset),
      .fifo_reset(fifo_reset),
      .fifo_line_write(fifo_line_write),
      .fifo_line_address(fifo_line_address),
      .fifo_line(fifo_line),
      .fifo_commit(fifo_commit),
      .fifo_read_block(fifo_read_block_at_write),
      .oldest_kept_toggle(oldest_kept_toggle),
      .oldest_kept_value(oldest_kept_value),
      .oldest_kept_ack(oldest_kept_ack),
      .rewind_toggle(rewind_toggle),
      .rewind_target(rewind_request),
      .rewind_ack(rewind_ack),
      .rewind_block(rewind_block),
      .report_ack(report_ack),
      .report_toggle(report_toggle),
      .report(report),
      .state_flags(ring_flags),
      .seen_lines(seen_lines),
      .stray_words(stray_words),
      .phy_events(phy_events),
      .reread_toggle(reread_toggle),
      .reread_number(reread_number),
      .reread_result(reread_result),
      .restart_toggle(restart_toggle),
      .restarts(restarts),
      .read_window(read_window),
      .ddr_reset_n(ddr_reset_n),
      .ddr_cke(ddr_cke),
      .ddr_ck_p(ddr_ck_p),
      .ddr_ck_n(ddr_ck_n),
      .ddr_cs_n(ddr_cs_n),
      .ddr_ras_n(ddr_ras_n),
      .ddr_cas_n(ddr_cas_n),
      .ddr_we_n(ddr_we_n),
      .ddr_odt(ddr_odt),
      .ddr_ba(ddr_ba),
      .ddr_addr(ddr_addr),
      .ddr_dm(ddr_dm),
      .ddr_dq(ddr_dq),
      .ddr_dqs_p(ddr_dqs_p),
      .ddr_dqs_n(ddr_dqs_n)
  );

  block_fifo u_fifo (
      .write_clk(clk_core),
      .write_reset(fifo_reset),
      .line_write(fifo_line_write),
      .line_address(fifo_line_address),
      .line_data(fifo_line),
      .commit(fifo_commit),
      .read_block_at_write(fifo_read_block_at_write),
      .read_clk(hspi_clk_in),
      .read_reset(!running),
      .read_take(stream_take),
      .block_done(block_sent),
      .skip_enable(skip_enable),
      .skip_target(skip_target),
      .read_data(fifo_word),
      .block_available(fifo_block_available),
      .read_block_now(fifo_read_block)
  );

  ring_positions u_positions (
      .clk(hspi_clk_in),
      .start(start_pulse),
      .running(running),
      .write_strobe(write_strobe),
      .access_register(access_register),
      .write_value(write_value),
      .read_address(read_address),
      .read_value(ring_read_value),
      .block_sent(block_sent),
      .link_idle(link_idle),
      .overflow(overflow_seen),
      .rewind_pending(rewind_pending),
      .memory_fault(memory_fault_seen),
      .oldest_kept_toggle(oldest_kept_toggle),
      .oldest_kept_value(oldest_kept_value),
      .oldest_kept_ack(oldest_kept_ack),
      .rewind_toggle(rewind_toggle),
      .rewind_request(rewind_request),
      .rewind_ack(rewind_ack),
      .rewind_block(rewind_block),
      .report_toggle(report_toggle),
      .report(report),
      .report_ack(report_ack),
      .state_flags(ring_flags[3:0]),
      .seen_lines(seen_lines),
      .stray_words(stray_words),
      .phy_events(phy_events),
      .reread_toggle(reread_toggle),
      .reread_number(reread_number),
      .reread_result(reread_result),
      .restart_toggle(restart_toggle),
      .restarts(restarts),
      .read_window(read_window),
      .skip_enable(skip_enable),
      .skip_target(skip_target),
      .fifo_read_block(fifo_read_block)
  );

  genvar pwm_number;
  generate
    for (pwm_number = 0; pwm_number < GENERATOR_COUNT; pwm_number = pwm_number + 1) begin : generator_channel
      generator_output #(.WIDTH(GENERATOR_PWM_BITS)) u_generator (
          .clk(clk_200m),
          .restart(pwm_update_q[pwm_number]),
          .low_ticks(pwm_active[pwm_number*64 +: GENERATOR_PWM_BITS]),
          .high_ticks(pwm_active[pwm_number*64+32 +: GENERATOR_PWM_BITS]),
          .out(pwm_level[pwm_number])
      );

      GTP_ODDR_E2 #(.GRS_EN("TRUE")) u_pin (
          .Q(pwm_out[pwm_number]),
          .TQ(),
          .D0(pwm_level[pwm_number]),
          .D1(pwm_level[pwm_number]),
          .T(1'b0),
          .CLK(clk_200m),
          .RS(1'b0)
      );
    end
    for (pwm_number = GENERATOR_COUNT; pwm_number < PWM_COUNT; pwm_number = pwm_number + 1) begin : pwm_channel
      pwm_output #(.WIDTH(THRESHOLD_PWM_BITS)) u_pwm (
          .clk(clk_200m),
          .period(pwm_active[pwm_number*64 +: THRESHOLD_PWM_BITS]),
          .high_ticks(pwm_active[pwm_number*64+32 +: THRESHOLD_PWM_BITS]),
          .out(pwm_level[pwm_number])
      );
    end
  endgenerate

  assign threshold_level = pwm_level[4];
  assign threshold_sign = pwm_level[5];

  always @(posedge clk_200m) begin
    pwm_toggle_sync <= {pwm_toggle_sync[PWM_COUNT*4-1:0], pwm_config_toggle};
    pwm_update_q <= pwm_update;
    for (pwm_chunk = 0; pwm_chunk < PWM_COUNT; pwm_chunk = pwm_chunk + 1)
      if (pwm_update_q[pwm_chunk]) pwm_active[pwm_chunk*64 +: 64] <= pwm_config[pwm_chunk*64 +: 64];
  end

  adc_monitor u_adc_monitor (
      .clk(clk_ref),
      .address(adc_address),
      .value(adc_value),
      .reads(adc_reads),
      .highest(adc_highest),
      .lowest(adc_lowest),
      .over_temp(adc_over_temp)
  );

  led_light u_led (
      .clk(clk_ref),
      .light_n(light),
      .led_n(led_n)
  );

  assign {led_blue_n, led_green_n, led_red_n} = led_n;

  GTP_ODDR_E2 #(.GRS_EN("TRUE")) u_clk_out (
      .Q(hspi_clk_out),
      .TQ(),
      .D0(1'b0),
      .D1(1'b1),
      .T(1'b0),
      .CLK(hspi_clk_in),
      .RS(1'b0)
  );

  assign hspi_data = bus_drive ? bus_out : 32'bz;

  hspi_link u_link (
      .clk(hspi_clk_in),
      .mcu_request(hspi_request_in),
      .mcu_valid(hspi_valid_in),
      .mcu_ready(hspi_ready_in),
      .bus_in(hspi_data),
      .fpga_ready(hspi_ready_out),
      .fpga_request(hspi_request_out),
      .fpga_valid(hspi_valid_out),
      .bus_drive(bus_drive),
      .bus_out(bus_out),
      .write_strobe(write_strobe),
      .access_register(access_register),
      .write_value(write_value),
      .read_value(read_value),
      .stream_enable(running),
      .stream_block_ready(credits != 3'd0 && !flag_reported &&
                          (block_flagged || (fifo_block_available && !rewind_pending))),
      .stream_block_flag(overflow_seen),
      .stream_block_memory_flag(memory_fault_seen),
      .stream_block_words(block_flagged ? 11'd0 : BLOCK_DATA_WORDS),
      .stream_word(fifo_word),
      .stream_take(stream_take),
      .stream_block_sent(stream_block_sent),
      .stream_flag_sent(stream_flag_sent),
      .stream_fault(stream_fault),
      .stream_blocks(stream_blocks),
      .blocks_sent(blocks_sent),
      .stray_acks(stray_acks),
      .link_idle(link_idle),
      .good_packets(good_packets),
      .bad_packets(bad_packets),
      .bad_words(bad_words),
      .bad_last_word(bad_last_word),
      .bad_header(bad_header),
      .bad_payload(bad_payload),
      .bad_window_words(bad_window_words),
      .bad_third(bad_third),
      .bad_fourth(bad_fourth)
  );

  always @(posedge hspi_clk_in) begin
    credit_sync <= {credit_sync[1:0], mcu_credit_in};
    overflow_sync <= {overflow_sync[0], queue_overflow};
    start_pulse <= 1'b0;
    fast_ready_sync <= {fast_ready_sync[0], fast_ready};
    rate_supported_sync <= {rate_supported_sync[0], capture_rate_supported};
    if (overflow_sync[1] || capture_broken) overflow_seen <= 1'b1;
    if (stream_flag_sent) flag_reported <= 1'b1;
    if (running && !fast_ready_sync[1]) capture_broken <= 1'b1;
    if (!running) credits <= BLOCKS_IN_FLIGHT;
    else if (credit_edge && !stream_block_sent) credits <= credits + 3'd1;
    else if (!credit_edge && stream_block_sent) credits <= credits - 3'd1;

    adc_value_sync1 <= adc_value;
    adc_value_sync2 <= adc_value_sync1;
    adc_state_sync1 <= {adc_over_temp, adc_reads};
    adc_state_sync2 <= adc_state_sync1;
    adc_highest_sync1 <= adc_highest;
    adc_highest_sync2 <= adc_highest_sync1;
    adc_lowest_sync1 <= adc_lowest;
    adc_lowest_sync2 <= adc_lowest_sync1;

    pwm_write <= write_strobe && pwm_register;
    pwm_write_index <= pwm_index_low;
    pwm_write_value <= write_value;
    for (pwm_word = 0; pwm_word < PWM_WORDS; pwm_word = pwm_word + 1) begin
      pwm_word_hit[pwm_word] <= pwm_write && pwm_write_index == pwm_word[5:0];
      if (pwm_word_hit[pwm_word]) pwm_config[pwm_word*16 +: 16] <= pwm_word_value;
    end
    pwm_word_value <= pwm_write_value;
    for (pwm_channel_number = 0; pwm_channel_number < PWM_COUNT; pwm_channel_number = pwm_channel_number + 1)
      // WHY: Only the last word makes a generator's values active: it must not run with a mix of old and new.
      pwm_config_complete[pwm_channel_number] <= pwm_write && pwm_write_index[5:2] == pwm_channel_number[3:0] &&
                                                 (pwm_channel_number >= GENERATOR_COUNT || pwm_write_index[1:0] == 2'd3);
    pwm_config_toggle <= pwm_config_toggle ^ pwm_config_complete;

    if (write_strobe) begin
      if (access_register == REG_ADC_ADDRESS) begin
        adc_address <= write_value[7:0];
        adc_address_read <= write_value[7:0];
      end
      if (access_register == REG_LIGHT) light <= write_value[2:0];
      if (access_register == REG_SAMPLE_PHASE) sample_phase <= write_value[9:0];
      if (access_register == REG_GLITCH_WIDTH) glitch_width <= write_value[9:0];
      if (access_register == REG_UNFILTERED_INPUTS) unfiltered_inputs[15:0] <= write_value;
      if (access_register == REG_UNFILTERED_INPUTS_HIGH && CHANNELS == 32) unfiltered_inputs[31:16] <= write_value;
      if (access_register == REG_ARM && write_value[0]) armed <= 1'b1;
      if (access_register == REG_RATE) rate_code <= write_value[3:0];
      if (access_register == REG_CHANNEL_COUNT) begin
        case (write_value[7:0])
          8'h50: lanes_log2 <= 3'd0;
          8'h00: lanes_log2 <= 3'd1;
          8'h10: lanes_log2 <= 3'd2;
          8'h20: lanes_log2 <= 3'd3;
          8'h40: lanes_log2 <= CHANNELS == 32 ? 3'd5 : 3'd4;
          default: lanes_log2 <= 3'd4;
        endcase
      end
      if (access_register >= REG_CHANNEL_ORDER_FIRST && access_register <= REG_CHANNEL_ORDER_LAST) begin
        for (order_slot = 0; order_slot < 8; order_slot = order_slot + 1)
          if (order_index == order_slot[3:0])
            slot_channels[order_slot*2*CHANNEL_BITS +: 2*CHANNEL_BITS] <= {write_value[8 +: CHANNEL_BITS],
                                                                          write_value[0 +: CHANNEL_BITS]};
      end
      if (access_register == REG_CONTROL) begin
        if (write_value[0]) begin
          running <= 1'b0;
          armed <= 1'b0;
        end else if (armed) begin
          running <= 1'b1;
          armed <= 1'b0;
          overflow_seen <= 1'b0;
          capture_broken <= 1'b0;
          flag_reported <= 1'b0;
          start_pulse <= 1'b1;
        end
      end
    end

    read_address <= access_register[7:0];
    read_page_zero <= access_register[15:8] == 8'd0;
    if (!read_page_zero) read_value <= 16'd0;
    else if (read_address >= REG_RING_FIRST && read_address <= REG_RING_LAST) read_value <= ring_read_value;
    else case (read_address)
      REG_ADC_ADDRESS[7:0]: read_value <= {8'd0, adc_address_read};
      REG_ADC_VALUE[7:0]: read_value <= adc_value_sync2;
      REG_ADC_STATE[7:0]: read_value <= adc_state_sync2;
      REG_ADC_HIGHEST[7:0]: read_value <= adc_highest_sync2;
      REG_ADC_LOWEST[7:0]: read_value <= adc_lowest_sync2;
      REG_DESIGN_ID[7:0]: read_value <= DESIGN_ID;
      REG_SAMPLE_PHASE[7:0]: read_value <= {6'd0, sample_phase};
      REG_GLITCH_WIDTH[7:0]: read_value <= {6'd0, glitch_width};
      REG_UNFILTERED_INPUTS[7:0]: read_value <= unfiltered_inputs[15:0];
      REG_UNFILTERED_INPUTS_HIGH[7:0]: read_value <= unfiltered_inputs[31:16];
      REG_LIGHT[7:0]: read_value <= {13'd0, light};
      REG_GOOD_PACKETS[7:0]: read_value <= good_packets;
      REG_BAD_PACKETS[7:0]: read_value <= bad_packets;
      REG_BAD_WORDS[7:0]: read_value <= {13'd0, bad_words};
      REG_BAD_WORD_LOW[7:0]: read_value <= bad_last_word[15:0];
      REG_BAD_WORD_HIGH[7:0]: read_value <= bad_last_word[31:16];
      REG_BAD_HEADER_LOW[7:0]: read_value <= bad_header[15:0];
      REG_BAD_HEADER_HIGH[7:0]: read_value <= bad_header[31:16];
      REG_BAD_PAYLOAD_LOW[7:0]: read_value <= bad_payload[15:0];
      REG_BAD_PAYLOAD_HIGH[7:0]: read_value <= bad_payload[31:16];
      REG_BAD_WINDOW_WORDS[7:0]: read_value <= {8'd0, bad_window_words};
      REG_BAD_THIRD_LOW[7:0]: read_value <= bad_third[15:0];
      REG_BAD_THIRD_HIGH[7:0]: read_value <= bad_third[31:16];
      REG_BAD_FOURTH_LOW[7:0]: read_value <= bad_fourth[15:0];
      REG_BAD_FOURTH_HIGH[7:0]: read_value <= bad_fourth[31:16];
      REG_STREAM_STATE[7:0]: read_value <= {11'd0, overflow_seen, rate_supported_sync[1], capture_broken, stream_fault,
                                            running};
      REG_STREAM_BLOCKS[7:0]: read_value <= stream_blocks;
      REG_BLOCKS_SENT[7:0]: read_value <= blocks_sent;
      REG_STRAY_ACKS[7:0]: read_value <= stray_acks;
      default: read_value <= 16'd0;
    endcase
  end

endmodule
