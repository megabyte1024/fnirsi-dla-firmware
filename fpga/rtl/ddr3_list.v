/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ddr3_list (
    input  wire          clk,
    input  wire          start,
    output reg           busy = 1'b0,
    output reg           done_toggle = 1'b0,
    output reg  [6:0]    entry_index = 7'd0,
    input  wire [63:0]   entry,
    input  wire [511:0]  bursts,
    input  wire          event_take,
    output reg           event_issue = 1'b0,
    output reg  [2:0]    event_code = 3'b111,
    output reg  [2:0]    event_ba = 3'd0,
    output reg  [15:0]   event_addr = 16'd0,
    output reg           event_odt = 1'b0,
    output reg           event_write = 1'b0,
    output reg           event_dqs_only = 1'b0,
    output reg           event_slow = 1'b0,
    output reg  [127:0]  event_data = 128'd0,
    output reg           cke = 1'b0,
    output reg           reset_n = 1'b0,
    output reg           capture_start = 1'b0
);

  localparam [23:0] FETCH_PERIODS = 24'd2;

  reg  [23:0] wait_periods = 24'd0;
  reg         waiting = 1'b0;
  reg         odt_level = 1'b0;
  reg         finishing = 1'b0;
  reg         fresh = 1'b0;
  reg         entry_ready_q = 1'b0;
  reg         capture_q = 1'b0;
  reg         cke_q = 1'b0;
  reg         reset_n_q = 1'b0;
  reg         last_q = 1'b0;
  reg  [23:0] wait_q = 24'd0;

  wire        entry_ready = busy && !finishing && !waiting;
  wire [127:0] burst_beats = bursts[entry[31:30]*128 +: 128];
  wire [127:0] burst_data;
  wire        take = event_take && fresh && busy;

  genvar pin;
  genvar beat;
  generate
    for (beat = 0; beat < 8; beat = beat + 1) begin : beat_lane
      for (pin = 0; pin < 16; pin = pin + 1) begin : pin_lane
        assign burst_data[(beat / 4) * 64 + pin * 4 + beat % 4] = burst_beats[beat * 16 + pin];
      end
    end
  endgenerate

  always @(posedge clk) begin
    event_issue <= entry_ready && entry[22];
    event_code <= entry_ready ? entry[21:19] : 3'b111;
    event_ba <= entry_ready ? entry[18:16] : 3'd0;
    event_addr <= entry_ready ? entry[15:0] : 16'd0;
    event_odt <= entry_ready ? entry[25] : odt_level;
    event_write <= entry_ready && entry[26];
    event_dqs_only <= entry_ready && entry[27];
    event_slow <= entry_ready && entry[29];
    event_data <= burst_data;
    entry_ready_q <= entry_ready;
    capture_q <= entry[28];
    cke_q <= entry[23];
    reset_n_q <= entry[24];
    last_q <= entry[63];
    wait_q <= entry[55:32];
    fresh <= !(start || take);
  end

  always @(posedge clk) begin
    capture_start <= 1'b0;
    if (start) begin
      busy <= 1'b1;
      finishing <= 1'b0;
      entry_index <= 7'd0;
      wait_periods <= FETCH_PERIODS;
      waiting <= 1'b1;
    end else if (take) begin
      if (entry_ready_q) begin
        cke <= cke_q;
        reset_n <= reset_n_q;
        odt_level <= event_odt;
        capture_start <= capture_q;
        wait_periods <= wait_q == 24'd0 ? 24'd1 : wait_q;
        waiting <= 1'b1;
        entry_index <= entry_index + 7'd1;
        finishing <= last_q;
      end else if (waiting) begin
        wait_periods <= wait_periods - 24'd1;
        waiting <= wait_periods != 24'd1;
      end else if (finishing) begin
        busy <= 1'b0;
        done_toggle <= ~done_toggle;
      end
    end
  end

endmodule
