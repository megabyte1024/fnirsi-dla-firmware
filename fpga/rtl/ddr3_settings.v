/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module ddr3_settings (
    input  wire         clk,
    input  wire [6:0]   index,
    output reg  [44:0]  setting = 45'd0
);

  localparam WRITE = 1'b1;
  localparam READ = 1'b0;
  localparam [11:0] MSTR = 12'h000, STAT = 12'h004, PWRCTL = 12'h030, HWLPCTL = 12'h038, RFSHCTL0 = 12'h050,
                    RFSHCTL3 = 12'h060, RFSHTMG = 12'h064, CRCPARCTL0 = 12'h0C0, INIT0 = 12'h0D0, INIT1 = 12'h0D4,
                    INIT3 = 12'h0DC, INIT4 = 12'h0E0, INIT5 = 12'h0E4, DRAMTMG0 = 12'h100, DRAMTMG1 = 12'h104,
                    DRAMTMG2 = 12'h108, DRAMTMG3 = 12'h10C, DRAMTMG4 = 12'h110, DRAMTMG5 = 12'h114, DRAMTMG7 = 12'h11C,
                    DRAMTMG8 = 12'h120, ZQCTL0 = 12'h180, ZQCTL1 = 12'h184, DFITMG0 = 12'h190, DFITMG1 = 12'h194,
                    DFILPCFG0 = 12'h198, DFIUPD0 = 12'h1A0, DFIUPD2 = 12'h1A8, DFIMISC = 12'h1B0, DFIPHYMSTR = 12'h1C4,
                    ADDRMAP1 = 12'h204, ADDRMAP2 = 12'h208, ADDRMAP3 = 12'h20C, ADDRMAP4 = 12'h210, ADDRMAP5 = 12'h214,
                    ADDRMAP6 = 12'h218, ADDRMAP7 = 12'h21C, ODTCFG = 12'h240, ODTMAP = 12'h244, SCHED = 12'h250,
                    SCHED1 = 12'h254, PERFLPR1 = 12'h264, PERFWR1 = 12'h26C, PCCFG = 12'h400, PCFGW_0 = 12'h408,
                    PCTRL_0 = 12'h490, PCFGR_1 = 12'h4B4, PCTRL_1 = 12'h540, PCTRL_2 = 12'h5F0;

  always @(posedge clk)
    case (index)
      7'd0:  setting <= {WRITE, MSTR, 32'h0004_0001};
      7'd1:  setting <= {WRITE, PWRCTL, 32'h0000_0000};
      7'd2:  setting <= {WRITE, HWLPCTL, 32'h0000_0000};
      7'd3:  setting <= {WRITE, RFSHCTL0, 32'h0021_0000};
      7'd4:  setting <= {WRITE, RFSHCTL3, 32'h0000_0000};
      7'd5:  setting <= {WRITE, RFSHTMG, 32'h0030_0034};
      7'd6:  setting <= {WRITE, CRCPARCTL0, 32'h0000_0000};
      7'd7:  setting <= {WRITE, INIT0, 32'h4002_0001};
      7'd8:  setting <= {WRITE, INIT1, 32'h0001_0000};
      7'd9:  setting <= {WRITE, INIT3, 32'h1520_0014};
      7'd10: setting <= {WRITE, INIT4, 32'h0000_0000};
      7'd11: setting <= {WRITE, INIT5, 32'h0008_0000};
      7'd12: setting <= {WRITE, DRAMTMG0, 32'h0A0A_0D08};
      7'd13: setting <= {WRITE, DRAMTMG1, 32'h0002_040B};
      7'd14: setting <= {WRITE, DRAMTMG2, 32'h0505_0407};
      7'd15: setting <= {WRITE, DRAMTMG3, 32'h0000_2006};
      7'd16: setting <= {WRITE, DRAMTMG4, 32'h0102_0204};
      7'd17: setting <= {WRITE, DRAMTMG5, 32'h0303_0202};
      7'd18: setting <= {WRITE, DRAMTMG7, 32'h0000_0303};
      7'd19: setting <= {WRITE, DRAMTMG8, 32'h0000_0802};
      7'd20: setting <= {WRITE, ZQCTL0, 32'h0080_0020};
      7'd21: setting <= {WRITE, ZQCTL1, 32'h0000_4C4B};
      7'd22: setting <= {WRITE, DFITMG0, 32'h0204_8009};
      7'd23: setting <= {WRITE, DFITMG1, 32'h0005_0505};
      7'd24: setting <= {WRITE, DFILPCFG0, 32'h0700_0000};
      7'd25: setting <= {WRITE, DFIUPD0, 32'hC040_0003};
      7'd26: setting <= {WRITE, DFIUPD2, 32'h8000_0000};
      7'd27: setting <= {WRITE, DFIMISC, 32'h0000_0001};
      7'd28: setting <= {WRITE, DFIPHYMSTR, 32'h0000_0000};
      7'd29: setting <= {WRITE, ADDRMAP1, 32'h0008_0808};
      7'd30: setting <= {WRITE, ADDRMAP2, 32'h0000_0000};
      7'd31: setting <= {WRITE, ADDRMAP3, 32'h0000_0000};
      7'd32: setting <= {WRITE, ADDRMAP4, 32'h0000_1F1F};
      7'd33: setting <= {WRITE, ADDRMAP5, 32'h0707_0707};
      7'd34: setting <= {WRITE, ADDRMAP6, 32'h0F07_0707};
      7'd35: setting <= {WRITE, ADDRMAP7, 32'h0000_0F0F};
      7'd36: setting <= {WRITE, ODTCFG, 32'h0600_0600};
      7'd37: setting <= {WRITE, ODTMAP, 32'h0000_0001};
      7'd38: setting <= {WRITE, SCHED, 32'h0000_0F05};
      7'd39: setting <= {WRITE, SCHED1, 32'h0000_0000};
      7'd40: setting <= {WRITE, PERFLPR1, 32'h1000_0080};
      7'd41: setting <= {WRITE, PERFWR1, 32'h1000_0040};
      7'd42: setting <= {WRITE, PCCFG, 32'h0000_0001};
      7'd43: setting <= {WRITE, PCFGW_0, 32'h0000_6000};
      7'd44: setting <= {WRITE, PCTRL_0, 32'h0000_0001};
      7'd45: setting <= {WRITE, PCFGR_1, 32'h0000_50FF};
      7'd46: setting <= {WRITE, PCTRL_1, 32'h0000_0001};
      7'd47: setting <= {WRITE, PCTRL_2, 32'h0000_0000};
      default: setting <= {READ, STAT, 32'd0};
    endcase

endmodule
