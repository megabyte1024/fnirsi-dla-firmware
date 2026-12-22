/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module adc_monitor (
    input  wire        clk,
    input  wire [7:0]  address,
    output reg  [15:0] value = 16'd0,
    output reg  [14:0] reads = 15'd0,
    output reg  [15:0] highest = 16'd0,
    output reg  [15:0] lowest = 16'd0,
    output wire        over_temp
);

  localparam [1:0] S_REQUEST = 2'd0;
  localparam [1:0] S_WAIT = 2'd1;
  localparam [1:0] S_REST = 2'd2;
  localparam [15:0] REST_CLOCKS = 16'd50000;
  localparam [9:0] READY_TIMEOUT = 10'd1000;

  reg  [7:0]  address_sync1 = 8'd0;
  reg  [7:0]  address_sync2 = 8'd0;
  reg  [7:0]  address_now = 8'd0;
  reg  [1:0]  state = S_REQUEST;
  reg         enable = 1'b0;
  reg  [9:0]  waited = 10'd0;
  reg  [15:0] rest = 16'd0;
  reg  [3:0]  start_delay = 4'd0;
  reg         fresh = 1'b1;
  wire [15:0] data_out;
  wire        data_ready;

  GTP_ADC_E1 #(
      .AVERAGE("16"),
      .CALIB("OFFSET_GAIN"),
      .ADC_MODE("DEFAULT")
  ) u_adc (
      .VAUX(),
      .VA(),
      .RST_N(1'b1),
      .LOADSC_N(1'b1),
      .DCLK(clk),
      .DEN(enable),
      .DI(16'd0),
      .DWE(1'b0),
      .DADDR(address_now),
      .CONVST(1'b0),
      .ADC_EN(1'b1),
      .DBUSY(),
      .DO(data_out),
      .DRDY(data_ready),
      .DMODIFIED(),
      .LOGIC_DONE(),
      .OVER_TEMP(over_temp)
  );

  always @(posedge clk) begin
    address_sync1 <= address;
    address_sync2 <= address_sync1;
    enable <= 1'b0;
    case (state)
      S_REQUEST:
        if (start_delay != 4'hF) begin
          start_delay <= start_delay + 4'd1;
        end else begin
          if (address_sync2 != address_now) fresh <= 1'b1;
          address_now <= address_sync2;
          enable <= 1'b1;
          waited <= 10'd0;
          state <= S_WAIT;
        end
      S_WAIT:
        if (data_ready) begin
          value <= data_out;
          reads <= reads + 15'd1;
          fresh <= 1'b0;
          if (fresh || data_out > highest) highest <= data_out;
          if (fresh || data_out < lowest) lowest <= data_out;
          rest <= 16'd0;
          state <= S_REST;
        end else if (waited == READY_TIMEOUT) begin
          rest <= 16'd0;
          state <= S_REST;
        end else begin
          waited <= waited + 10'd1;
        end
      default:
        if (address_sync2 != address_now || rest == REST_CLOCKS) begin
          state <= S_REQUEST;
        end else begin
          rest <= rest + 16'd1;
        end
    endcase
  end

endmodule
