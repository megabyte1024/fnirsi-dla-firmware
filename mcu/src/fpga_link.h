/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_FPGA_LINK_H
#define FNIRSI_DLA_FPGA_LINK_H

#include <stdint.h>

enum FpgaLinkResult : int8_t {
  kFpgaLinkOk = 0,
  kFpgaLinkSendTimeout = -1,
  kFpgaLinkReplyTimeout = -2,
  kFpgaLinkBadReply = -3,
};

struct FpgaLinkReply {
  uint32_t word;
  uint16_t length0;
  uint16_t length1;
  uint8_t status;
};

void fpga_link_init(void);
void fpga_link_toggle_pb23(void);
void fpga_link_set_pb24(uint8_t level);
void fpga_link_reload_fpga(void);
enum FpgaLinkResult fpga_link_write(uint16_t reg, uint16_t value);
void fpga_link_note_transmit_done(void);
void fpga_link_clear_receive_sequence(void);
enum FpgaLinkResult fpga_link_read(uint16_t reg, struct FpgaLinkReply* reply);

#endif
