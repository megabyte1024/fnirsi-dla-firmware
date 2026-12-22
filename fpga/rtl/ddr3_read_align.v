/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ddr3_read_align (
    input  wire          clk,
    input  wire          clear,
    input  wire          read_half,
    input  wire          read_reverse,
    input  wire [1:0]    valid_shift,
    input  wire [127:0]  dq_in,
    input  wire [1:0]    read_valid,
    output reg           word_valid = 1'b0,
    output reg  [63:0]   word = 64'd0,
    output wire [1:0]    overflow
);

  reg  [127:0] dq_delayed_1 = 128'd0;
  reg  [127:0] dq_delayed_2 = 128'd0;
  reg  [7:0]   valid_history = 8'd0;
  reg  [63:0]  extracted = 64'd0;
  reg  [1:0]   extracted_valid = 2'b00;
  wire [1:0]   lane_ready;
  wire [63:0]  lane_head;
  wire         both_ready = &lane_ready;

  integer pin;

  function [3:0] beats_of(input [7:0] raw, input upper, input reverse);
    reg [3:0] four;
    begin
      four = upper ? raw[7:4] : raw[3:0];
      beats_of = reverse ? {four[0], four[1], four[2], four[3]} : four;
    end
  endfunction

  always @(posedge clk) begin
    dq_delayed_1 <= dq_in;
    dq_delayed_2 <= dq_delayed_1;
    valid_history <= {valid_history[5:0], read_valid};
    for (pin = 0; pin < 16; pin = pin + 1)
      extracted[pin*4 +: 4] <= beats_of(dq_delayed_2[pin*8 +: 8], read_half, read_reverse);
    extracted_valid <= valid_history[valid_shift*2 +: 2];
    word_valid <= both_ready && !clear;
    word <= lane_head;
  end

  genvar lane;
  generate
    for (lane = 0; lane < 2; lane = lane + 1) begin : lane_queue
      reg [31:0] entries [0:7];
      reg [2:0]  write_index = 3'd0;
      reg [2:0]  read_index = 3'd0;
      reg [3:0]  count = 4'd0;
      reg        overflowed = 1'b0;
      wire       take = both_ready;

      assign lane_ready[lane] = count != 4'd0;
      assign lane_head[lane*32 +: 32] = entries[read_index];
      assign overflow[lane] = overflowed;

      always @(posedge clk) begin
        if (clear) begin
          write_index <= 3'd0;
          read_index <= 3'd0;
          count <= 4'd0;
          overflowed <= 1'b0;
        end else begin
          if (extracted_valid[lane]) begin
            entries[write_index] <= extracted[lane*32 +: 32];
            write_index <= write_index + 3'd1;
            if (count == 4'd8) overflowed <= 1'b1;
          end
          if (take) read_index <= read_index + 3'd1;
          count <= count + {3'd0, extracted_valid[lane]} - {3'd0, take};
        end
      end
    end
  endgenerate

endmodule
