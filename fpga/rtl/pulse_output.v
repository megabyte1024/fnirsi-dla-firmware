/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module pulse_output #(
    parameter integer WIDTH = 28,
    parameter [0:0] STARTS_AT_ONCE = 1'b1
) (
    input  wire        write_clk,
    input  wire        write,
    input  wire [1:0]  write_word,
    input  wire [15:0] write_value,
    input  wire        clk,
    output reg         out = 1'b0
);

  localparam [1:0] FIRST_WORD = 2'd0;
  localparam [1:0] LAST_WORD = 2'd3;

  reg  [15:0]       less_two_low_half [0:3];
  reg  [WIDTH-16:0] less_two_high_half [0:3];
  reg               filled_bank = 1'b0;
  reg               active_bank = 1'b0;
  reg  [2:0]        bank_sync = 3'b000;
  reg               started = 1'b0;
  reg               restart = 1'b0;
  reg               high_phase = 1'b0;
  reg  [WIDTH:0]    count = {(WIDTH + 1){1'b0}};

  wire              write_bank = write_word == FIRST_WORD ? !active_bank : filled_bank;
  wire [1:0]        write_phase = {write_bank, write_word[1]};
  wire              last_tick = count[WIDTH];
  wire              no_ticks = last_tick && !count[0];
  wire              next_phase_high = restart || !high_phase;
  wire [1:0]        next_phase = {bank_sync[2], next_phase_high};

  always @(posedge write_clk)
    if (write) begin
      filled_bank <= write_bank;
      if (write_word[0]) less_two_high_half[write_phase] <= write_value[WIDTH-16:0];
      else less_two_low_half[write_phase] <= write_value;
      if (write_word == LAST_WORD) active_bank <= write_bank;
    end

  always @(posedge clk) begin
    bank_sync <= {bank_sync[1:0], active_bank};
    restart <= (STARTS_AT_ONCE || !started) && bank_sync[2] != bank_sync[1];
    if (restart || started && last_tick) begin
      started <= 1'b1;
      high_phase <= next_phase_high;
      count <= {less_two_high_half[next_phase], less_two_low_half[next_phase]};
    end else begin
      count <= count - 1'b1;
    end
    out <= started && high_phase != no_ticks;
  end

endmodule
