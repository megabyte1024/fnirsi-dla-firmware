/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module dla_top #(
    parameter integer CHANNELS = 16,
    parameter integer RING_BLOCKS = 131072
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
  localparam [15:0] DESIGN_ID_DLA16 = 16'd16012;
  localparam [15:0] DESIGN_ID_DLA32 = 16'd32012;
  localparam [15:0] DESIGN_ID = CHANNELS == 32 ? DESIGN_ID_DLA32 : DESIGN_ID_DLA16;
  localparam [14:0] REG_SPACING = 15'h000A;
  localparam [14:0] REG_CONTROL = 15'h000B;
  localparam [14:0] REG_LANES = 15'h0019;
  localparam [10:0] CHANNEL_ORDER_REGISTERS = 11'h002;
  localparam [14:0] REG_LIGHT = 15'h0042;
  localparam [14:0] REG_MEMORY_STATE = 15'h00C0;
  localparam [14:0] REG_REWIND_LOW = 15'h00C7;
  localparam [14:0] REG_REWIND_HIGH = 15'h00C8;
  localparam [14:0] REG_KEPT_BLOCKS = 15'h00D1;
  localparam [14:0] REG_ADC_ADDRESS = 15'h00D8;
  localparam [14:0] REG_ADC_VALUE = 15'h00D9;
  localparam [14:0] REG_DESIGN_ID = 15'h00E1;
  localparam [14:0] REG_GLITCH_WIDTH = 15'h00E2;
  localparam [14:0] REG_UNFILTERED_INPUTS = 15'h00E3;
  localparam [14:0] REG_UNFILTERED_INPUTS_HIGH = 15'h00E4;
  localparam [14:0] REG_STREAM_STATE = 15'h00F5;
  localparam [2:0]  BLOCKS_IN_FLIGHT = 3'd1;
  localparam [2:0]  LIGHT_RED = 3'b110;
  localparam [15:0] ADC_ADDRESS_OF_DIE_TEMPERATURE = 16'h0018;
  localparam [12:0] OUTPUT_REGISTERS_FIRST = 13'h0060 >> 2;
  localparam integer OUTPUTS = 6;
  localparam integer GENERATORS = 4;
  localparam integer GENERATOR_WIDTH = 28;
  localparam integer THRESHOLD_WIDTH = 16;

  wire        clk_200m;
  wire        clk_ref;
  wire        pll_locked;
  wire        rclk;
  wire [CHANNELS*8-1:0] fast_samples;
  wire [CHANNELS*8-1:0] filtered_samples;
  wire        fast_ready;

  wire        bus_release;
  wire [31:0] bus_out;
  wire        write_strobe;
  wire [14:0] access_register;
  wire [15:0] write_value;
  wire        stream_take;
  wire        stream_block_sent;
  wire        stream_flag_sent;
  wire        block_unacknowledged;
  wire        block_sent = stream_block_sent && !stream_flag_sent;

  wire [15:0] capture_pair;
  wire        capture_pair_valid;
  reg  [2:0]  capture_run_sync = 3'b000;
  wire        capture_overflow;
  wire        capturing;
  wire        writer_busy;
  wire        block_stored_toggle;
  wire        block_freed_toggle;
  wire        write_address_valid;
  wire        write_address_ready;
  wire [20:0] write_group;
  wire        write_urgent;
  wire        write_line_valid;
  wire        write_line_ready;
  wire        write_line_last;
  wire [127:0] write_line;
  wire        group_written;
  wire        read_address_valid;
  wire        read_address_ready;
  wire [17:0] read_half_block;
  wire        read_beat_valid;
  wire [63:0] read_beat;
  wire [6:0]  setting_index;
  wire [44:0] setting;
  wire        memory_ready;
  wire        memory_failed;
  wire [31:0] stream_word;
  wire        block_available;
  wire        rewind_pending;

  reg         running = 1'b0;
  reg  [9:0]  spacing = 10'd0;
  reg  [2:0]  lanes_log2 = 3'd0;
  reg  [9:0]  glitch_width = 10'd0;
  reg  [31:0] unfiltered_inputs = 32'd0;
  reg  [2:0]  credit_sync = 3'b000;
  reg  [2:0]  credits = BLOCKS_IN_FLIGHT;
  wire        credit_edge = credit_sync[2] ^ credit_sync[1];
  reg  [15:0] kept_blocks = 16'd0;
  reg  [15:0] rewind_low = 16'd0;
  wire        rewind = write_strobe && access_register == REG_REWIND_HIGH;
  reg  [1:0]  memory_ready_sync = 2'b00;
  reg  [1:0]  memory_failed_sync = 2'b00;
  reg         memory_lost = 1'b0;
  reg  [1:0]  overflow_sync = 2'b00;
  reg  [1:0]  fast_ready_sync = 2'b00;
  reg         overflow_seen = 1'b0;
  reg         flag_reported = 1'b0;
  reg         capture_broken = 1'b0;
  wire        memory_fault = memory_failed_sync[1] || memory_lost;
  wire        block_flagged = overflow_seen || memory_fault;

  wire [15:0] adc_value;
  reg  [15:0] adc_value_sync1 = 16'd0;
  reg  [15:0] adc_value_sync2 = 16'd0;

  reg  [2:0]  light = LIGHT_RED;
  reg  [15:0] read_value = 16'd0;
  reg  [7:0]  read_address = 8'd0;
  reg         read_page_zero = 1'b1;

  wire [OUTPUTS-1:0] output_level;

  pll #(.INPUT_MHZ(50.0), .MULTIPLY(20), .DIVIDE_0(5), .DIVIDE_1(10)) u_clock (
      .clk_in(clk_50m_in),
      .hold_0(1'b0),
      .clk_0(clk_200m),
      .clk_1(clk_ref),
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
      .spacing(spacing),
      .lanes_log2(lanes_log2),
      .order_clk(hspi_clk_in),
      .order_write(write_strobe && access_register[14:4] == CHANNEL_ORDER_REGISTERS),
      .order_pair(access_register[3:0]),
      .order_channels({write_value[8 +: CHANNEL_BITS], write_value[0 +: CHANNEL_BITS]}),
      .samples(filtered_samples),
      .pair(capture_pair),
      .pair_valid(capture_pair_valid)
  );

  always @(posedge rclk) capture_run_sync <= {capture_run_sync[1:0], capturing && fast_ready};

  ring_writer #(.RING_BLOCKS(RING_BLOCKS)) u_writer (
      .clk(rclk),
      .run(capture_run_sync[2]),
      .busy(writer_busy),
      .overflow(capture_overflow),
      .pair(capture_pair),
      .pair_valid(capture_pair_valid),
      .block_stored_toggle(block_stored_toggle),
      .block_freed_toggle(block_freed_toggle),
      .address_valid(write_address_valid),
      .address_ready(write_address_ready),
      .address_group(write_group),
      .urgent(write_urgent),
      .line_valid(write_line_valid),
      .line_ready(write_line_ready),
      .line_last(write_line_last),
      .line(write_line),
      .group_written(group_written)
  );

  ddr3_settings u_settings (.clk(clk_ref), .index(setting_index), .setting(setting));

  ddr3_memory u_memory (
      .clk_ref(clk_ref),
      .ref_locked(pll_locked),
      .setting_index(setting_index),
      .setting(setting),
      .register_done(),
      .register_value(),
      .ready(memory_ready),
      .failed(memory_failed),
      .status(),
      .dll_step(),
      .clk_io_address(),
      .write_clk(rclk),
      .write_address_valid(write_address_valid),
      .write_address_ready(write_address_ready),
      .write_group(write_group),
      .write_urgent(write_urgent),
      .write_valid(write_line_valid),
      .write_ready(write_line_ready),
      .write_last(write_line_last),
      .write_line(write_line),
      .group_written(group_written),
      .read_clk(hspi_clk_in),
      .read_address_valid(read_address_valid),
      .read_address_ready(read_address_ready),
      .read_half_block(read_half_block),
      .read_valid(read_beat_valid),
      .read_last(),
      .read_word(read_beat),
      .ddr_reset_n(ddr_reset_n),
      .ddr_ck_n(ddr_ck_n),
      .ddr_dqs_n(ddr_dqs_n),
      .pins({ddr_addr[15:8], ddr_cke, ddr_addr[7:0], ddr_dm[1], ddr_dq[15:11], ddr_dqs_p[1], ddr_dq[10:8], ddr_cs_n,
             ddr_ras_n, ddr_cas_n, ddr_ba, ddr_we_n, ddr_odt, ddr_ck_p, ddr_dq[7:5], ddr_dqs_p[0], ddr_dq[4:0],
             ddr_dm[0]})
  );

  ring_reader #(.RING_BLOCKS(RING_BLOCKS)) u_reader (
      .clk(hspi_clk_in),
      .running(running),
      .memory_ready(memory_ready_sync[1]),
      .writer_busy(writer_busy),
      .capturing(capturing),
      .block_stored_toggle(block_stored_toggle),
      .block_freed_toggle(block_freed_toggle),
      .kept_blocks(kept_blocks),
      .rewind(rewind),
      .rewind_target({write_value[1:0], rewind_low}),
      .rewind_pending(rewind_pending),
      .block_available(block_available),
      .block_sent(block_sent),
      .word_take(stream_take),
      .word(stream_word),
      .address_valid(read_address_valid),
      .address_ready(read_address_ready),
      .address_half_block(read_half_block),
      .beat_valid(read_beat_valid),
      .beat(read_beat)
  );

  genvar output_number;
  generate
    for (output_number = 0; output_number < OUTPUTS; output_number = output_number + 1) begin : pulse_channel
      pulse_output #(
          .WIDTH(output_number < GENERATORS ? GENERATOR_WIDTH : THRESHOLD_WIDTH),
          .STARTS_AT_ONCE(output_number < GENERATORS)
      ) u_output (
          .write_clk(hspi_clk_in),
          .write(write_strobe && access_register[14:2] == OUTPUT_REGISTERS_FIRST + output_number),
          .write_word(access_register[1:0]),
          .write_value(write_value),
          .clk(clk_200m),
          .out(output_level[output_number])
      );
    end
    for (output_number = 0; output_number < GENERATORS; output_number = output_number + 1) begin : generator_pin
      GTP_ODDR_E2 #(.GRS_EN("TRUE")) u_pin (
          .Q(pwm_out[output_number]),
          .TQ(),
          .D0(output_level[output_number]),
          .D1(output_level[output_number]),
          .T(1'b0),
          .CLK(clk_200m),
          .RS(1'b0)
      );
    end
  endgenerate

  assign {threshold_sign, threshold_level} = output_level[OUTPUTS-1:GENERATORS];

  adc_monitor u_adc_monitor (.clk(clk_ref), .value(adc_value));

  assign {led_blue_n, led_green_n, led_red_n} = light;

  GTP_ODDR_E2 #(.GRS_EN("TRUE")) u_clk_out (
      .Q(hspi_clk_out),
      .TQ(),
      .D0(1'b0),
      .D1(1'b1),
      .T(1'b0),
      .CLK(hspi_clk_in),
      .RS(1'b0)
  );

  assign hspi_data = bus_release ? 32'bz : bus_out;

  hspi_link u_link (
      .clk(hspi_clk_in),
      .mcu_request(hspi_request_in),
      .mcu_valid(hspi_valid_in),
      .mcu_ready(hspi_ready_in),
      .bus_in(hspi_data),
      .fpga_ready(hspi_ready_out),
      .fpga_request(hspi_request_out),
      .fpga_valid(hspi_valid_out),
      .bus_release(bus_release),
      .bus_out(bus_out),
      .write_strobe(write_strobe),
      .access_register(access_register),
      .write_value(write_value),
      .read_value(read_value),
      .stream_enable(running),
      .stream_block_ready(credits != 3'd0 && !flag_reported && (block_flagged || block_available)),
      .stream_block_flag(overflow_seen),
      .stream_block_memory_flag(memory_fault),
      .stream_word(stream_word),
      .stream_take(stream_take),
      .stream_block_sent(stream_block_sent),
      .stream_flag_sent(stream_flag_sent),
      .block_unacknowledged(block_unacknowledged)
  );

  always @(posedge hspi_clk_in) begin
    credit_sync <= {credit_sync[1:0], mcu_credit_in};
    overflow_sync <= {overflow_sync[0], capture_overflow};
    memory_ready_sync <= {memory_ready_sync[0], memory_ready};
    memory_failed_sync <= {memory_failed_sync[0], memory_failed};
    fast_ready_sync <= {fast_ready_sync[0], fast_ready};
    if (overflow_sync[1] || capture_broken) overflow_seen <= 1'b1;
    if (capturing && !memory_ready_sync[1]) memory_lost <= 1'b1;
    if (stream_flag_sent) flag_reported <= 1'b1;
    if (running && !fast_ready_sync[1]) capture_broken <= 1'b1;
    if (!running) credits <= BLOCKS_IN_FLIGHT;
    else if (credit_edge && !stream_block_sent) credits <= credits + 3'd1;
    else if (!credit_edge && stream_block_sent) credits <= credits - 3'd1;

    adc_value_sync1 <= adc_value;
    adc_value_sync2 <= adc_value_sync1;

    if (write_strobe) begin
      if (access_register == REG_LIGHT) light <= write_value[2:0];
      if (access_register == REG_GLITCH_WIDTH) glitch_width <= write_value[9:0];
      if (access_register == REG_UNFILTERED_INPUTS) unfiltered_inputs[15:0] <= write_value;
      if (access_register == REG_UNFILTERED_INPUTS_HIGH && CHANNELS == 32) unfiltered_inputs[31:16] <= write_value;
      if (access_register == REG_KEPT_BLOCKS) kept_blocks <= write_value;
      if (access_register == REG_REWIND_LOW) rewind_low <= write_value;
      if (access_register == REG_SPACING) spacing <= write_value[9:0];
      if (access_register == REG_LANES) lanes_log2 <= write_value[2:0];
      if (access_register == REG_CONTROL) begin
        running <= !write_value[0];
        if (!running && !write_value[0]) begin
          overflow_seen <= 1'b0;
          capture_broken <= 1'b0;
          flag_reported <= 1'b0;
        end
      end
    end

    read_address <= access_register[7:0];
    read_page_zero <= access_register[14:8] == 7'd0;
    if (!read_page_zero) read_value <= 16'd0;
    else case (read_address)
      REG_MEMORY_STATE[7:0]: read_value <= {10'd0, rewind_pending, memory_lost, overflow_seen,
                                            !memory_ready_sync[1] && !memory_failed_sync[1], memory_failed_sync[1],
                                            memory_ready_sync[1]};
      REG_KEPT_BLOCKS[7:0]: read_value <= kept_blocks;
      REG_ADC_ADDRESS[7:0]: read_value <= ADC_ADDRESS_OF_DIE_TEMPERATURE;
      REG_ADC_VALUE[7:0]: read_value <= adc_value_sync2;
      REG_DESIGN_ID[7:0]: read_value <= DESIGN_ID;
      REG_GLITCH_WIDTH[7:0]: read_value <= {6'd0, glitch_width};
      REG_UNFILTERED_INPUTS[7:0]: read_value <= unfiltered_inputs[15:0];
      REG_UNFILTERED_INPUTS_HIGH[7:0]: read_value <= unfiltered_inputs[31:16];
      REG_LIGHT[7:0]: read_value <= {13'd0, light};
      REG_STREAM_STATE[7:0]: read_value <= {11'd0, overflow_seen, 1'b0, capture_broken, block_unacknowledged, running};
      default: read_value <= 16'd0;
    endcase
  end

endmodule
