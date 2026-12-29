/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_FPGA_START_H
#define FNIRSI_DLA_FPGA_START_H

#include <stdint.h>

#include "fpga_steps.h"

int fpga_register_read(uint16_t reg, uint32_t* word);
int fpga_register_write(uint16_t reg, uint16_t value);
struct FpgaPort fpga_port_to_hardware(void (*start_failed)(uint8_t fault));
void fpga_start_before_usb(struct FpgaRunner* runner, struct FpgaQueue* queue, const struct FpgaPort* port,
                           uint16_t design);

#endif
