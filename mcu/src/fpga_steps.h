/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_FPGA_STEPS_H
#define FNIRSI_DLA_FPGA_STEPS_H

#include <stdint.h>

#define FPGA_DESIGN_ID_DL16 16012u
#define FPGA_DESIGN_ID_DL32 32012u

#define FPGA_READ_WITHOUT_REPLY 1

struct FpgaPort {
  int (*write)(uint16_t reg, uint16_t value);
  int (*read)(uint16_t reg, uint16_t* value);
  void (*start_data)(uint16_t kept_blocks);
};

uint16_t fpga_design_for_model(uint8_t model);
uint8_t fpga_design_fault(const struct FpgaPort* port, uint16_t expected);
void fpga_show_idle(const struct FpgaPort* port);
void fpga_show_ready(const struct FpgaPort* port);
void fpga_stop(const struct FpgaPort* port);
uint32_t fpga_threshold_duty(int16_t centivolts);
int fpga_set_threshold(const struct FpgaPort* port, int16_t centivolts);
uint32_t fpga_pwm_period_ticks(uint32_t frequency_hz);
void fpga_set_pwm(const struct FpgaPort* port, const uint8_t* payload, uint16_t length);
int fpga_capture_supported(uint8_t rate_index, uint32_t channel_mask);
uint8_t fpga_start_capture(const struct FpgaPort* port, uint16_t design, uint8_t rate_index, int16_t centivolts,
                           uint32_t channel_mask, uint16_t kept_blocks);

#endif
