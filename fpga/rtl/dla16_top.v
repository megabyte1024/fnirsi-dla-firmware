/*
 * SPDX-License-Identifier: MIT
 */

module dla16_top (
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
    input  wire [15:0] input_p,
    input  wire [15:0] input_n,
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

  localparam [15:0] REG_LOOPBACK = 16'h0003;
  localparam [15:0] REG_CONTROL = 16'h000B;
  localparam [15:0] REG_LIGHT = 16'h0042;
  localparam [15:0] REG_ARM = 16'h0097;
  localparam [15:0] REG_GOOD_PACKETS = 16'h00F0;
  localparam [15:0] REG_BAD_PACKETS = 16'h00F1;
  localparam [15:0] REG_BAD_WORDS = 16'h00F2;
  localparam [15:0] REG_BAD_WORD_LOW = 16'h00F3;
  localparam [15:0] REG_BAD_WORD_HIGH = 16'h00F4;
  localparam [15:0] REG_BAD_HEADER_LOW = 16'h00E8;
  localparam [15:0] REG_BAD_HEADER_HIGH = 16'h00E9;
  localparam [15:0] REG_BAD_PAYLOAD_LOW = 16'h00EA;
  localparam [15:0] REG_BAD_PAYLOAD_HIGH = 16'h00EB;
  localparam [15:0] REG_BAD_WINDOW_WORDS = 16'h00E7;
  localparam [15:0] REG_BAD_THIRD_LOW = 16'h00EC;
  localparam [15:0] REG_BAD_THIRD_HIGH = 16'h00ED;
  localparam [15:0] REG_BAD_FOURTH_LOW = 16'h00EE;
  localparam [15:0] REG_BAD_FOURTH_HIGH = 16'h00EF;
  localparam [15:0] REG_STREAM_STATE = 16'h00F5;
  localparam [15:0] REG_STREAM_BLOCKS = 16'h00F6;
  localparam [15:0] REG_PADS_P = 16'h0070;
  localparam [15:0] REG_PADS_N = 16'h0071;
  localparam [15:0] REG_CLOCK_STATE = 16'h00F7;
  localparam [15:0] REG_TEST_PATTERN = 16'h00F8;
  localparam [15:0] REG_STARVE_LONGEST = 16'h00F9;
  localparam [15:0] REG_STARVE_TOTAL_LOW = 16'h00FA;
  localparam [15:0] REG_STARVE_TOTAL_HIGH = 16'h00FB;
  localparam [15:0] REG_FIFO_HIGHEST = 16'h00FC;
  localparam [15:0] REG_FAST_RESTARTS = 16'h00FD;
  localparam [15:0] REG_PACK = 16'h00E0;
  localparam [15:0] REG_DESIGN_ID = 16'h00E1;
  localparam [15:0] REG_OVERFLOW_FIRST = 16'h00E2;
  localparam [15:0] REG_STARVE_AT_OVERFLOW = 16'h00E3;
  localparam [15:0] REG_FIFO_AT_OVERFLOW = 16'h00E4;
  localparam [15:0] REG_BLOCKS_AT_OVERFLOW = 16'h00E5;
  localparam [15:0] REG_DDR_COMMAND = 16'h00D0;
  localparam [15:0] REG_DDR_SEED = 16'h00D1;
  localparam [15:0] REG_DDR_CAPTURE_INDEX = 16'h00D2;
  localparam [15:0] REG_DDR_CAPTURE_DQ = 16'h00D3;
  localparam [15:0] REG_DDR_CAPTURE_DQS = 16'h00D4;
  localparam [15:0] REG_DDR_BUFFER = 16'h00D5;
  localparam [15:0] REG_ADC_ADDRESS = 16'h00D8;
  localparam [15:0] REG_ADC_VALUE = 16'h00D9;
  localparam [15:0] REG_ADC_STATE = 16'h00DA;
  localparam [15:0] REG_ADC_HIGHEST = 16'h00DB;
  localparam [15:0] REG_ADC_LOWEST = 16'h00DC;
  localparam [15:0] DESIGN_ID = 16'h0001;
  localparam [16:0] FLUSH_CLOCKS = 17'd125000;
  localparam [17:0] SHORT_BLOCK_CLOCKS = 18'd240000;
  localparam [15:0] REG_PWM_WRITES_RUNNING = 16'h00FE;
  localparam [15:0] REG_PWM_WRITE_LAST = 16'h00FF;
  localparam [15:0] REG_RATE = 16'h000A;
  localparam [15:0] REG_CHANNEL_COUNT = 16'h0019;
  localparam [15:0] REG_CHANNEL_ORDER_FIRST = 16'h001A;
  localparam [15:0] REG_CHANNEL_ORDER_LAST = 16'h0021;
  localparam [14:0] WORDS_PER_BLOCK = 15'd1024;
  localparam [14:0] FRAMED_DATA_WORDS = 15'd1023;
  localparam integer PWM_COUNT = 6;
  localparam integer PWM_WORDS = PWM_COUNT * 4;
  localparam integer THRESHOLD_PWM_BITS = 11;
  localparam integer GENERATOR_PWM_BITS = 28;
  localparam [2:0] LIGHT_RED = 3'b110;
  localparam [2:0] BLOCKS_IN_FLIGHT = 3'd1;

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
  reg         overflow_reported = 1'b0;
  wire        stream_fault;
  wire [15:0] stream_blocks;

  reg  [15:0] loopback = 16'd0;
  localparam [7:0] ADC_DIE_TEMPERATURE = 8'h18;
  reg  [7:0]  adc_address = ADC_DIE_TEMPERATURE;
  wire [15:0] adc_value;
  wire [14:0] adc_reads;
  wire [15:0] adc_highest;
  wire [15:0] adc_lowest;
  reg  [15:0] adc_highest_sync1 = 16'd0;
  reg  [15:0] adc_highest_sync2 = 16'd0;
  reg  [15:0] adc_lowest_sync1 = 16'd0;
  reg  [15:0] adc_lowest_sync2 = 16'd0;
  wire        adc_over_temp;
  reg  [15:0] adc_value_sync1 = 16'd0;
  reg  [15:0] adc_value_sync2 = 16'd0;
  reg  [15:0] adc_state_sync1 = 16'd0;
  reg  [15:0] adc_state_sync2 = 16'd0;
  reg  [2:0]  light = LIGHT_RED;
  reg         ddr_command_toggle = 1'b0;
  reg  [1:0]  ddr_command = 2'd0;
  reg  [15:0] ddr_seed = 16'd0;
  reg  [7:0]  ddr_capture_index = 8'd0;
  reg         ddr_buffer_enable = 1'b1;
  reg         ddr_spill_force = 1'b0;
  reg         ddr_corrupt_request = 1'b0;
  wire        ddr_memory_error;
  reg  [2:0]  run_200 = 3'd0;
  wire        queue_valid;
  wire [127:0] queue_line;
  wire        queue_take;
  wire        queue_overflow;
  wire        queue_urgent;
  wire        fifo_in_overflow;
  wire [12:0] fifo_in_level;
  wire        fifo_in_write;
  wire [127:0] fifo_in_line;
  reg         fifo_in_write_q = 1'b0;
  reg  [127:0] fifo_in_line_q = 128'd0;
  reg         fifo_in_write_qq = 1'b0;
  reg  [127:0] fifo_in_line_qq = 128'd0;
  reg  [5:0]  ddr_status_sync = 6'd0;
  wire [17:0] ddr_capture_word;
  wire [2:0]  ddr_status;
  wire [2:0]  led_n;
  reg  [15:0] read_value = 16'd0;
  reg         armed = 1'b0;
  reg         running = 1'b0;
  reg  [31:0] pattern = 32'd0;
  reg  [2:0]  credit_sync = 3'b000;
  reg  [2:0]  credits = BLOCKS_IN_FLIGHT;
  wire        credit_edge = credit_sync[2] ^ credit_sync[1];

  reg  [PWM_WORDS*16-1:0] pwm_config = {PWM_WORDS*16{1'b0}};
  reg                     pwm_config_toggle = 1'b0;
  reg  [4:0]              pwm_toggle_sync = 5'b00000;
  reg  [3:0]              pwm_chunk_changed = 4'd0;
  reg                     test_pwm_changed = 1'b0;
  reg                     pwm_write = 1'b0;
  reg  [5:0]              pwm_write_index = 6'd0;
  reg  [15:0]             pwm_write_value = 16'd0;
  reg  [PWM_WORDS*16-1:0] pwm_active = {PWM_WORDS*16{1'b0}};
  reg  [PWM_COUNT-1:0]    pwm_update_q /* synthesis syn_preserve = 1 */ = {PWM_COUNT{1'b0}};
  reg                     test_pwm_restart_q = 1'b0;
  reg  [1:0]              locked_sync = 2'b00;
  reg  [15:0]             pads_p_sync = 16'd0;
  reg  [15:0]             pads_p = 16'd0;
  reg  [15:0]             pads_n_sync = 16'd0;
  reg  [15:0]             pads_n = 16'd0;
  reg  [3:0]              rate_code = 4'd14;
  reg  [2:0]              lanes_log2 = 3'd4;
  reg  [63:0]             slot_channels = 64'hFEDC_BA98_7654_3210;
  reg                     test_pattern = 1'b0;
  reg  [2:0]              capture_run_sync = 3'b000;
  reg  [1:0]              overflow_sync = 2'b00;
  reg  [1:0]              packer_overflow_sync = 2'b00;
  reg  [1:0]              line_overflow_sync = 2'b00;
  reg  [1:0]              memory_error_sync = 2'b00;
  reg                     memory_error_seen = 1'b0;
  reg  [1:0]              overflow_first = 2'b00;
  reg  [23:0]             starve_at_overflow = 24'd0;
  reg  [14:0]             fifo_at_overflow = 15'd0;
  reg  [15:0]             blocks_at_overflow = 16'd0;
  reg  [1:0]              rate_supported_sync = 2'b00;
  wire [31:0]             capture_word;
  wire                    capture_word_valid;
  wire                    capture_rate_supported;
  wire                    fifo_overflow;
  wire                    line_fifo_overflow;
  wire [127:0]            step_bytes;
  wire                    step_valid;
  wire [127:0]            packed_line;
  wire                    packed_line_valid;
  wire                    packer_overflow;
  reg  [127:0]            gathered_line = 128'd0;
  reg                     gathered_valid = 1'b0;
  reg  [1:0]              gathered_count = 2'd0;
  reg                     pack_enable = 1'b0;
  reg                     pack_short = 1'b0;
  reg  [16:0]             flush_timer = 17'd0;
  reg                     packer_flush = 1'b0;
  reg  [17:0]             block_idle = 18'd0;
  reg  [1:0]              pack_sync = 2'b00;
  reg  [1:0]              pack_short_sync = 2'b00;
  wire [31:0]             fifo_word;
  wire [14:0]             fifo_count;
  reg                     overflow_seen = 1'b0;
  reg  [23:0]             starve_now = 24'd0;
  reg  [23:0]             starve_longest = 24'd0;
  reg  [31:0]             starve_total = 32'd0;
  reg  [14:0]             fifo_highest = 15'd0;
  reg  [1:0]              fast_ready_sync = 2'b00;
  wire                    stream_framed = pack_enable && !test_pattern;
  wire [14:0]             block_data_words = stream_framed ? FRAMED_DATA_WORDS : WORDS_PER_BLOCK;
  wire [3:0]              order_index = access_register[3:0] - REG_CHANNEL_ORDER_FIRST[3:0];
  wire                    clk_200m;
  wire                    clk_ref;
  wire                    rclk;
  wire [127:0]            fast_samples;
  wire                    fast_ready;
  wire [7:0]              fast_restarts;
  reg  [7:0]              fast_restarts_sync0 = 8'd0;
  reg  [7:0]              fast_restarts_sync1 = 8'd0;
  reg                     capture_broken = 1'b0;
  reg  [7:0]              pwm_writes_running = 8'd0;
  reg  [15:0]             pwm_write_last = 16'd0;
  wire                    pll_locked;
  wire [PWM_COUNT-1:0]    pwm_level;
  wire                    pwm_update = pwm_toggle_sync[4] != pwm_toggle_sync[3];
  wire                    test_pwm_restart = pwm_update && test_pwm_changed;

  integer pad;
  integer pwm_chunk;

  function integer pwm_word_index(input [15:0] register_number);
    begin
      if (register_number >= 16'h002E && register_number <= 16'h0035) pwm_word_index = register_number - 16'h002E;
      else if (register_number >= 16'h005C && register_number <= 16'h005E)
        pwm_word_index = 8 + register_number - 16'h005C;
      else if (register_number == 16'h0060) pwm_word_index = 11;
      else if (register_number >= 16'h0061 && register_number <= 16'h0064)
        pwm_word_index = 12 + register_number - 16'h0061;
      else if (register_number >= 16'h0036 && register_number <= 16'h003D)
        pwm_word_index = 16 + register_number - 16'h0036;
      else pwm_word_index = -1;
    end
  endfunction

  wire [5:0] pwm_index_low = pwm_word_index(access_register);
  wire pwm_register = (access_register >= 16'h002E && access_register <= 16'h003D) ||
                      (access_register >= 16'h005C && access_register <= 16'h005E) ||
                      (access_register >= 16'h0060 && access_register <= 16'h0064);

  adc_monitor u_adc_monitor (
      .clk(clk_ref),
      .address(adc_address),
      .value(adc_value),
      .reads(adc_reads),
      .highest(adc_highest),
      .lowest(adc_lowest),
      .over_temp(adc_over_temp)
  );

  clock_200m u_clock (
      .clk_50m(clk_50m_in),
      .clk_200m(clk_200m),
      .clk_ref(clk_ref),
      .locked(pll_locked)
  );

  fast_inputs u_fast (
      .clk_ref(clk_ref),
      .ref_locked(pll_locked),
      .pads(input_p),
      .rclk(rclk),
      .samples(fast_samples),
      .ready(fast_ready),
      .restarts(fast_restarts)
  );

  genvar pwm_number;
  generate
    for (pwm_number = 0; pwm_number < PWM_COUNT; pwm_number = pwm_number + 1) begin : pwm_channel
      localparam integer WIDTH = pwm_number < 4 ? GENERATOR_PWM_BITS : THRESHOLD_PWM_BITS;
      pwm_output #(.WIDTH(WIDTH)) u_pwm (
          .clk(clk_200m),
          .restart(pwm_number < 4 && test_pwm_restart_q),
          .period(pwm_active[pwm_number*64 +: WIDTH]),
          .high_ticks(pwm_active[pwm_number*64+32 +: WIDTH]),
          .out(pwm_level[pwm_number])
      );
    end
  endgenerate

  capture_core u_capture (
      .clk(rclk),
      .enable(capture_run_sync[2]),
      .rate_code(rate_code),
      .lanes_log2(lanes_log2),
      .packed(pack_sync[1]),
      .slot_channels(slot_channels),
      .samples(fast_samples),
      .word(capture_word),
      .word_valid(capture_word_valid),
      .rate_supported(capture_rate_supported),
      .step_bytes(step_bytes),
      .step_valid(step_valid)
  );

  stream_packer u_packer (
      .clk(rclk),
      .enable(capture_run_sync[2] && pack_sync[1]),
      .lanes_log2(lanes_log2),
      .short_form(pack_short_sync[1]),
      .step_bytes(step_bytes),
      .step_valid(step_valid),
      .flush(packer_flush),
      .line(packed_line),
      .line_valid(packed_line_valid),
      .overflow(packer_overflow)
  );

  assign fifo_overflow = line_fifo_overflow || packer_overflow;

  assign line_fifo_overflow = queue_overflow || fifo_in_overflow || ddr_memory_error;

  line_queue #(.LINE_BITS(9)) u_queue (
      .write_clk(rclk),
      .write_reset(!capture_run_sync[2]),
      .write_valid(pack_sync[1] ? packed_line_valid : gathered_valid),
      .write_data(pack_sync[1] ? packed_line : gathered_line),
      .overflow(queue_overflow),
      .read_clk(clk_200m),
      .read_reset(!run_200[2]),
      .read_take(queue_take),
      .read_valid(queue_valid),
      .read_data(queue_line),
      .read_urgent(queue_urgent)
  );

  line_fifo #(.LINE_BITS(12)) u_fifo (
      .write_clk(clk_200m),
      .write_reset(!run_200[2]),
      .write_valid(fifo_in_write_qq),
      .write_data(fifo_in_line_qq),
      .overflow(fifo_in_overflow),
      .write_level(fifo_in_level),
      .read_clk(hspi_clk_in),
      .read_reset(!running || test_pattern),
      .read_take(stream_take && !test_pattern),
      .read_data(fifo_word),
      .read_count(fifo_count)
  );

  assign pwm_out = pwm_level[3:0];
  assign threshold_level = pwm_level[4];
  assign threshold_sign = pwm_level[5];

  always @(posedge clk_200m) begin
    run_200 <= {run_200[1:0], capture_run_sync[2]};
    fifo_in_write_q <= fifo_in_write;
    fifo_in_line_q <= fifo_in_line;
    fifo_in_write_qq <= fifo_in_write_q;
    fifo_in_line_qq <= fifo_in_line_q;
    pwm_toggle_sync <= {pwm_toggle_sync[3:0], pwm_config_toggle};
    for (pwm_chunk = 0; pwm_chunk < 4; pwm_chunk = pwm_chunk + 1)
      pwm_chunk_changed[pwm_chunk] <= pwm_config[pwm_chunk*64 +: 64] != pwm_active[pwm_chunk*64 +: 64];
    test_pwm_changed <= pwm_chunk_changed != 4'd0;
    pwm_update_q <= {PWM_COUNT{pwm_update}};
    test_pwm_restart_q <= test_pwm_restart;
    for (pwm_chunk = 0; pwm_chunk < PWM_COUNT; pwm_chunk = pwm_chunk + 1)
      if (pwm_update_q[pwm_chunk]) pwm_active[pwm_chunk*64 +: 64] <= pwm_config[pwm_chunk*64 +: 64];
  end

  always @(posedge rclk) begin
    capture_run_sync <= {capture_run_sync[1:0], running && !test_pattern && fast_ready};
    pack_sync <= {pack_sync[0], pack_enable};
    pack_short_sync <= {pack_short_sync[0], pack_short};
    packer_flush <= 1'b0;
    if (!capture_run_sync[2] || packed_line_valid) begin
      flush_timer <= 17'd0;
    end else if (flush_timer == FLUSH_CLOCKS) begin
      flush_timer <= 17'd0;
      packer_flush <= 1'b1;
    end else begin
      flush_timer <= flush_timer + 17'd1;
    end
    gathered_valid <= 1'b0;
    if (!capture_run_sync[2]) begin
      gathered_count <= 2'd0;
    end else if (capture_word_valid) begin
      gathered_line[gathered_count*32 +: 32] <= capture_word;
      gathered_count <= gathered_count + 2'd1;
      if (gathered_count == 2'd3) gathered_valid <= 1'b1;
    end
  end

  assign hspi_data = bus_drive ? bus_out : 32'bz;
  ddr3_memory #(.CK_TICKS(2)) u_ddr (
      .clk(clk_200m),
      .command_toggle(ddr_command_toggle),
      .command(ddr_command),
      .seed(ddr_seed),
      .read_clk(hspi_clk_in),
      .capture_index(ddr_capture_index),
      .capture_word(ddr_capture_word),
      .status(ddr_status),
      .buffer_run(capture_run_sync[2]),
      .buffer_enable(ddr_buffer_enable),
      .spill_force(ddr_spill_force),
      .corrupt_request(ddr_corrupt_request),
      .memory_error(ddr_memory_error),
      .in_valid(queue_valid),
      .in_urgent(queue_urgent),
      .in_data(queue_line),
      .in_take(queue_take),
      .out_level(fifo_in_level),
      .out_write(fifo_in_write),
      .out_data(fifo_in_line),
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
      .stream_block_ready(credits != 3'd0 && !overflow_reported &&
                          (test_pattern || fifo_count >= block_data_words || overflow_seen ||
                           (pack_enable && block_idle >= SHORT_BLOCK_CLOCKS && fifo_count != 15'd0))),
      .stream_block_flag(overflow_seen),
      .stream_block_memory_flag(memory_error_seen),
      .stream_block_words(test_pattern || overflow_seen ? 11'd1024 :
                          fifo_count >= block_data_words ? block_data_words[10:0] : fifo_count[10:0]),
      .stream_framed(stream_framed),
      .stream_short_form(pack_short),
      .stream_word(test_pattern ? pattern : fifo_word),
      .stream_take(stream_take),
      .stream_block_sent(stream_block_sent),
      .stream_flag_sent(stream_flag_sent),
      .stream_fault(stream_fault),
      .stream_blocks(stream_blocks),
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
    ddr_status_sync <= {ddr_status_sync[2:0], ddr_status};
    credit_sync <= {credit_sync[1:0], mcu_credit_in};
    locked_sync <= {locked_sync[0], pll_locked};
    overflow_sync <= {overflow_sync[0], fifo_overflow};
    packer_overflow_sync <= {packer_overflow_sync[0], packer_overflow};
    line_overflow_sync <= {line_overflow_sync[0], line_fifo_overflow};
    memory_error_sync <= {memory_error_sync[0], ddr_memory_error};
    if (overflow_sync[1] && !overflow_seen) begin
      overflow_first <= {line_overflow_sync[1], packer_overflow_sync[1]};
      starve_at_overflow <= starve_now;
      fifo_at_overflow <= fifo_count;
      blocks_at_overflow <= stream_blocks;
    end
    if (overflow_sync[1] || capture_broken) overflow_seen <= 1'b1;
    if (memory_error_sync[1]) memory_error_seen <= 1'b1;
    if (stream_flag_sent) overflow_reported <= 1'b1;
    if (!running || stream_block_sent) block_idle <= 18'd0;
    else if (block_idle != 18'h3FFFF) block_idle <= block_idle + 18'd1;
    if (running && !test_pattern && fifo_count >= WORDS_PER_BLOCK && credits == 3'd0) begin
      if (starve_now != 24'hFFFFFF) starve_now <= starve_now + 24'd1;
      if (starve_total != 32'hFFFFFFFF) starve_total <= starve_total + 32'd1;
    end else begin
      starve_now <= 24'd0;
    end
    if (starve_now > starve_longest) starve_longest <= starve_now;
    if (running && fifo_count > fifo_highest) fifo_highest <= fifo_count;
    fast_ready_sync <= {fast_ready_sync[0], fast_ready};
    fast_restarts_sync0 <= fast_restarts;
    fast_restarts_sync1 <= fast_restarts_sync0;
    if (running && !fast_ready_sync[1]) capture_broken <= 1'b1;
    rate_supported_sync <= {rate_supported_sync[0], capture_rate_supported};
    for (pad = 0; pad < 16; pad = pad + 1) pads_p_sync[pad] <= fast_samples[pad*8+7];
    pads_p <= pads_p_sync;
    pads_n_sync <= input_n;
    pads_n <= pads_n_sync;
    if (!running) credits <= BLOCKS_IN_FLIGHT;
    else if (credit_edge && !stream_block_sent) credits <= credits + 3'd1;
    else if (!credit_edge && stream_block_sent) credits <= credits - 3'd1;
    if (stream_take) pattern <= pattern + 32'd1;
    pwm_write <= write_strobe && pwm_register;
    adc_value_sync1 <= adc_value;
    adc_value_sync2 <= adc_value_sync1;
    adc_state_sync1 <= {adc_over_temp, adc_reads};
    adc_state_sync2 <= adc_state_sync1;
    adc_highest_sync1 <= adc_highest;
    adc_highest_sync2 <= adc_highest_sync1;
    adc_lowest_sync1 <= adc_lowest;
    adc_lowest_sync2 <= adc_lowest_sync1;
    pwm_write_index <= pwm_index_low;
    pwm_write_value <= write_value;
    if (pwm_write) begin
      pwm_config[pwm_write_index*16 +: 16] <= pwm_write_value;
      pwm_config_toggle <= !pwm_config_toggle;
    end
    if (write_strobe) begin
      if (access_register == REG_LOOPBACK) loopback <= write_value;
      if (access_register == REG_ADC_ADDRESS) adc_address <= write_value[7:0];
      if (access_register == REG_LIGHT) light <= write_value[2:0];
      if (access_register == REG_DDR_COMMAND) begin
        ddr_command <= write_value[1:0];
        ddr_command_toggle <= !ddr_command_toggle;
      end
      if (access_register == REG_DDR_SEED) ddr_seed <= write_value;
      if (access_register == REG_DDR_CAPTURE_INDEX) ddr_capture_index <= write_value[7:0];
      if (access_register == REG_DDR_BUFFER) begin
        ddr_buffer_enable <= write_value[0];
        ddr_spill_force <= write_value[1];
        ddr_corrupt_request <= write_value[2];
      end
      if (pwm_register && running) begin
        if (pwm_writes_running != 8'hFF) pwm_writes_running <= pwm_writes_running + 8'd1;
        pwm_write_last <= access_register;
      end
      if (access_register == REG_ARM && write_value[0]) armed <= 1'b1;
      if (access_register == REG_TEST_PATTERN) test_pattern <= write_value[0];
      if (access_register == REG_PACK) begin
        pack_enable <= write_value[0];
        pack_short <= write_value[1];
      end
      if (access_register == REG_RATE) rate_code <= write_value[3:0];
      if (access_register == REG_CHANNEL_COUNT) begin
        case (write_value[7:0])
          8'h50: lanes_log2 <= 3'd0;
          8'h00: lanes_log2 <= 3'd1;
          8'h10: lanes_log2 <= 3'd2;
          8'h20: lanes_log2 <= 3'd3;
          default: lanes_log2 <= 3'd4;
        endcase
      end
      if (access_register >= REG_CHANNEL_ORDER_FIRST && access_register <= REG_CHANNEL_ORDER_LAST) begin
        slot_channels[order_index*8 +: 4] <= write_value[3:0];
        slot_channels[order_index*8+4 +: 4] <= write_value[11:8];
      end
      if (access_register == REG_CONTROL) begin
        if (write_value[0]) begin
          running <= 1'b0;
          armed <= 1'b0;
          pack_enable <= 1'b0;
          pack_short <= 1'b0;
        end else if (armed) begin
          running <= 1'b1;
          armed <= 1'b0;
          overflow_seen <= 1'b0;
          memory_error_seen <= 1'b0;
          capture_broken <= 1'b0;
          overflow_reported <= 1'b0;
          pwm_writes_running <= 8'd0;
          starve_longest <= 24'd0;
          starve_total <= 32'd0;
          fifo_highest <= 15'd0;
          overflow_first <= 2'b00;
          starve_at_overflow <= 24'd0;
          fifo_at_overflow <= 15'd0;
          blocks_at_overflow <= 16'd0;
          pattern <= 32'd0;
        end
      end
    end
    case (access_register)
      REG_LOOPBACK: read_value <= loopback;
      REG_ADC_ADDRESS: read_value <= {8'd0, adc_address};
      REG_ADC_VALUE: read_value <= adc_value_sync2;
      REG_ADC_STATE: read_value <= adc_state_sync2;
      REG_ADC_HIGHEST: read_value <= adc_highest_sync2;
      REG_ADC_LOWEST: read_value <= adc_lowest_sync2;
      REG_PACK: read_value <= {14'd0, pack_short, pack_enable};
      REG_DESIGN_ID: read_value <= DESIGN_ID;
      REG_OVERFLOW_FIRST: read_value <= {14'd0, overflow_first};
      REG_STARVE_AT_OVERFLOW: read_value <= starve_at_overflow[23:8];
      REG_FIFO_AT_OVERFLOW: read_value <= {1'b0, fifo_at_overflow};
      REG_BLOCKS_AT_OVERFLOW: read_value <= blocks_at_overflow;
      REG_LIGHT: read_value <= {13'd0, light};
      REG_DDR_COMMAND: read_value <= {13'd0, ddr_status_sync[5:3]};
      REG_DDR_CAPTURE_DQ: read_value <= ddr_capture_word[15:0];
      REG_DDR_CAPTURE_DQS: read_value <= {14'd0, ddr_capture_word[17:16]};
      REG_GOOD_PACKETS: read_value <= good_packets;
      REG_BAD_PACKETS: read_value <= bad_packets;
      REG_BAD_WORDS: read_value <= {13'd0, bad_words};
      REG_BAD_WORD_LOW: read_value <= bad_last_word[15:0];
      REG_BAD_WORD_HIGH: read_value <= bad_last_word[31:16];
      REG_BAD_HEADER_LOW: read_value <= bad_header[15:0];
      REG_BAD_HEADER_HIGH: read_value <= bad_header[31:16];
      REG_BAD_PAYLOAD_LOW: read_value <= bad_payload[15:0];
      REG_BAD_PAYLOAD_HIGH: read_value <= bad_payload[31:16];
      REG_BAD_WINDOW_WORDS: read_value <= {8'd0, bad_window_words};
      REG_BAD_THIRD_LOW: read_value <= bad_third[15:0];
      REG_BAD_THIRD_HIGH: read_value <= bad_third[31:16];
      REG_BAD_FOURTH_LOW: read_value <= bad_fourth[15:0];
      REG_BAD_FOURTH_HIGH: read_value <= bad_fourth[31:16];
      REG_STREAM_STATE: read_value <= {11'd0, overflow_seen, rate_supported_sync[1], capture_broken, stream_fault, running};
      REG_STREAM_BLOCKS: read_value <= stream_blocks;
      REG_STARVE_LONGEST: read_value <= starve_longest[23:8];
      REG_STARVE_TOTAL_LOW: read_value <= starve_total[15:0];
      REG_STARVE_TOTAL_HIGH: read_value <= starve_total[31:16];
      REG_FIFO_HIGHEST: read_value <= {1'b0, fifo_highest};
      REG_FAST_RESTARTS: read_value <= {8'd0, fast_restarts_sync1};
      REG_PWM_WRITES_RUNNING: read_value <= {8'd0, pwm_writes_running};
      REG_PWM_WRITE_LAST: read_value <= pwm_write_last;
      REG_PADS_P: read_value <= pads_p;
      REG_PADS_N: read_value <= pads_n;
      REG_CLOCK_STATE: read_value <= {14'd0, fast_ready_sync[1], locked_sync[1]};
      default: read_value <= 16'd0;
    endcase
  end

endmodule
