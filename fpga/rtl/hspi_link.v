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
    output reg         bus_release = 1'b1,
    output reg  [31:0] bus_out = 32'd0,
    output reg         write_strobe = 1'b0,
    output reg  [14:0] access_register = 15'd0,
    output reg  [15:0] write_value = 16'd0,
    input  wire [15:0] read_value,
    input  wire        stream_enable,
    input  wire        stream_block_ready,
    input  wire        stream_block_flag,
    input  wire        stream_block_memory_flag,
    input  wire [31:0] stream_word,
    output reg         stream_take = 1'b0,
    output reg         stream_block_sent = 1'b0,
    output reg         stream_flag_sent = 1'b0,
    output reg         block_unacknowledged = 1'b0
);

  localparam [3:0] IDLE = 4'd0, RECEIVE = 4'd1, CHECK_PREPARE = 4'd2, CHECK = 4'd3, ACK_REQUEST = 4'd4, ACK_WORD = 4'd5,
                   ACK_END = 4'd6, ACK_RELEASE = 4'd7, SEND_REQUEST = 4'd8, SEND_SETTLE = 4'd9, SEND_DATA = 4'd10,
                   SEND_CRC = 4'd11, SEND_LAST = 4'd12, SEND_END = 4'd13, SEND_RELEASE = 4'd14;
  localparam [31:0] ACK_CODE = 32'h0000_00F0;
  localparam [31:0] CRC_START = 32'hFFFF_FFFF;
  localparam [31:0] FRAME_OF_SAMPLES = 32'h5AC4_03FC;
  localparam [31:0] FRAME_OF_FLAG = 32'h5AC4_0000;
  localparam [1:0] WORDS_ACK = 2'd1, WORDS_REGISTER = 2'd3;
  localparam [2:0] SETTLE_CLOCKS = 3'd7;
  localparam [9:0] LAST_BLOCK_WORD = 10'd1023;

  function [31:0] crc_next(input [31:0] crc_before, input [31:0] word);
    integer bit_index;
    reg [31:0] value;
    begin
      value = crc_before ^ word;
      for (bit_index = 0; bit_index < 32; bit_index = bit_index + 1)
        value = value[0] ? (value >> 1) ^ 32'hEDB8_8320 : value >> 1;
      crc_next = value;
    end
  endfunction

  reg        request_q = 1'b0;
  reg        valid_q = 1'b0;
  reg        ready_q = 1'b0;
  reg [31:0] bus_q = 32'd0;

  reg [3:0]  state = IDLE;
  reg        ack_received = 1'b0;
  reg        command_received = 1'b0;
  reg        read_asked = 1'b0;
  reg [1:0]  words = 2'd0;
  reg        too_long = 1'b0;
  reg [31:0] crc = CRC_START;
  reg [31:0] crc_word /* synthesis syn_preserve = 1 */ = 32'd0;
  reg        reply_due = 1'b0;
  reg        reply_unacknowledged = 1'b0;
  reg [3:0]  reply_sequence = 4'd0;
  reg [3:0]  block_sequence = 4'd0;
  reg        block_flagged = 1'b0;
  reg [2:0]  settle = 3'd0;
  reg [9:0]  data_word = 10'd0;

  wire [31:0] crc_after_word = crc_next(crc, crc_word);
  wire        last_data_word = reply_due || data_word == LAST_BLOCK_WORD;
  wire [31:0] header = reply_due ? {2'b00, reply_sequence, 26'd0} :
                                   {2'b00, block_sequence, stream_block_flag, stream_block_memory_flag, 24'd0};
  wire [31:0] data = reply_due ? {16'd0, read_value} :
                     data_word == 10'd0 ? (block_flagged ? FRAME_OF_FLAG : FRAME_OF_SAMPLES) :
                     stream_take ? stream_word : 32'd0;

  always @(posedge clk) begin
    request_q <= mcu_request;
    valid_q <= mcu_valid;
    ready_q <= mcu_ready;
    bus_q <= bus_in;
    write_strobe <= 1'b0;
    stream_block_sent <= 1'b0;
    stream_flag_sent <= 1'b0;

    case (state)
      IDLE: begin
        crc <= CRC_START;
        words <= 2'd0;
        too_long <= 1'b0;
        if (!stream_enable) begin
          block_unacknowledged <= 1'b0;
          block_sequence <= 4'd0;
        end
        if (request_q) begin
          fpga_ready <= 1'b1;
          state <= RECEIVE;
        end else if (stream_enable && !block_unacknowledged && stream_block_ready) begin
          fpga_request <= 1'b1;
          state <= SEND_REQUEST;
        end
      end

      RECEIVE: begin
        if (valid_q) begin
          if (words != 2'd0) crc <= crc_after_word;
          crc_word <= bus_q;
          if (words == 2'd1) {read_asked, access_register, write_value} <= bus_q;
          if (words == WORDS_REGISTER) too_long <= 1'b1;
          else words <= words + 2'd1;
        end
        if (!request_q) begin
          fpga_ready <= 1'b0;
          state <= CHECK_PREPARE;
        end
      end

      CHECK_PREPARE: begin
        ack_received <= !too_long && words == WORDS_ACK && crc_word[7:0] == ACK_CODE[7:0];
        command_received <= !too_long && words == WORDS_REGISTER && ~crc == crc_word;
        state <= CHECK;
      end

      CHECK: begin
        state <= IDLE;
        if (ack_received) begin
          if (reply_unacknowledged) begin
            reply_unacknowledged <= 1'b0;
            reply_sequence <= reply_sequence + 4'd1;
          end else if (block_unacknowledged) begin
            block_unacknowledged <= 1'b0;
            block_sequence <= block_sequence + 4'd1;
          end
        end else if (command_received) begin
          reply_due <= read_asked;
          write_strobe <= !read_asked;
          if (reply_unacknowledged) begin
            reply_unacknowledged <= 1'b0;
            reply_sequence <= 4'd0;
          end
          fpga_request <= 1'b1;
          state <= ACK_REQUEST;
        end
      end

      ACK_REQUEST:
        if (ready_q) begin
          bus_release <= 1'b0;
          bus_out <= ACK_CODE;
          fpga_valid <= 1'b1;
          state <= ACK_WORD;
        end

      ACK_WORD: begin
        fpga_valid <= 1'b0;
        state <= ACK_END;
      end

      ACK_END: begin
        bus_release <= 1'b1;
        fpga_request <= 1'b0;
        state <= ACK_RELEASE;
      end

      ACK_RELEASE:
        if (!ready_q) begin
          fpga_request <= reply_due;
          state <= reply_due ? SEND_REQUEST : IDLE;
        end

      SEND_REQUEST:
        if (ready_q) begin
          settle <= SETTLE_CLOCKS;
          state <= SEND_SETTLE;
        end else if (request_q && !reply_due) begin
          fpga_request <= 1'b0;
          state <= IDLE;
        end

      SEND_SETTLE:
        if (settle == 3'd0) begin
          bus_release <= 1'b0;
          bus_out <= header;
          crc_word <= header;
          crc <= CRC_START;
          block_flagged <= stream_block_flag || stream_block_memory_flag;
          data_word <= 10'd0;
          fpga_valid <= 1'b1;
          state <= SEND_DATA;
        end else begin
          settle <= settle - 3'd1;
        end

      SEND_DATA: begin
        bus_out <= data;
        crc_word <= data;
        crc <= crc_after_word;
        data_word <= data_word + 10'd1;
        stream_take <= !last_data_word && !block_flagged;
        if (last_data_word) state <= SEND_CRC;
      end

      SEND_CRC: begin
        bus_out <= ~crc_after_word;
        state <= SEND_LAST;
      end

      SEND_LAST: begin
        fpga_valid <= 1'b0;
        state <= SEND_END;
      end

      SEND_END: begin
        bus_release <= 1'b1;
        fpga_request <= 1'b0;
        reply_due <= 1'b0;
        reply_unacknowledged <= reply_due;
        if (!reply_due) begin
          block_unacknowledged <= 1'b1;
          stream_block_sent <= 1'b1;
          stream_flag_sent <= block_flagged;
        end
        state <= SEND_RELEASE;
      end

      SEND_RELEASE:
        if (!ready_q) state <= IDLE;

      default: state <= IDLE;
    endcase
  end

endmodule
