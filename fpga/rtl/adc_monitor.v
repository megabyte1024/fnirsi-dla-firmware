/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module adc_monitor (
    input  wire        clk,
    output reg  [15:0] value = 16'd0
);

  localparam [7:0] DIE_TEMPERATURE = 8'h18;

  reg  [15:0] clocks = 16'd0;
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
      .DEN(&clocks),
      .DI(16'd0),
      .DWE(1'b0),
      .DADDR(DIE_TEMPERATURE),
      .CONVST(1'b0),
      .ADC_EN(1'b1),
      .DBUSY(),
      .DO(data_out),
      .DRDY(data_ready),
      .DMODIFIED(),
      .LOGIC_DONE(),
      .OVER_TEMP()
  );

  always @(posedge clk) begin
    clocks <= clocks + 16'd1;
    if (data_ready) value <= data_out;
  end

endmodule
