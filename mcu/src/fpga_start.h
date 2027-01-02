/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_FPGA_START_H
#define FNIRSI_DLA_FPGA_START_H

#include <stdint.h>

struct FpgaPort;

extern const struct FpgaPort fpga_port;

int fpga_register_read(uint16_t reg, uint32_t* word);
void fpga_start_before_usb(const struct FpgaPort* port, uint16_t design);

#endif
