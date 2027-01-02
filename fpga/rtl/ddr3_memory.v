/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ddr3_memory (
    input  wire         clk_ref,
    input  wire         ref_locked,
    output reg  [6:0]   setting_index = 7'd0,
    input  wire [44:0]  setting,
    output wire         register_done,
    output wire [31:0]  register_value,
    output reg          ready = 1'b0,
    output reg          failed = 1'b0,
    output wire [15:0]  status,
    output wire [7:0]   dll_step,
    output wire         clk_io_address,
    input  wire         write_clk,
    input  wire         write_address_valid,
    output wire         write_address_ready,
    input  wire [20:0]  write_group,
    input  wire         write_urgent,
    input  wire         write_valid,
    output wire         write_ready,
    input  wire         write_last,
    input  wire [127:0] write_line,
    output wire         group_written,
    input  wire         read_clk,
    input  wire         read_address_valid,
    output wire         read_address_ready,
    input  wire [17:0]  read_half_block,
    output wire         read_valid,
    output wire         read_last,
    output wire [63:0]  read_word,
    output wire         ddr_reset_n,
    output wire         ddr_ck_n,
    inout  wire [1:0]   ddr_dqs_n,
    inout  wire [45:0]  pins
);

  localparam [15:0] MODE_REGISTER_0 = 16'h1520;
  localparam [15:0] MODE_REGISTER_1 = 16'h0014;
  localparam [11:0] STATE_REGISTER = 12'h004;
  localparam [1:0]  STATE_NORMAL = 2'b01;
  localparam [8:0]  STEP_AWAIT_DLL = 9'd255;
  localparam [8:0]  STEP_LOAD_DLL_STEP = 9'd256;
  localparam [8:0]  STEP_RESET_PINS = 9'd272;
  localparam [8:0]  STEP_PINS_RESET = 9'd288;
  localparam [8:0]  STEP_LAST = 9'd320;
  localparam [3:0]  TRAINING_RESET_CLOCKS = 4'd10;
  localparam [3:0]  ACKNOWLEDGE_CLOCKS = 4'd2;
  localparam integer PINS = 46;
  localparam integer PIN_CK = 10;
  localparam [PINS*6-1:0] PHY_PIN = {
      6'd59, 6'd58, 6'd57, 6'd56, 6'd55, 6'd52, 6'd51, 6'd49, 6'd48, 6'd47, 6'd46, 6'd45, 6'd44, 6'd43, 6'd42,
      6'd41, 6'd40, 6'd37, 6'd36, 6'd35, 6'd34, 6'd33, 6'd32, 6'd31, 6'd29, 6'd28, 6'd27, 6'd25, 6'd24, 6'd23,
      6'd22, 6'd21, 6'd20, 6'd19, 6'd18, 6'd17, 6'd12, 6'd11, 6'd10, 6'd9, 6'd7, 6'd6, 6'd5, 6'd4, 6'd3, 6'd2};

  wire         clk_memory;
  wire         clk_io_data;
  wire         clk_controller;
  wire         memory_locked;
  wire         dll_locked;
  wire         dll_reset;
  wire         dll_hold;
  wire         dll_power_down;
  wire         dll_step_request;
  wire         training_request;
  wire         training_failed;
  wire [2:0]   training_failure;
  wire         controller_answers;

  reg  [2:0]   locked_sync = 3'b000;
  reg  [1:0]   dll_locked_sync = 2'b00;
  reg  [1:0]   dll_step_request_sync = 2'b00;
  reg  [2:0]   training_request_sync = 3'b000;
  reg  [1:0]   training_failed_sync = 2'b00;
  reg  [8:0]   step = 9'd0;
  reg          phy_reset = 1'b1;
  reg          dll_load_n = 1'b1;
  reg          pins_reset = 1'b0;
  reg          dll_step_loaded = 1'b0;
  reg          dll_step_acknowledge = 1'b0;
  reg  [3:0]   training_reset_time = TRAINING_RESET_CLOCKS;
  reg          training_reset = 1'b1;
  reg          training_reset_done = 1'b0;
  reg  [21:0]  start_time = 22'd0;
  reg  [5:0]   bus_wait = 6'd0;
  reg          shared_bus_reset = 1'b1;
  reg          controller_select = 1'b0;
  reg          shared_bus_enable = 1'b0;
  reg          shared_bus_write = 1'b0;
  reg  [11:0]  shared_bus_address = 12'd0;
  reg  [31:0]  shared_bus_data = 32'd0;
  reg          controller_reset = 1'b1;

  wire         dfi_init_start, dfi_init_complete, dfi_clock_disable, dfi_phyupd_req, dfi_phyupd_ack;
  wire         dfi_ctrlupd_req, dfi_ctrlupd_ack, dfi_lp_req, dfi_lp_ack;
  wire [1:0]   dfi_reset_n, dfi_cke, dfi_cs, dfi_ras_n, dfi_cas_n, dfi_we_n, dfi_odt, dfi_phyupd_type;
  wire [3:0]   dfi_wrdata_en, dfi_rddata_en, dfi_rddata_valid, dfi_lp_wakeup;
  wire [4:0]   dfi_frequency;
  wire [5:0]   dfi_bank;
  wire [7:0]   dfi_wrdata_mask;
  wire [31:0]  dfi_address;
  wire [63:0]  dfi_wrdata, dfi_rddata;

  wire [59:0]  phy_pin_clock, phy_pin_reset_n;
  wire [179:0] phy_input_delay;
  wire [PINS*4-1:0] pin_words, pin_late_words, pin_read_words;
  wire [PINS*2-1:0] pin_off;
  wire [PINS-1:0] pin_delayed;
  wire         memory_reset_n;
  wire         memory_reset_off;
  wire [4:0]   cell_clock, cell_reset, cell_training_reset_n, cell_clock_stop, cell_strobe, cell_strobe_delayed;
  wire [4:0]   cell_serial_clock, cell_command_clock, cell_data_clock;
  wire [4:0]   cell_write_end, cell_read_end, cell_gate_status, cell_read_valid;
  wire [39:0]  cell_write_step;
  wire [14:0]  cell_write_move, cell_read_move, cell_gate_position, cell_write_pointer, cell_read_pointer;
  wire [19:0]  cell_gate;
  wire [9:0]   cell_drift;

  assign register_done = controller_select && shared_bus_enable && controller_answers;
  assign status = {training_failed, training_failure, cell_drift[5:4], cell_drift[1:0], ready, training_request,
                   dll_locked_sync[1], locked_sync[2], dll_step_request, step[8:6]};

  GTP_PLL_E1 #(
      .CLKIN_FREQ(100.0), .STATIC_RATIOI(1), .STATIC_RATIOF(8), .STATIC_RATIO0(2), .STATIC_DUTY0(2), .STATIC_DUTYF(8),
      .CLKOUT0_SYN_EN("TRUE"), .INTERNAL_FB("ENABLE"), .EXTERNAL_FB("DISABLE"), .SIM_DEVICE("PGL22G"),
      .BANDWIDTH("OPTIMIZED")
  ) u_pll (
      .CLKIN1(clk_ref), .CLKIN2(1'b0), .CLKFB(1'b0), .CLKIN_SEL(1'b0), .CLKIN_SEL_EN(1'b0), .PFDEN(1'b1),
      .RATIOI(10'd0), .RATIO0(10'd0), .RATIO1(10'd0), .RATIO2(10'd0), .RATIO3(10'd0), .RATIO4(10'd0), .RATIOF(10'd0),
      .DUTY0(10'd0), .DUTY1(10'd0), .DUTY2(10'd0), .DUTY3(10'd0), .DUTY4(10'd0), .DUTYF(10'd0),
      .PHASE0(3'd0), .PHASE1(3'd0), .PHASE2(3'd0), .PHASE3(3'd0), .PHASE4(3'd0), .PHASEF(3'd0),
      .CPHASE0(10'd0), .CPHASE1(10'd0), .CPHASE2(10'd0), .CPHASE3(10'd0), .CPHASE4(10'd0), .CPHASEF(10'd0),
      .CLKOUT0_SYN(pins_reset), .CLKOUT0_EXT_SYN(1'b0), .CLKOUT1_SYN(1'b0), .CLKOUT2_SYN(1'b0), .CLKOUT3_SYN(1'b0),
      .CLKOUT4_SYN(1'b0), .CLKOUT5_SYN(1'b0), .PLL_PWD(1'b0), .RST(1'b0), .RSTODIV_PHASE(1'b0),
      .CLKOUT0(clk_memory), .CLKOUT0_EXT(), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
      .CLKSWITCH_FLAG(), .LOCK(memory_locked)
  );

  GTP_IOCLKBUF #(.GATE_EN("FALSE")) u_io_data (.CLKIN(clk_memory), .DI(1'b0), .CLKOUT(clk_io_data));
  GTP_IOCLKBUF #(.GATE_EN("FALSE")) u_io_address (.CLKIN(clk_memory), .DI(1'b0), .CLKOUT(clk_io_address));
  GTP_IOCLKDIV #(.DIV_FACTOR("2")) u_divider (.CLKIN(clk_io_data), .RST_N(!pins_reset), .CLKDIVOUT(clk_controller));
  GTP_DLL #(.FAST_LOCK("TRUE")) u_dll (
      .CLKIN(clk_io_data), .UPDATE_N(dll_hold), .RST(dll_reset), .PWD(dll_power_down), .DELAY_STEP(dll_step),
      .LOCK(dll_locked)
  );

  always @(posedge clk_ref) begin
    locked_sync <= {locked_sync[1:0], ref_locked && memory_locked};
    dll_locked_sync <= {dll_locked_sync[0], dll_locked};
    dll_step_request_sync <= {dll_step_request_sync[0], dll_step_request};
    dll_load_n <= step[8:2] != STEP_LOAD_DLL_STEP[8:2];
    pins_reset <= step[8:4] == STEP_RESET_PINS[8:4];
    if (!locked_sync[2]) begin
      step <= 9'd0;
      phy_reset <= 1'b1;
      dll_step_loaded <= 1'b0;
      dll_step_acknowledge <= 1'b0;
    end else begin
      if (step == STEP_AWAIT_DLL) step <= step + {8'd0, dll_locked_sync[1]};
      else if (step != STEP_LAST) step <= step + 9'd1;
      else if (dll_step_request_sync[1] && !dll_step_loaded) step <= STEP_LOAD_DLL_STEP;
      if (step == STEP_LAST) phy_reset <= 1'b0;
      dll_step_loaded <= dll_step_request_sync[1] && (dll_step_loaded || step == STEP_PINS_RESET);
      dll_step_acknowledge <= dll_step_request_sync[1] && dll_step_loaded && step == STEP_LAST;
    end
  end

  always @(posedge clk_ref) begin
    training_request_sync <= {training_request_sync[1:0], training_request};
    if (phy_reset || training_request_sync[1] && !training_request_sync[2]) training_reset_time <= TRAINING_RESET_CLOCKS;
    else if (training_reset_time != 4'd0) training_reset_time <= training_reset_time - 4'd1;
    training_reset <= training_reset_time > ACKNOWLEDGE_CLOCKS;
    training_reset_done <= training_reset_time != 4'd0 && training_reset_time <= ACKNOWLEDGE_CLOCKS;
  end

  always @(posedge clk_ref) begin
    training_failed_sync <= {training_failed_sync[0], training_failed};
    bus_wait <= register_done ? 6'd0 : bus_wait + {5'd0, !(&bus_wait)};
    controller_select <= &bus_wait && !register_done;
    shared_bus_enable <= controller_select && !register_done;
    if (!controller_select) {shared_bus_write, shared_bus_address, shared_bus_data} <= setting;
    if (bus_wait[5]) shared_bus_reset <= 1'b0;
    if (&bus_wait && !shared_bus_write) controller_reset <= 1'b0;
    if (register_done && shared_bus_write && controller_reset) setting_index <= setting_index + 7'd1;
    start_time <= start_time + {21'd0, !ready && !failed};
    if (&start_time) failed <= 1'b1;
    if (register_done && shared_bus_address == STATE_REGISTER && register_value[1:0] == STATE_NORMAL &&
        !ready && !failed) begin
      ready <= !training_failed_sync[1];
      failed <= training_failed_sync[1];
    end
    if (!locked_sync[2]) begin
      bus_wait <= 6'd0;
      controller_select <= 1'b0;
      shared_bus_enable <= 1'b0;
      shared_bus_reset <= 1'b1;
      controller_reset <= 1'b1;
      setting_index <= 7'd0;
      ready <= 1'b0;
    end
    if (locked_sync[2] && !locked_sync[1]) begin
      start_time <= 22'd0;
      failed <= 1'b0;
    end
  end

  GTP_DDRC u_controller (
      .CORE_DDRC_CORE_CLK(clk_controller), .CORE_DDRC_RST(controller_reset),
      .PSEL(controller_select), .PENABLE(shared_bus_enable), .PWRITE(shared_bus_write), .PADDR(shared_bus_address),
      .PWDATA(shared_bus_data), .PREADY(controller_answers), .PRDATA(register_value), .PRESET(shared_bus_reset),
      .PCLK(clk_ref),
      .ARESET_0(controller_reset), .ACLK_0(write_clk), .AWID_0(8'd0), .AWADDR_0({3'd0, write_group, 8'd0}),
      .AWLEN_0(8'd15), .AWSIZE_0(3'd4), .AWBURST_0(2'b01), .AWLOCK_0(1'b0), .AWQOS_0(4'd0), .AWPOISON_0(1'b0),
      .AWURGENT_0(write_urgent), .AWVALID_0(write_address_valid), .AWREADY_0(write_address_ready),
      .WDATA_0(write_line), .WSTRB_0(16'hFFFF), .WLAST_0(write_last), .WVALID_0(write_valid), .WREADY_0(write_ready),
      .BVALID_0(group_written), .BREADY_0(1'b1), .ARVALID_0(1'b0), .ARURGENT_0(1'b0), .RREADY_0(1'b1),
      .ARESET_1(controller_reset), .ACLK_1(read_clk), .ARID_1(8'd0), .ARADDR_1({3'd0, read_half_block, 11'd0}),
      .ARLEN_1(8'd255), .ARSIZE_1(3'd3), .ARBURST_1(2'b01), .ARLOCK_1(1'b0), .ARQOS_1(4'd0), .ARPOISON_1(1'b0),
      .ARURGENT_1(1'b0), .ARVALID_1(read_address_valid), .ARREADY_1(read_address_ready),
      .RDATA_1(read_word), .RLAST_1(read_last), .RVALID_1(read_valid), .RREADY_1(1'b1),
      .AWVALID_1(1'b0), .AWURGENT_1(1'b0), .WVALID_1(1'b0), .BREADY_1(1'b1),
      .ARESET_2(controller_reset || ready), .ACLK_2(1'b0), .AWVALID_2(1'b0), .AWURGENT_2(1'b0), .WVALID_2(1'b0),
      .BREADY_2(1'b0), .ARVALID_2(1'b0), .ARURGENT_2(1'b0), .RREADY_2(1'b0),
      .CSYSREQ_0(1'b1), .CSYSREQ_1(1'b1), .CSYSREQ_2(1'b0), .CSYSREQ_DDRC(1'b1), .PA_RMASK(3'd0), .PA_WMASK(3'd0),
      .DFI_INIT_START(dfi_init_start), .DFI_INIT_COMPLETE(dfi_init_complete), .DFI_RESET_N(dfi_reset_n),
      .DFI_CKE(dfi_cke), .DFI_DRAM_CLK_DISABLE(dfi_clock_disable), .DFI_FREQUENCY(dfi_frequency),
      .DFI_CS(dfi_cs), .DFI_RAS_N(dfi_ras_n), .DFI_CAS_N(dfi_cas_n), .DFI_WE_N(dfi_we_n), .DFI_ODT(dfi_odt),
      .DFI_BANK(dfi_bank), .DFI_ADDRESS(dfi_address),
      .DFI_WRDATA_EN(dfi_wrdata_en), .DFI_WRDATA_MASK(dfi_wrdata_mask), .DFI_WRDATA(dfi_wrdata),
      .DFI_RDDATA_EN(dfi_rddata_en), .DFI_RDDATA_VALID(dfi_rddata_valid), .DFI_RDDATA(dfi_rddata),
      .DFI_PHYUPD_REQ(dfi_phyupd_req), .DFI_PHYUPD_ACK(dfi_phyupd_ack), .DFI_PHYUPD_TYPE(dfi_phyupd_type),
      .DFI_CTRLUPD_REQ(dfi_ctrlupd_req), .DFI_CTRLUPD_ACK(dfi_ctrlupd_ack),
      .DFI_LP_REQ(dfi_lp_req), .DFI_LP_ACK(dfi_lp_ack), .DFI_LP_WAKEUP(dfi_lp_wakeup)
  );

  GTP_DDRPHY #(
      .MR0_DDR3(MODE_REGISTER_0), .MR1_DDR3(MODE_REGISTER_1), .T200US(40000), .T400NS(80), .TMRD(2), .TMOD(6),
      .TXPR(15), .TRP(3), .TRFC(60), .TXS(8'd62), .TZQINIT(256), .REF_CNT(8'h34), .WL_EN("TRUE"), .WL_SETTING(1'b0),
      .WL_MAX_STEP(8'hFF), .WL_MAX_CHECK(5'h1F), .WL_CTRL_L(3'b001), .WL_CTRL_H(3'b001), .DQS_GATE_MODE(2'b01),
      .INIT_READ_CLK_CTRL(2'b11), .INIT_READ_CLK_CTRL_H(2'b11), .INIT_SLIP_STEP(4'h7), .INIT_SLIP_STEP_H(4'h7),
      .STOP_WITH_ERROR("FALSE"), .RDEL_ADJ_MAX_RANG(5'h1F), .MIN_DQSI_WIN(4'h6), .RDEL_RD_CNT(19'd64),
      .TRAIN_RST_TYPE("TRUE"), .TEST_PATTERN2(32'h7F7F_7F7F), .TEST_PATTERN3(32'h50BC_50BC)
  ) u_phy (
      .PSEL(1'b0), .PENABLE(shared_bus_enable), .PWRITE(shared_bus_write), .PADDR(shared_bus_address),
      .PWDATA(shared_bus_data), .PREADY(), .PRDATA(), .PRESET(shared_bus_reset), .PCLK(clk_ref),
      .DDRPHY_CLKIN(clk_controller), .DDRPHY_RST(phy_reset), .DDRPHY_RST_REQ(training_request),
      .DDRPHY_RST_ACK(training_reset_done), .DDRPHY_UPDATE(1'b0), .DDRPHY_UPDATE_TYPE(2'b10), .DDRPHY_UPDATE_DONE(),
      .DDRPHY_UPDATE_COMP_VAL_L(2'd0), .DDRPHY_UPDATE_COMP_DIR_L(1'b0),
      .DDRPHY_UPDATE_COMP_VAL_H(2'd0), .DDRPHY_UPDATE_COMP_DIR_H(1'b0),
      .DLL_UPDATE_REQ(dll_step_request), .DLL_UPDATE_ACK(dll_step_acknowledge), .DLL_UPDATE_N(dll_load_n),
      .SRB_RST_DLL(!locked_sync[2]), .SRB_DLL_FREEZE(1'b0), .SRB_IOL_RST(pins_reset), .SRB_DQS_RST(!pins_reset),
      .SRB_DQS_RST_TRAINING(training_reset), .RST_DLL(dll_reset), .UPDATE_N(dll_hold), .DLL_FREEZE(dll_power_down),
      .DLL_CLK_INPUT(), .DDRPHY_DLL_STEP(dll_step),
      .IOL_CLK_SYS(phy_pin_clock), .IOL_LRS(phy_pin_reset_n), .IOL_CE(), .IOL_IODLY_CTRL(phy_input_delay),
      .IOL_TX_DATA_TF4(pin_late_words), .IOL_TX_DATA_TF7(), .IOL_TX_DATA_TF8(), .IOL_MIPI_SW_DYN_I(),
      .IOL_TS_CTRL_TF2(), .IOL_TS_CTRL_TF3(), .IOL_TS_CTRL_TF4(),
      .DDRPHY_DM_L(pin_words[0*4 +: 4]), .DDRPHY_WDQS_L(pin_words[6*4 +: 4]),
      .DDRPHY_WDATA_L({pin_words[7*4 +: 12], pin_words[1*4 +: 20]}),
      .DDRPHY_CK(pin_words[10*4 +: 4]), .DDRPHY_ODT(pin_words[11*4 +: 4]), .DDRPHY_WE_N(pin_words[12*4 +: 4]),
      .DDRPHY_BA(pin_words[13*4 +: 12]), .DDRPHY_CAS_N(pin_words[16*4 +: 4]), .DDRPHY_RAS_N(pin_words[17*4 +: 4]),
      .DDRPHY_CS_N(pin_words[18*4 +: 4]), .DDRPHY_DM_H(pin_words[28*4 +: 4]), .DDRPHY_WDQS_H(pin_words[22*4 +: 4]),
      .DDRPHY_WDATA_H({pin_words[23*4 +: 20], pin_words[19*4 +: 12]}), .DDRPHY_CKE(pin_words[37*4 +: 4]),
      .DDRPHY_ADDR({pin_words[38*4 +: 32], pin_words[29*4 +: 32]}),
      .DDRPHY_CA_EN({pin_off[28*2 +: 36], pin_off[10*2 +: 18], pin_off[0*2 +: 2]}),
      .DDRPHY_WEN_L({pin_off[7*2 +: 6], pin_off[1*2 +: 10]}), .DDRPHY_WDQS_EN_L(pin_off[6*2 +: 2]),
      .DDRPHY_WEN_H({pin_off[23*2 +: 10], pin_off[19*2 +: 6]}), .DDRPHY_WDQS_EN_H(pin_off[22*2 +: 2]),
      .DDRPHY_RDATA_L({pin_read_words[7*4 +: 12], pin_read_words[1*4 +: 20]}),
      .DDRPHY_RDATA_H({pin_read_words[23*4 +: 20], pin_read_words[19*4 +: 12]}),
      .DDRPHY_DQ_L({pin_delayed[9:7], pin_delayed[5:1]}), .DDRPHY_DQ_H({pin_delayed[27:23], pin_delayed[21:19]}),
      .DDRPHY_MEM_RST(memory_reset_n), .MEM_RST_EN(memory_reset_off),
      .DQS_CLK_REGIONAL(cell_clock), .DQS_RST(cell_reset), .DQS_RST_TRAINING_N(cell_training_reset_n),
      .DDRPHY_GATEI_L(cell_clock_stop[0]), .DDRPHY_GATEI_H(cell_clock_stop[2]),
      .DQS_GATEI({cell_clock_stop[4:3], cell_clock_stop[1]}),
      .DDRPHY_WL_STEP_L(cell_write_step[0 +: 8]), .DDRPHY_WL_STEP_H(cell_write_step[16 +: 8]),
      .DQS_WL_STEP({cell_write_step[24 +: 16], cell_write_step[8 +: 8]}),
      .DDRPHY_WL_CTRL_L(cell_write_move[0 +: 3]), .DDRPHY_WL_CTRL_H(cell_write_move[6 +: 3]),
      .DQS_WL_CTRL({cell_write_move[9 +: 6], cell_write_move[3 +: 3]}),
      .DDRPHY_RDQS_STEP_L(cell_read_move[0 +: 3]), .DDRPHY_RDQS_STEP_H(cell_read_move[6 +: 3]),
      .DQS_RDEL_CTRL({cell_read_move[9 +: 6], cell_read_move[3 +: 3]}),
      .DDRPHY_DQS_GATE_CTRL_L(cell_gate[0 +: 2]), .DDRPHY_DQS_GATE_CTRL_H(cell_gate[8 +: 2]),
      .DQS_DQS_GATE_CTRL_TF2({cell_gate[10 +: 2], cell_gate[2 +: 2]}),
      .DQS_DQS_GATE_CTRL({cell_gate[12 +: 8], cell_gate[4 +: 4]}),
      .DDRPHY_READ_CLK_CTRL_L(cell_gate_position[0 +: 3]), .DDRPHY_READ_CLK_CTRL_H(cell_gate_position[6 +: 3]),
      .DQS_READ_CLK_CTRL({cell_gate_position[9 +: 6], cell_gate_position[3 +: 3]}),
      .DDRPHY_WL_OV_L(cell_write_end[0]), .DDRPHY_WL_OV_H(cell_write_end[2]),
      .DDRPHY_RDEL_OV_L(cell_read_end[0]), .DDRPHY_RDEL_OV_H(cell_read_end[2]),
      .DDRPHY_DGTS_L(cell_gate_status[0]), .DDRPHY_DGTS_H(cell_gate_status[2]),
      .DDRPHY_READ_VALID_L(cell_read_valid[0]), .DDRPHY_READ_VALID_H(cell_read_valid[2]),
      .DFI_ERROR(training_failed), .DFI_ERROR_INFO(training_failure),
      .DFI_INIT_START(dfi_init_start), .DFI_INIT_COMPLETE(dfi_init_complete), .DFI_RESET_N(dfi_reset_n),
      .DFI_CKE(dfi_cke), .DFI_DRAM_CLK_DISABLE(dfi_clock_disable), .DFI_FREQUENCY(dfi_frequency),
      .DFI_CS(dfi_cs), .DFI_RAS_N(dfi_ras_n), .DFI_CAS_N(dfi_cas_n), .DFI_WE_N(dfi_we_n), .DFI_ODT(dfi_odt),
      .DFI_BANK(dfi_bank), .DFI_ADDRESS(dfi_address),
      .DFI_WRDATA_EN(dfi_wrdata_en), .DFI_WRDATA_MASK(dfi_wrdata_mask), .DFI_WRDATA(dfi_wrdata),
      .DFI_RDDATA_EN(dfi_rddata_en), .DFI_RDDATA_VALID(dfi_rddata_valid), .DFI_RDDATA(dfi_rddata),
      .DFI_PHYUPD_REQ(dfi_phyupd_req), .DFI_PHYUPD_ACK(dfi_phyupd_ack), .DFI_PHYUPD_TYPE(dfi_phyupd_type),
      .DFI_CTRLUPD_REQ(dfi_ctrlupd_req), .DFI_CTRLUPD_ACK(dfi_ctrlupd_ack),
      .DFI_LP_REQ(dfi_lp_req), .DFI_LP_ACK(dfi_lp_ack), .DFI_LP_WAKEUP(dfi_lp_wakeup)
  );

  genvar n;
  generate
    for (n = 0; n < 5; n = n + 1) begin : memory_cell
      localparam IS_DATA = n == 0 || n == 2;
      GTP_DDC_E1 #(
          .DDC_MODE("HALF_RATE"), .CLKA_GATE_EN(IS_DATA ? "TRUE" : "FALSE"), .GATE_SEL(IS_DATA ? "TRUE" : "FALSE"),
          .R_MOVE_EN(IS_DATA ? "TRUE" : "FALSE"), .W_MOVE_EN(IS_DATA ? "TRUE" : "FALSE")
      ) u_cell (
          .CLKA(n < 3 ? clk_io_data : clk_io_address), .CLKB(cell_clock[n]), .CLKA_GATE(cell_clock_stop[n]),
          .RST(cell_reset[n]), .RST_TRAINING_N(cell_training_reset_n[n]), .DELAY_STEP1(dll_step),
          .DELAY_STEP0(cell_write_step[n*8 +: 8]), .W_LOAD_N(cell_write_move[n*3]), .W_MOVE(cell_write_move[n*3+1]),
          .W_DIRECTION(cell_write_move[n*3+2]), .R_LOAD_N(cell_read_move[n*3]), .R_MOVE(cell_read_move[n*3+1]),
          .R_DIRECTION(cell_read_move[n*3+2]), .DQS_GATE_CTRL(cell_gate[n*4 +: 4]),
          .READ_CLK_CTRL(cell_gate_position[n*3 +: 3]), .DQSI(cell_strobe[n]), .GATE_IN(),
          .DQSI_DELAY(cell_strobe_delayed[n]), .IFIFO_WADDR(cell_write_pointer[n*3 +: 3]),
          .IFIFO_RADDR(cell_read_pointer[n*3 +: 3]), .RCLK(cell_serial_clock[n]), .WCLK(cell_command_clock[n]),
          .WCLK_DELAY(cell_data_clock[n]), .WDELAY_OB(cell_write_end[n]), .RDELAY_OB(cell_read_end[n]),
          .DGTS(cell_gate_status[n]), .READ_VALID(cell_read_valid[n]), .DQS_DRIFT(cell_drift[n*2 +: 2]), .GATE_OUT(),
          .DRIFT_DETECT_ERR(), .DQS_DRIFT_STATUS()
      );
    end

    for (n = 0; n < PINS; n = n + 1) begin : pin
      localparam integer CELL = n < 10 ? 0 : n < 19 ? 1 : n < 29 ? 2 : n < 41 ? 3 : 4;
      localparam [5:0] SITE = PHY_PIN[n*6 +: 6];
      localparam IS_STROBE = n == 6 || n == 22;
      localparam IS_MASK = n == 0 || n == 28;
      localparam IS_DATA = (CELL == 0 || CELL == 2) && !IS_STROBE && !IS_MASK;
      wire pin_reset;
      wire serial;
      wire off;
      GTP_INV u_pad_logic_inverter (.I(phy_pin_reset_n[SITE]), .Z(pin_reset));
      GTP_OSERDES #(.OSERDES_MODE("OMSER4"), .TSDDR_INIT(IS_DATA || IS_STROBE)) u_serializer (
          .DI({pin_late_words[n*4 +: 4], pin_words[n*4 +: 4]}), .TI({2'b00, pin_off[n*2 +: 2]}),
          .RCLK(phy_pin_clock[SITE]), .SERCLK(cell_serial_clock[CELL]),
          .OCLK(IS_DATA || IS_MASK ? cell_data_clock[CELL] : cell_command_clock[CELL]),
          .RST(pin_reset), .DO(serial), .TQ(off)
      );
      if (IS_DATA) begin : data
        wire arrived;
        wire [3:0] unused_words;
        GTP_IOBUF #(.IOSTANDARD("SSTL15_I"), .TERM_DDR("ON")) u_pad (.IO(pins[n]), .I(serial), .T(off), .O(arrived));
        GTP_IODELAY u_delay (
            .DI(arrived), .LOAD_N(phy_input_delay[SITE*3+2]), .MOVE(phy_input_delay[SITE*3+1]),
            .DIRECTION(phy_input_delay[SITE*3]), .DO(pin_delayed[n]), .DELAY_OB()
        );
        GTP_ISERDES #(.ISERDES_MODE("IMDES4")) u_deserializer (
            .DI(pin_delayed[n]), .ICLK(cell_strobe_delayed[CELL]), .DESCLK(clk_io_data), .RCLK(phy_pin_clock[SITE]),
            .WADDR(cell_write_pointer[CELL*3 +: 3]), .RADDR(cell_read_pointer[CELL*3 +: 3]), .RST(pin_reset),
            .DO({pin_read_words[n*4 +: 4], unused_words})
        );
      end else if (IS_STROBE) begin : strobe
        GTP_IOBUFCO #(.IOSTANDARD("SSTL15D_I")) u_pad (
            .IO(pins[n]), .IOB(ddr_dqs_n[CELL/2]), .I(serial), .T(off), .O(cell_strobe[CELL])
        );
      end else if (n == PIN_CK) begin : clock
        GTP_OUTBUFTCO #(.IOSTANDARD("SSTL15D_I")) u_pad (.O(pins[n]), .OB(ddr_ck_n), .I(serial), .T(off));
      end else begin : command
        GTP_OUTBUFT #(.IOSTANDARD("SSTL15_I")) u_pad (.O(pins[n]), .I(serial), .T(off));
      end
    end
  endgenerate

  GTP_OUTBUFT #(.IOSTANDARD("SSTL15_I")) u_reset_pad (.O(ddr_reset_n), .I(memory_reset_n), .T(memory_reset_off));

endmodule
