/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ddr3_issue (
    input  wire          clk,
    input  wire          run,
    input  wire [1:0]    cs_position,
    input  wire [2:0]    addr_delay,
    input  wire [5:0]    write_delay,
    input  wire [1:0]    dq_skew,
    input  wire [1:0]    dqs_skew,
    input  wire [5:0]    gate_delay,
    input  wire [3:0]    gate_length,
    input  wire          gate_force,
    output wire          event_take,
    input  wire          event_issue,
    input  wire [2:0]    event_code,
    input  wire [2:0]    event_ba,
    input  wire [15:0]   event_addr,
    input  wire          event_odt,
    input  wire          event_write,
    input  wire          event_dqs_only,
    input  wire          event_slow,
    input  wire [127:0]  event_data,
    output reg  [1:0]    cmd_cs_n = 2'b11,
    output reg  [1:0]    cmd_ras_n = 2'b11,
    output reg  [1:0]    cmd_cas_n = 2'b11,
    output reg  [1:0]    cmd_we_n = 2'b11,
    output reg  [1:0]    cmd_odt = 2'b00,
    output reg  [2:0]    cmd_ba = 3'd0,
    output reg  [15:0]   addr = 16'd0,
    output reg  [63:0]   dq_out = 64'd0,
    output wire [7:0]    dm_out,
    output reg  [3:0]    dq_oe = 4'd0,
    output reg  [7:0]    dqs_out = 8'd0,
    output reg  [3:0]    dqs_oe = 4'd0,
    output reg  [3:0]    gate = 4'd0
);

  localparam [2:0] CODE_READ = 3'b101;
  localparam [3:0] FAST_CYCLES = 4'd2;
  localparam [3:0] SLOW_CYCLES = 4'd8;
  localparam [3:0] SLOW_CS_CYCLE = 4'd4;
  localparam integer STREAM_BITS = 76;
  localparam integer COMMAND_BITS = 13;
  localparam integer COMMAND_LATENCY = 6;
  localparam integer EARLY_ADDR_LATENCY = 3;

  reg  [3:0]   cycle_in_period = 4'd0;
  reg  [3:0]   period_cycles = FAST_CYCLES;
  reg  [3:0]   cs_cycle = 4'd0;
  reg          take_now = 1'b0;
  reg          issue_held = 1'b0;
  reg  [2:0]   code_held = 3'b111;
  reg  [2:0]   ba_held = 3'd0;
  reg  [15:0]  addr_held = 16'd0;
  reg          odt_held = 1'b0;
  reg          write_held = 1'b0;
  reg          dqs_only_held = 1'b0;
  reg  [127:0] data_held = 128'd0;
  reg  [127:0] addr_history = 128'd0;
  reg  [COMMAND_BITS*COMMAND_LATENCY-1:0] command_history = {COMMAND_LATENCY{13'h1FE0}};
  reg  [16*EARLY_ADDR_LATENCY-1:0] early_addr_history = {(16*EARLY_ADDR_LATENCY){1'b0}};
  wire         at_cs_cycle = cycle_in_period == cs_cycle;
  wire         cs_now = at_cs_cycle && issue_held;
  wire [COMMAND_BITS-1:0] command_now = {cs_now ? (cs_position[0] ? 2'b01 : 2'b10) : 2'b11, {2{code_held[2]}},
                                         {2{code_held[1]}}, {2{code_held[0]}}, {2{odt_held}}, ba_held};
  wire [COMMAND_BITS-1:0] command_late = command_history[COMMAND_BITS*COMMAND_LATENCY-1 -: COMMAND_BITS];

  reg  [2:0]   burst_stage = 3'd0;
  reg  [1:0]   data_stage = 2'd0;
  reg          trail_stage = 1'b0;
  reg  [63:0]  trail_data = 64'd0;
  reg  [127:0] data_delayed = 128'd0;
  reg  [63:0]  data_high_delayed = 64'd0;
  reg  [63:0]  stream_data = 64'd0;
  reg  [3:0]   stream_dqs = 4'd0;
  reg  [3:0]   stream_dqs_oe = 4'd0;
  reg  [3:0]   stream_dq_oe = 4'd0;
  reg  [STREAM_BITS-1:0] stream_line [0:15];
  reg  [3:0]   stream_index = 4'd0;
  reg  [STREAM_BITS-1:0] stream_late = {STREAM_BITS{1'b0}};
  reg  [STREAM_BITS-1:0] stream_late_previous = {STREAM_BITS{1'b0}};
  reg  [STREAM_BITS-1:0] stream_late_before = {STREAM_BITS{1'b0}};
  reg  [2:0]   dq_shift = 3'd0;
  reg  [2:0]   dqs_shift = 3'd0;

  reg  [17:0]  gate_future = 18'd0;
  reg  [1:0]   gate_line [0:31];
  reg  [4:0]   gate_index = 5'd0;
  reg  [1:0]   gate_late = 2'd0;
  reg          gate_late_high_previous = 1'b0;

  wire         burst_now = at_cs_cycle && (write_held || dqs_only_held);
  wire         read_now = cs_now && code_held == CODE_READ;
  wire         write_lead = burst_now && write_held;
  wire [17:0]  gate_mask = ((18'd1 << gate_length) - 18'd1) << 2;
  wire [3:0]   stream_read = stream_index - write_delay[5:2] - 4'd1;
  wire [4:0]   gate_read = gate_index - gate_delay[5:1] - 5'd1;
  wire [1:0]   gate_shifted = gate_delay[0] ? {gate_late[0], gate_late_high_previous} : gate_late;
  wire [3:0]   dqs_late = slot_shift(stream_late[67:64], stream_late_previous[67:64], stream_late_before[67:64],
                                     dqs_shift);
  wire [3:0]   dqs_oe_late = slot_shift(stream_late[71:68], stream_late_previous[71:68], stream_late_before[71:68],
                                        dqs_shift);
  wire [3:0]   dq_oe_late = slot_shift(stream_late[75:72], stream_late_previous[75:72], stream_late_before[75:72],
                                       dq_shift);

  assign event_take = take_now;
  assign dm_out = 8'd0;

  integer pin;

  function [3:0] slot_shift(input [3:0] current, input [3:0] previous, input [3:0] before, input [2:0] shift);
    reg [11:0] joined;
    begin
      joined = {current, previous, before};
      slot_shift = joined[8 - shift +: 4];
    end
  endfunction

  function [63:0] repeat_slot(input [63:0] word, input [1:0] slot);
    integer bit_pin;
    begin
      for (bit_pin = 0; bit_pin < 16; bit_pin = bit_pin + 1)
        repeat_slot[bit_pin*4 +: 4] = {4{word[{bit_pin[3:0], slot}]}};
    end
  endfunction

  function [1:0] enable_per_clock(input [3:0] slots);
    enable_per_clock = {slots[3] | slots[2], slots[1] | slots[0]};
  endfunction

  always @(posedge clk) begin
    take_now <= run && !take_now && cycle_in_period == period_cycles - 4'd2;
    if (!run) begin
      cycle_in_period <= 4'd0;
      period_cycles <= FAST_CYCLES;
      issue_held <= 1'b0;
      code_held <= 3'b111;
      write_held <= 1'b0;
      dqs_only_held <= 1'b0;
    end else if (event_take) begin
      cycle_in_period <= 4'd0;
      period_cycles <= event_slow ? SLOW_CYCLES : FAST_CYCLES;
      cs_cycle <= (event_slow ? SLOW_CS_CYCLE : 4'd0) + {3'd0, cs_position[1]};
      issue_held <= event_issue;
      code_held <= event_issue ? event_code : 3'b111;
      ba_held <= event_ba;
      addr_held <= event_addr;
      odt_held <= event_odt;
      write_held <= event_issue && event_write;
      dqs_only_held <= event_dqs_only;
      data_held <= event_data;
    end else begin
      cycle_in_period <= cycle_in_period + 4'd1;
    end

    command_history <= {command_history[COMMAND_BITS*(COMMAND_LATENCY-1)-1:0], command_now};
    {cmd_cs_n, cmd_ras_n, cmd_cas_n, cmd_we_n, cmd_odt, cmd_ba} <= command_late;
    early_addr_history <= {early_addr_history[16*(EARLY_ADDR_LATENCY-1)-1:0], addr_held};
    addr_history <= {addr_history[111:0], early_addr_history[16*EARLY_ADDR_LATENCY-1 -: 16]};
    addr <= addr_history[addr_delay*16 +: 16];

    burst_stage <= {burst_stage[1:0], burst_now};
    data_stage <= {data_stage[0], burst_now && write_held};
    data_delayed <= data_held;
    data_high_delayed <= data_delayed[127:64];
    stream_dqs_oe <= (burst_now ? 4'b1100 : 4'b0000) | (burst_stage[0] || burst_stage[1] ? 4'b1111 : 4'b0000) |
                     (burst_stage[2] ? 4'b0011 : 4'b0000);
    stream_dqs <= burst_stage[0] || burst_stage[1] ? 4'b1010 : 4'b0000;
    trail_stage <= data_stage[1];
    trail_data <= repeat_slot(data_high_delayed, 2'd3);
    stream_dq_oe <= data_stage[0] || data_stage[1] || write_lead || trail_stage ? 4'b1111 : 4'b0000;
    stream_data <= data_stage[0] ? data_delayed[63:0] : data_stage[1] ? data_high_delayed :
                   write_lead ? repeat_slot(data_held[63:0], 2'd0) : trail_stage ? trail_data : 64'd0;

    stream_index <= stream_index + 4'd1;
    stream_line[stream_index] <= {stream_dq_oe, stream_dqs_oe, stream_dqs, stream_data};
    stream_late <= stream_line[stream_read];
    stream_late_previous <= stream_late;
    stream_late_before <= stream_late_previous;
    dq_shift <= {1'b0, write_delay[1:0]} + {1'b0, dq_skew};
    dqs_shift <= {1'b0, write_delay[1:0]} + {1'b0, dqs_skew};

    for (pin = 0; pin < 16; pin = pin + 1)
      dq_out[pin*4 +: 4] <= slot_shift(stream_late[pin*4 +: 4], stream_late_previous[pin*4 +: 4],
                                       stream_late_before[pin*4 +: 4], dq_shift);
    dqs_out <= {2{dqs_late}};
    dqs_oe <= {2{enable_per_clock(dqs_oe_late)}};
    dq_oe <= {2{enable_per_clock(dq_oe_late)}};

    gate_future <= {2'b00, gate_future[17:2]} | (read_now ? gate_mask : 18'd0);
    gate_index <= gate_index + 5'd1;
    gate_line[gate_index] <= gate_future[1:0];
    gate_late <= gate_line[gate_read];
    gate_late_high_previous <= gate_late[1];
    gate <= gate_force ? 4'b1111 : {2{gate_shifted}};
  end

endmodule
