/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ddr3_phy #(
    parameter [23:0] WL_STEP_START = 24'd0
) (
    input  wire          clk_ref,
    input  wire          ref_locked,
    input  wire          restart_toggle,
    output wire          clk_core,
    output reg           core_ready = 1'b0,
    output wire [5:0]    status,
    input  wire          slot_reverse,
    input  wire [1:0]    cmd_cs_n,
    input  wire [1:0]    cmd_ras_n,
    input  wire [1:0]    cmd_cas_n,
    input  wire [1:0]    cmd_we_n,
    input  wire [1:0]    cmd_odt,
    input  wire [2:0]    cmd_ba,
    input  wire [15:0]   addr,
    input  wire          cke,
    input  wire          reset_n,
    input  wire [63:0]   dq_out,
    input  wire [7:0]    dm_out,
    input  wire [3:0]    dq_oe,
    input  wire [7:0]    dqs_out,
    input  wire [3:0]    dqs_oe,
    input  wire [3:0]    gate,
    input  wire [5:0]    read_clk_ctrl,
    input  wire [23:0]   wl_step,
    input  wire [1:0]    r_load_n,
    input  wire [1:0]    r_move,
    input  wire [1:0]    r_direction,
    input  wire          training_reset_n,
    input  wire          dll_follow,
    output wire [127:0]  dq_in,
    output wire [1:0]    read_valid,
    output wire [1:0]    gate_status,
    output wire [7:0]    dll_step,
    output wire [1:0]    read_delay_end,
    output wire [1:0]    write_delay_end,
    output wire [15:0]   ddr_addr,
    output wire          ddr_cke,
    output wire          ddr_reset_n,
    output wire [2:0]    ddr_ba,
    output wire          ddr_ras_n,
    output wire          ddr_cas_n,
    output wire          ddr_we_n,
    output wire          ddr_cs_n,
    output wire          ddr_odt,
    output wire          ddr_ck_p,
    output wire          ddr_ck_n,
    output wire [1:0]    ddr_dm,
    inout  wire [15:0]   ddr_dq,
    inout  wire [1:0]    ddr_dqs_p,
    inout  wire [1:0]    ddr_dqs_n
);

  localparam [15:0] STEP_RELEASE_DLL = 16'h0100;
  localparam [15:0] STEP_AWAIT_DLL = 16'h0400;
  localparam [15:0] STEP_RELEASE_RESET = 16'h0500;
  localparam [15:0] STEP_OPEN_GATE = 16'h0600;
  localparam [15:0] STEP_LAST = 16'h0700;
  localparam integer COMMAND_PINS = 8;
  localparam integer SLOW_PINS = 18;

  wire        clk_mem_pll;
  wire        clk_dll_pll;
  wire        clk_mem;
  wire        clk_mem_io;
  wire        clk_core_raw;
  wire        mem_locked;
  wire        dll_lock;

  reg  [1:0]  locked_sync = 2'b00;
  reg  [2:0]  restart_sync = 3'b000;
  reg  [1:0]  dll_lock_sync = 2'b00;
  reg  [15:0] step = 16'd0;
  reg         dll_reset = 1'b1;
  reg         phy_reset = 1'b1;
  reg         divider_run = 1'b0;
  reg         gate_open = 1'b0;
  reg         ready = 1'b0;
  reg  [1:0]  ready_sync = 2'b00;
  reg  [1:0]  dll_follow_sync = 2'b00;
  reg         dll_update_n = 1'b0;

  reg  [1:0]  training_reset_sync = 2'b00;
  reg         training_reset_released = 1'b0;
  reg  [23:0] wl_step_q = WL_STEP_START;
  reg  [5:0]  read_clk_ctrl_q = 6'd0;
  reg  [1:0]  r_load_n_q = 2'b11;
  reg  [1:0]  r_move_q = 2'b00;
  reg  [1:0]  r_direction_q = 2'b00;

  wire         clk_core_inverted;
  wire [127:0] dq_deserialized;
  reg  [127:0] dq_in_fall = 128'd0;
  reg  [127:0] dq_di = 128'd0;
  reg  [15:0]  dm_di = 16'd0;
  reg  [15:0]  dqs_di = 16'd0;
  reg  [7:0]   dq_ti = 8'hFF;
  reg  [7:0]   dqs_ti = 8'hFF;
  reg  [7:0]   gate_ctrl = 8'd0;
  reg  [COMMAND_PINS*8-1:0] command_di = {COMMAND_PINS{8'hFF}};
  reg  [7:0]   ck_di = 8'd0;
  reg  [15:0]  addr_q = 16'd0;
  reg          cke_q = 1'b0;
  reg          reset_n_q = 1'b0;

  wire [2:0]   wclk;
  wire [2:0]   wclk_delay;
  wire [2:0]   ser_clk;
  wire [2:0]   dqsi_delay;
  wire [5:0]   ififo_waddr;
  wire [5:0]   ififo_raddr;
  wire [1:0]   dqs_in;
  wire [15:0]  dq_pad_in;
  wire [15:0]  dq_delayed_in;
  wire [15:0]  dq_serial;
  wire [15:0]  dq_tristate;
  wire [1:0]   dm_serial;
  wire [1:0]   dm_tristate;
  wire [1:0]   dqs_serial;
  wire [1:0]   dqs_tristate;
  wire         ck_serial;
  wire         ck_tristate;
  wire [COMMAND_PINS-1:0] command_serial;
  wire [COMMAND_PINS-1:0] command_tristate;
  wire [COMMAND_PINS-1:0] command_pin;
  wire [SLOW_PINS-1:0] slow_pins;
  wire [SLOW_PINS-1:0] slow_bits = {reset_n_q, cke_q, addr_q};
  wire [COMMAND_PINS*2-1:0] command_slots = {cmd_ba[2], cmd_ba[2], cmd_ba[1], cmd_ba[1], cmd_ba[0], cmd_ba[0], cmd_odt,
                                             cmd_we_n, cmd_cas_n, cmd_ras_n, cmd_cs_n};

  assign status = {ready, gate_open, divider_run, dll_lock_sync[1], locked_sync[1], mem_locked};
  assign {ddr_ba, ddr_odt, ddr_we_n, ddr_cas_n, ddr_ras_n, ddr_cs_n} = command_pin;
  assign {ddr_reset_n, ddr_cke, ddr_addr} = slow_pins;
  assign dq_in = dq_in_fall;

  function [7:0] serial_word(input [3:0] slots, input reverse);
    serial_word = reverse ? {slots[0], slots[1], slots[2], slots[3], slots[0], slots[1], slots[2], slots[3]} :
                            {slots, slots};
  endfunction

  function [3:0] tristate_word(input [1:0] ck_enable, input reverse);
    tristate_word = reverse ? {~ck_enable[0], ~ck_enable[1], ~ck_enable[0], ~ck_enable[1]} :
                              {~ck_enable[1], ~ck_enable[0], ~ck_enable[1], ~ck_enable[0]};
  endfunction

  function [3:0] gate_word(input [1:0] ck_gate, input reverse);
    gate_word = reverse ? {ck_gate[0], ck_gate[1], ck_gate[0], ck_gate[1]} :
                          {ck_gate[1], ck_gate[0], ck_gate[1], ck_gate[0]};
  endfunction

  GTP_PLL_E1 #(
      .CLKIN_FREQ(100.0),
      .STATIC_RATIOI(1),
      .STATIC_RATIOF(8),
      .STATIC_RATIO0(2),
      .STATIC_DUTY0(2),
      .STATIC_RATIO1(2),
      .STATIC_DUTY1(2),
      .STATIC_DUTYF(8),
      .INTERNAL_FB("ENABLE"),
      .EXTERNAL_FB("DISABLE"),
      .SIM_DEVICE("PGL22G"),
      .BANDWIDTH("OPTIMIZED")
  ) u_mem_pll (
      .CLKOUT0(clk_mem_pll),
      .CLKOUT0_EXT(),
      .CLKOUT1(clk_dll_pll),
      .CLKOUT2(),
      .CLKOUT3(),
      .CLKOUT4(),
      .CLKOUT5(),
      .CLKSWITCH_FLAG(),
      .LOCK(mem_locked),
      .CLKIN1(clk_ref),
      .CLKIN2(1'b0),
      .CLKFB(1'b0),
      .CLKIN_SEL(1'b0),
      .CLKIN_SEL_EN(1'b0),
      .PFDEN(1'b1),
      .RATIOI(10'd0),
      .RATIO0(10'd0),
      .RATIO1(10'd0),
      .RATIO2(10'd0),
      .RATIO3(10'd0),
      .RATIO4(10'd0),
      .RATIOF(10'd0),
      .DUTY0(10'd0),
      .DUTY1(10'd0),
      .DUTY2(10'd0),
      .DUTY3(10'd0),
      .DUTY4(10'd0),
      .DUTYF(10'd0),
      .PHASE0(3'd0),
      .PHASE1(3'd0),
      .PHASE2(3'd0),
      .PHASE3(3'd0),
      .PHASE4(3'd0),
      .PHASEF(3'd0),
      .CPHASE0(10'd0),
      .CPHASE1(10'd0),
      .CPHASE2(10'd0),
      .CPHASE3(10'd0),
      .CPHASE4(10'd0),
      .CPHASEF(10'd0),
      .CLKOUT0_SYN(1'b0),
      .CLKOUT0_EXT_SYN(1'b0),
      .CLKOUT1_SYN(1'b0),
      .CLKOUT2_SYN(1'b0),
      .CLKOUT3_SYN(1'b0),
      .CLKOUT4_SYN(1'b0),
      .CLKOUT5_SYN(1'b0),
      .PLL_PWD(1'b0),
      .RST(1'b0),
      .RSTODIV_PHASE(1'b0)
  );

  GTP_CLKBUFG u_mem_global (.CLKIN(clk_dll_pll), .CLKOUT(clk_mem));

  GTP_IOCLKBUF #(.GATE_EN("TRUE")) u_mem_io (.CLKIN(clk_mem_pll), .DI(gate_open), .CLKOUT(clk_mem_io));

  GTP_IOCLKDIV #(.DIV_FACTOR("2"), .GRS_EN("FALSE")) u_core_divider (
      .CLKIN(clk_mem_io),
      .RST_N(divider_run),
      .CLKDIVOUT(clk_core_raw)
  );

  GTP_CLKBUFG u_core_global (.CLKIN(clk_core_raw), .CLKOUT(clk_core));

  GTP_DLL #(.GRS_EN("FALSE"), .FAST_LOCK("TRUE")) u_dll (
      .DELAY_STEP(dll_step),
      .LOCK(dll_lock),
      .CLKIN(clk_mem),
      .PWD(1'b0),
      .RST(dll_reset),
      .UPDATE_N(dll_update_n)
  );

  always @(posedge clk_ref) begin
    locked_sync <= {locked_sync[0], ref_locked && mem_locked};
    restart_sync <= {restart_sync[1:0], restart_toggle};
    dll_lock_sync <= {dll_lock_sync[0], dll_lock};
    dll_follow_sync <= {dll_follow_sync[0], dll_follow};
    dll_update_n <= step > STEP_AWAIT_DLL && !dll_follow_sync[1];
    training_reset_sync <= {training_reset_sync[0], training_reset_n};
    training_reset_released <= ready && training_reset_sync[1];
    if (!locked_sync[1] || restart_sync[2] != restart_sync[1]) begin
      step <= 16'd0;
      dll_reset <= 1'b1;
      phy_reset <= 1'b1;
      divider_run <= 1'b0;
      gate_open <= 1'b0;
      ready <= 1'b0;
    end else if (step != STEP_LAST) begin
      if (step != STEP_AWAIT_DLL || dll_lock_sync[1]) step <= step + 16'd1;
      if (step == STEP_RELEASE_DLL) dll_reset <= 1'b0;
      if (step == STEP_RELEASE_RESET) begin
        phy_reset <= 1'b0;
        divider_run <= 1'b1;
      end
      if (step == STEP_OPEN_GATE) gate_open <= 1'b1;
    end else begin
      ready <= 1'b1;
    end
  end

  GTP_INV u_core_invert (.I(clk_core), .Z(clk_core_inverted));

  always @(negedge clk_core) dq_in_fall <= dq_deserialized;

  integer pin;

  always @(posedge clk_core) begin
    ready_sync <= {ready_sync[0], ready};
    core_ready <= ready_sync[1];
    wl_step_q <= wl_step;
    read_clk_ctrl_q <= read_clk_ctrl;
    r_load_n_q <= r_load_n;
    r_move_q <= r_move;
    r_direction_q <= r_direction;
    for (pin = 0; pin < 16; pin = pin + 1) dq_di[pin*8 +: 8] <= serial_word(dq_out[pin*4 +: 4], slot_reverse);
    for (pin = 0; pin < 2; pin = pin + 1) begin
      dm_di[pin*8 +: 8] <= serial_word(dm_out[pin*4 +: 4], slot_reverse);
      dqs_di[pin*8 +: 8] <= serial_word(dqs_out[pin*4 +: 4], slot_reverse);
      dq_ti[pin*4 +: 4] <= tristate_word(dq_oe[pin*2 +: 2], slot_reverse);
      dqs_ti[pin*4 +: 4] <= tristate_word(dqs_oe[pin*2 +: 2], slot_reverse);
      gate_ctrl[pin*4 +: 4] <= gate_word(gate[pin*2 +: 2], slot_reverse);
    end
    for (pin = 0; pin < COMMAND_PINS; pin = pin + 1)
      command_di[pin*8 +: 8] <= serial_word({command_slots[pin*2+1], command_slots[pin*2+1], command_slots[pin*2],
                                             command_slots[pin*2]}, slot_reverse);
    ck_di <= serial_word(4'b1010, slot_reverse);
    addr_q <= addr;
    cke_q <= cke;
    reset_n_q <= reset_n;
  end

  genvar site;
  generate
    for (site = 0; site < 3; site = site + 1) begin : dqs_cell
      if (site == 1) begin : command_cell
        GTP_DDC_E1 #(
            .GRS_EN("FALSE"),
            .DDC_MODE("HALF_RATE"),
            .GATE_SEL("TRUE")
        ) u_ddc (
            .WDELAY_OB(),
            .WCLK(wclk[site]),
            .WCLK_DELAY(wclk_delay[site]),
            .RCLK(ser_clk[site]),
            .RDELAY_OB(),
            .DQSI_DELAY(dqsi_delay[site]),
            .DGTS(),
            .READ_VALID(),
            .GATE_OUT(),
            .IFIFO_WADDR(),
            .IFIFO_RADDR(),
            .DQS_DRIFT(),
            .DRIFT_DETECT_ERR(),
            .DQS_DRIFT_STATUS(),
            .RST(phy_reset),
            .CLKB(clk_core),
            .CLKA(clk_mem_io),
            .CLKA_GATE(1'b0),
            .DELAY_STEP1(dll_step),
            .DELAY_STEP0(wl_step_q[site*8 +: 8]),
            .W_DIRECTION(1'b0),
            .W_MOVE(1'b0),
            .W_LOAD_N(1'b1),
            .DQS_GATE_CTRL(4'd0),
            .READ_CLK_CTRL(3'd0),
            .DQSI(),
            .GATE_IN(),
            .R_DIRECTION(1'b0),
            .R_MOVE(1'b0),
            .R_LOAD_N(1'b1),
            .RST_TRAINING_N(training_reset_released)
        );
      end else begin : byte_cell
        localparam integer LANE = site / 2;
        GTP_DDC_E1 #(
            .GRS_EN("FALSE"),
            .DDC_MODE("HALF_RATE"),
            .GATE_SEL("TRUE"),
            .R_MOVE_EN("TRUE")
        ) u_ddc (
            .WDELAY_OB(write_delay_end[LANE]),
            .WCLK(wclk[site]),
            .WCLK_DELAY(wclk_delay[site]),
            .RCLK(ser_clk[site]),
            .RDELAY_OB(read_delay_end[LANE]),
            .DQSI_DELAY(dqsi_delay[site]),
            .DGTS(gate_status[LANE]),
            .READ_VALID(read_valid[LANE]),
            .GATE_OUT(),
            .IFIFO_WADDR(ififo_waddr[LANE*3 +: 3]),
            .IFIFO_RADDR(ififo_raddr[LANE*3 +: 3]),
            .DQS_DRIFT(),
            .DRIFT_DETECT_ERR(),
            .DQS_DRIFT_STATUS(),
            .RST(phy_reset),
            .CLKB(clk_core),
            .CLKA(clk_mem_io),
            .CLKA_GATE(1'b0),
            .DELAY_STEP1(dll_step),
            .DELAY_STEP0(wl_step_q[site*8 +: 8]),
            .W_DIRECTION(1'b0),
            .W_MOVE(1'b0),
            .W_LOAD_N(1'b1),
            .DQS_GATE_CTRL(gate_ctrl[LANE*4 +: 4]),
            .READ_CLK_CTRL(read_clk_ctrl_q[LANE*3 +: 3]),
            .DQSI(dqs_in[LANE]),
            .GATE_IN(),
            .R_DIRECTION(r_direction_q[LANE]),
            .R_MOVE(r_move_q[LANE]),
            .R_LOAD_N(r_load_n_q[LANE]),
            .RST_TRAINING_N(training_reset_released)
        );
      end
    end
  endgenerate

  genvar lane;
  generate
    for (lane = 0; lane < 16; lane = lane + 1) begin : dq_lane
      localparam integer CELL = lane < 8 ? 0 : 2;
      localparam integer BYTE = lane / 8;
      GTP_OSERDES #(.OSERDES_MODE("OMSER4"), .WL_EXTEND("FALSE"), .GRS_EN("FALSE"), .LRS_EN("TRUE"), .TSDDR_INIT(1'b1))
          u_serializer (
          .DO(dq_serial[lane]),
          .TQ(dq_tristate[lane]),
          .DI(dq_di[lane*8 +: 8]),
          .TI(dq_ti[BYTE*4 +: 4]),
          .RCLK(clk_core),
          .SERCLK(ser_clk[CELL]),
          .OCLK(wclk_delay[CELL]),
          .RST(phy_reset)
      );
      GTP_IOBUF #(.IOSTANDARD("SSTL15_I"), .TERM_DDR("ON")) u_pad (
          .O(dq_pad_in[lane]),
          .IO(ddr_dq[lane]),
          .I(dq_serial[lane]),
          .T(dq_tristate[lane])
      );
      GTP_IODELAY #(.DELAY_STEP(7'd0), .DELAY_DEPTH(4)) u_input_delay (
          .DO(dq_delayed_in[lane]),
          .DELAY_OB(),
          .DI(dq_pad_in[lane]),
          .LOAD_N(1'b0),
          .MOVE(1'b0),
          .DIRECTION(1'b0)
      );
      GTP_ISERDES #(.ISERDES_MODE("IMDES4"), .GRS_EN("FALSE"), .LRS_EN("TRUE")) u_deserializer (
          .DO(dq_deserialized[lane*8 +: 8]),
          .DI(dq_delayed_in[lane]),
          .ICLK(dqsi_delay[CELL]),
          .DESCLK(clk_mem_io),
          .RCLK(clk_core_inverted),
          .WADDR(ififo_waddr[BYTE*3 +: 3]),
          .RADDR(ififo_raddr[BYTE*3 +: 3]),
          .RST(phy_reset)
      );
    end

    for (lane = 0; lane < 2; lane = lane + 1) begin : byte_lane
      localparam integer CELL = lane * 2;
      GTP_OSERDES #(.OSERDES_MODE("OMSER4"), .WL_EXTEND("FALSE"), .GRS_EN("FALSE"), .LRS_EN("TRUE"), .TSDDR_INIT(1'b1))
          u_dm_serializer (
          .DO(dm_serial[lane]),
          .TQ(dm_tristate[lane]),
          .DI(dm_di[lane*8 +: 8]),
          .TI(dq_ti[lane*4 +: 4]),
          .RCLK(clk_core),
          .SERCLK(ser_clk[CELL]),
          .OCLK(wclk_delay[CELL]),
          .RST(phy_reset)
      );
      GTP_OUTBUFT #(.IOSTANDARD("SSTL15_I")) u_dm_pad (.O(ddr_dm[lane]), .I(dm_serial[lane]), .T(dm_tristate[lane]));
      GTP_OSERDES #(.OSERDES_MODE("OMSER4"), .WL_EXTEND("FALSE"), .GRS_EN("FALSE"), .LRS_EN("TRUE"), .TSDDR_INIT(1'b1))
          u_dqs_serializer (
          .DO(dqs_serial[lane]),
          .TQ(dqs_tristate[lane]),
          .DI(dqs_di[lane*8 +: 8]),
          .TI(dqs_ti[lane*4 +: 4]),
          .RCLK(clk_core),
          .SERCLK(ser_clk[CELL]),
          .OCLK(wclk[CELL]),
          .RST(phy_reset)
      );
      GTP_IOBUFCO #(.IOSTANDARD("SSTL15D_I")) u_dqs_pad (
          .O(dqs_in[lane]),
          .IO(ddr_dqs_p[lane]),
          .IOB(ddr_dqs_n[lane]),
          .I(dqs_serial[lane]),
          .T(dqs_tristate[lane])
      );
    end

    for (lane = 0; lane < COMMAND_PINS; lane = lane + 1) begin : command_lane
      GTP_OSERDES #(.OSERDES_MODE("OMSER4"), .WL_EXTEND("FALSE"), .GRS_EN("FALSE"), .LRS_EN("TRUE"), .TSDDR_INIT(1'b0))
          u_serializer (
          .DO(command_serial[lane]),
          .TQ(command_tristate[lane]),
          .DI(command_di[lane*8 +: 8]),
          .TI(4'd0),
          .RCLK(clk_core),
          .SERCLK(ser_clk[1]),
          .OCLK(wclk[1]),
          .RST(phy_reset)
      );
      GTP_OUTBUFT #(.IOSTANDARD("SSTL15_I")) u_pad (.O(command_pin[lane]), .I(command_serial[lane]),
                                                    .T(command_tristate[lane]));
    end

    for (lane = 0; lane < SLOW_PINS; lane = lane + 1) begin : slow_lane
      GTP_ODDR_E2 #(.GRS_EN("TRUE")) u_register (
          .Q(slow_pins[lane]),
          .TQ(),
          .D0(slow_bits[lane]),
          .D1(slow_bits[lane]),
          .T(1'b0),
          .CLK(clk_core),
          .RS(1'b0)
      );
    end
  endgenerate

  GTP_OSERDES #(.OSERDES_MODE("OMSER4"), .WL_EXTEND("FALSE"), .GRS_EN("FALSE"), .LRS_EN("TRUE"), .TSDDR_INIT(1'b0))
      u_ck_serializer (
      .DO(ck_serial),
      .TQ(ck_tristate),
      .DI(ck_di),
      .TI(4'd0),
      .RCLK(clk_core),
      .SERCLK(ser_clk[1]),
      .OCLK(wclk[1]),
      .RST(phy_reset)
  );

  GTP_OUTBUFTCO #(.IOSTANDARD("SSTL15D_I")) u_ck_pad (.O(ddr_ck_p), .OB(ddr_ck_n), .I(ck_serial), .T(ck_tristate));

endmodule
