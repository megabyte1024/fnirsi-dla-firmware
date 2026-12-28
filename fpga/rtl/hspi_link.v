/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module hspi_link (
    input  wire        clk,
    input  wire        mcu_request,
    input  wire        mcu_valid,
    input  wire        mcu_ready,
    input  wire [31:0] bus_in,
    output reg         fpga_ready = 1'b0,
    output reg         fpga_request = 1'b0,
    output reg         fpga_valid = 1'b0,
    output reg         bus_drive = 1'b0,
    output reg  [31:0] bus_out = 32'd0,
    output reg         write_strobe = 1'b0,
    output reg  [15:0] access_register = 16'd0,
    output reg  [15:0] write_value = 16'd0,
    input  wire [15:0] read_value,
    input  wire        stream_enable,
    input  wire        stream_block_ready,
    input  wire        stream_block_flag,
    input  wire        stream_block_memory_flag,
    input  wire [10:0] stream_block_words,
    input  wire [31:0] stream_word,
    output wire        stream_take,
    output reg         stream_block_sent = 1'b0,
    output reg         stream_flag_sent = 1'b0,
    output reg         stream_fault = 1'b0,
    output reg  [15:0] stream_blocks = 16'd0,
    output reg  [15:0] blocks_sent = 16'd0,
    output reg  [15:0] stray_acks = 16'd0,
    output wire        link_idle,
    output reg  [15:0] good_packets = 16'd0,
    output reg  [15:0] bad_packets = 16'd0,
    output reg  [2:0]  bad_words = 3'd0,
    output reg  [31:0] bad_last_word = 32'd0,
    output reg  [31:0] bad_header = 32'd0,
    output reg  [31:0] bad_payload = 32'd0,
    output reg  [7:0]  bad_window_words = 8'd0,
    output reg  [31:0] bad_third = 32'd0,
    output reg  [31:0] bad_fourth = 32'd0
);

  localparam [4:0] IDLE = 5'd0, RECEIVE = 5'd1, CHECK = 5'd2, ACK_REQUEST = 5'd3, ACK_WORD = 5'd4, ACK_END = 5'd5,
                   ACK_RELEASE = 5'd6, REPLY_REQUEST = 5'd7, REPLY_SETTLE = 5'd8, REPLY_HEADER = 5'd9,
                   REPLY_DATA = 5'd10, REPLY_CRC = 5'd11, REPLY_END = 5'd12, REPLY_RELEASE = 5'd13,
                   SEND_REQUEST = 5'd14, SEND_SETTLE = 5'd15, SEND_DATA = 5'd16, SEND_CRC = 5'd17, SEND_LAST = 5'd18,
                   SEND_END = 5'd19, SEND_RELEASE = 5'd20, CHECK_PREPARE = 5'd21;
  localparam [31:0] ACK_CODE = 32'h0000_00F0;
  localparam [31:0] CRC_START = 32'hFFFF_FFFF;
  localparam [1:0] WORDS_ACK = 2'd1, WORDS_REGISTER = 2'd3;
  localparam [2:0] SETTLE_CLOCKS = 3'd7;
  localparam [9:0] LAST_BLOCK_WORD = 10'd1023;
  localparam [19:0] ACK_TIMEOUT_CLOCKS = 20'hFFFFF;
  localparam [15:0] ORDERED_MARK = 16'h5AC4;

  function [31:0] crc_next(input [31:0] crc, input [31:0] word);
    integer bit_index;
    reg [31:0] value;
    begin
      value = crc ^ word;
      for (bit_index = 0; bit_index < 32; bit_index = bit_index + 1)
        value = value[0] ? (value >> 1) ^ 32'hEDB8_8320 : value >> 1;
      crc_next = value;
    end
  endfunction

  reg        request_q = 1'b0;
  reg        valid_q = 1'b0;
  reg        ready_q = 1'b0;
  reg [31:0] bus_q = 32'd0;

  reg [4:0]  state = IDLE;
  reg        ack_received = 1'b0;
  reg        register_received = 1'b0;
  reg [31:0] crc = CRC_START;
  reg [31:0] tx_crc = CRC_START;
  reg [31:0] tx_word /* synthesis syn_preserve = 1 */ = 32'd0;
  reg [31:0] previous = 32'd0;
  reg [31:0] header = 32'd0;
  reg [31:0] payload = 32'd0;
  reg [1:0]  words = 2'd0;
  reg [7:0]  window_words = 8'd0;
  reg [31:0] third = 32'd0;
  reg [31:0] fourth = 32'd0;
  reg        too_long = 1'b0;
  reg        read_pending = 1'b0;
  reg        reply_unacknowledged = 1'b0;
  reg [3:0]  sequence = 4'd0;
  reg [2:0]  settle = 3'd0;
  reg [3:0]  block_sequence = 4'd0;
  reg        block_unacknowledged = 1'b0;
  reg [19:0] ack_wait = 20'd0;
  reg [9:0]  block_word = 10'd0;
  reg        block_flagged = 1'b0;
  reg [10:0] block_real_words = 11'd0;
  reg        take_now = 1'b0;

  wire [31:0] reply_header = {2'b00, sequence, 26'd0};
  wire [31:0] reply_word = {16'd0, read_value};
  wire [31:0] block_header = {2'b00, block_sequence, stream_block_flag, stream_block_memory_flag, 24'd0};
  wire        may_send = stream_enable && !stream_fault && !block_unacknowledged && stream_block_ready;

  wire [31:0] tx_crc_next = crc_next(tx_crc, tx_word);
  wire [31:0] stream_bus_word = block_word == 10'd0 ? {ORDERED_MARK, 5'd0, block_real_words} :
                                take_now ? stream_word : 32'd0;

  assign stream_take = take_now;
  assign link_idle = state == IDLE && !block_unacknowledged;

  always @(posedge clk) begin
    request_q <= mcu_request;
    valid_q <= mcu_valid;
    ready_q <= mcu_ready;
    bus_q <= bus_in;
    write_strobe <= 1'b0;
    stream_block_sent <= 1'b0;
    stream_flag_sent <= 1'b0;

    if (!stream_enable && state == IDLE) begin
      block_sequence <= 4'd0;
      block_unacknowledged <= 1'b0;
      stream_fault <= 1'b0;
      ack_wait <= 20'd0;
    end

    case (state)
      IDLE: begin
        crc <= CRC_START;
        words <= 2'd0;
        window_words <= 8'd0;
        too_long <= 1'b0;
        if (request_q) begin
          fpga_ready <= 1'b1;
          state <= RECEIVE;
        end else if (may_send) begin
          fpga_request <= 1'b1;
          state <= SEND_REQUEST;
        end else if (stream_enable && block_unacknowledged) begin
          ack_wait <= ack_wait + 20'd1;
          if (ack_wait == ACK_TIMEOUT_CLOCKS) begin
            stream_fault <= 1'b1;
            block_unacknowledged <= 1'b0;
          end
        end
      end

      RECEIVE: begin
        if (valid_q) begin
          if (window_words != 8'hFF) window_words <= window_words + 8'd1;
          if (window_words == 8'd2) third <= bus_q;
          if (window_words == 8'd3) fourth <= bus_q;
          if (words != 2'd0) crc <= crc_next(crc, previous);
          previous <= bus_q;
          if (words == 2'd0) header <= bus_q;
          if (words == 2'd1) payload <= bus_q;
          if (words == WORDS_REGISTER) too_long <= 1'b1;
          else words <= words + 2'd1;
        end
        if (!request_q) begin
          fpga_ready <= 1'b0;
          state <= CHECK_PREPARE;
        end
      end

      CHECK_PREPARE: begin
        ack_received <= !too_long && words == WORDS_ACK && previous[7:0] == ACK_CODE[7:0];
        register_received <= !too_long && words == WORDS_REGISTER && ~crc == previous;
        state <= CHECK;
      end

      CHECK: begin
        if (ack_received) begin
          if (block_unacknowledged) begin
            block_unacknowledged <= 1'b0;
            block_sequence <= block_sequence + 4'd1;
            ack_wait <= 20'd0;
            stream_blocks <= stream_blocks + 16'd1;
          end else if (reply_unacknowledged) begin
            reply_unacknowledged <= 1'b0;
            sequence <= sequence + 4'd1;
          end else begin
            stray_acks <= stray_acks + 16'd1;
          end
          state <= IDLE;
        end else if (register_received) begin
          good_packets <= good_packets + 16'd1;
          access_register <= payload[31:16];
          write_value <= payload[15:0];
          read_pending <= header[0];
          write_strobe <= !header[0];
          if (reply_unacknowledged) begin
            reply_unacknowledged <= 1'b0;
            sequence <= 4'd0;
          end
          fpga_request <= 1'b1;
          state <= ACK_REQUEST;
        end else begin
          bad_packets <= bad_packets + 16'd1;
          bad_words <= {too_long, words};
          bad_last_word <= previous;
          bad_header <= header;
          bad_payload <= payload;
          bad_window_words <= window_words;
          bad_third <= third;
          bad_fourth <= fourth;
          state <= IDLE;
        end
      end

      ACK_REQUEST:
        if (ready_q) begin
          bus_drive <= 1'b1;
          bus_out <= ACK_CODE;
          fpga_valid <= 1'b1;
          state <= ACK_WORD;
        end

      ACK_WORD: begin
        fpga_valid <= 1'b0;
        state <= ACK_END;
      end

      ACK_END: begin
        bus_drive <= 1'b0;
        fpga_request <= 1'b0;
        state <= ACK_RELEASE;
      end

      ACK_RELEASE:
        if (!ready_q) begin
          if (read_pending) begin
            read_pending <= 1'b0;
            fpga_request <= 1'b1;
            state <= REPLY_REQUEST;
          end else begin
            state <= IDLE;
          end
        end

      REPLY_REQUEST:
        if (ready_q) begin
          settle <= SETTLE_CLOCKS;
          state <= REPLY_SETTLE;
        end

      REPLY_SETTLE:
        if (settle == 3'd0) begin
          bus_drive <= 1'b1;
          bus_out <= reply_header;
          tx_word <= reply_header;
          fpga_valid <= 1'b1;
          tx_crc <= CRC_START;
          state <= REPLY_HEADER;
        end else begin
          settle <= settle - 3'd1;
        end

      REPLY_HEADER: begin
        bus_out <= reply_word;
        tx_word <= reply_word;
        tx_crc <= tx_crc_next;
        state <= REPLY_DATA;
      end

      REPLY_DATA: begin
        bus_out <= ~tx_crc_next;
        state <= REPLY_CRC;
      end

      REPLY_CRC: begin
        fpga_valid <= 1'b0;
        state <= REPLY_END;
      end

      REPLY_END: begin
        bus_drive <= 1'b0;
        fpga_request <= 1'b0;
        reply_unacknowledged <= 1'b1;
        state <= REPLY_RELEASE;
      end

      REPLY_RELEASE:
        if (!ready_q) state <= IDLE;

      SEND_REQUEST:
        if (ready_q) begin
          settle <= SETTLE_CLOCKS;
          state <= SEND_SETTLE;
        end else if (request_q) begin
          fpga_request <= 1'b0;
          state <= IDLE;
        end

      SEND_SETTLE:
        if (settle == 3'd0) begin
          bus_drive <= 1'b1;
          bus_out <= block_header;
          tx_word <= block_header;
          block_flagged <= stream_block_flag || stream_block_memory_flag;
          block_real_words <= stream_block_words;
          take_now <= 1'b0;
          fpga_valid <= 1'b1;
          tx_crc <= CRC_START;
          block_word <= 10'd0;
          state <= SEND_DATA;
        end else begin
          settle <= settle - 3'd1;
        end

      SEND_DATA: begin
        bus_out <= stream_bus_word;
        tx_word <= stream_bus_word;
        tx_crc <= tx_crc_next;
        block_word <= block_word + 10'd1;
        take_now <= block_word != LAST_BLOCK_WORD && !block_flagged;
        if (block_word == LAST_BLOCK_WORD) state <= SEND_CRC;
      end

      SEND_CRC: begin
        bus_out <= ~tx_crc_next;
        state <= SEND_LAST;
      end

      SEND_LAST: begin
        fpga_valid <= 1'b0;
        state <= SEND_END;
      end

      SEND_END: begin
        bus_drive <= 1'b0;
        fpga_request <= 1'b0;
        block_unacknowledged <= 1'b1;
        stream_block_sent <= 1'b1;
        blocks_sent <= blocks_sent + 16'd1;
        stream_flag_sent <= block_flagged;
        ack_wait <= 20'd0;
        state <= SEND_RELEASE;
      end

      SEND_RELEASE:
        if (!ready_q) state <= IDLE;

      default: state <= IDLE;
    endcase
  end

endmodule
