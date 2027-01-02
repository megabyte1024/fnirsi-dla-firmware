/*
 * SPDX-License-Identifier: MIT
 */

#include "fpga_steps.h"

#include "data_path.h"
#include "little_endian.h"
#include "model.h"

#define REG_CONTROL 0x0Bu
#define CONTROL_STOP 1u
#define CONTROL_RUN 0u
#define REG_ARM 0x97u
#define REG_LIGHT 0x42u
#define REG_DESIGN_ID 0xE1u
#define LIGHT_RED 6u
#define LIGHT_GREEN 5u
#define LIGHT_BLUE 3u
#define REG_THRESHOLD_FIRST 0x36u
#define THRESHOLD_PERIOD 1000u
#define THRESHOLD_PULSE_PERIOD 100u
#define THRESHOLD_PULSE_POSITIVE 100u
#define THRESHOLD_PULSE_NOT_POSITIVE 25u
#define THRESHOLD_PULSE_CHANGE_CENTIVOLTS 52
#define PWM_PORTS 4u
#define PWM_PORT_FIRST 0x10u
#define PWM_STOP_ALL 0x14u
#define PWM_START_BYTES 9u
#define PWM_FULL_DUTY 100u
#define PWM_CLOCK_HZ 200000000u
#define THRESHOLD_REGISTERS 8u
#define REG_RATE 0x0Au
#define RATE_INDEX_FASTEST 14u
#define REG_CHANNEL_COUNT 0x19u
#define REG_CHANNEL_ORDER_FIRST 0x1Au
#define CHANNELS 32u
#define CHANNEL_SLOTS 16u
#define REG_KEPT_BLOCKS 0xD1u

static int write_row(const struct FpgaPort* port, uint16_t first_register, const uint16_t* values, uint16_t count) {
  for (uint16_t i = 0; i < count; ++i) {
    if (port->write((uint16_t)(first_register + i), values[i]) != 0) return -1;
  }
  return 0;
}

uint32_t fpga_threshold_duty(int16_t centivolts) {
  const int32_t numerator = (centivolts > THRESHOLD_PULSE_CHANGE_CENTIVOLTS ? 22800 : 10490) - 25 * (int32_t)centivolts;
  return numerator < 0 ? 0u : (uint32_t)numerator / 22u;
}

uint16_t fpga_design_for_model(uint8_t model) {
  return model == MODEL_DL32 ? FPGA_DESIGN_ID_DL32 : FPGA_DESIGN_ID_DL16;
}

uint8_t fpga_design_fault(const struct FpgaPort* port, uint16_t expected) {
  uint16_t design = 0;
  if (port->read(REG_DESIGN_ID, &design) != 0) return DATA_FAULT_SETTING_LOST;
  return design == expected ? DATA_FAULT_NONE : DATA_FAULT_WRONG_DESIGN;
}

void fpga_show_idle(const struct FpgaPort* port) { port->write(REG_LIGHT, LIGHT_RED); }

void fpga_show_ready(const struct FpgaPort* port) { port->write(REG_LIGHT, LIGHT_GREEN); }

void fpga_stop(const struct FpgaPort* port) {
  port->write(REG_CONTROL, CONTROL_STOP);
  fpga_show_ready(port);
}

int fpga_set_threshold(const struct FpgaPort* port, int16_t centivolts) {
  const uint32_t duty = fpga_threshold_duty(centivolts);
  const uint16_t pulse =
      centivolts > THRESHOLD_PULSE_CHANGE_CENTIVOLTS ? THRESHOLD_PULSE_POSITIVE : THRESHOLD_PULSE_NOT_POSITIVE;
  const uint16_t values[THRESHOLD_REGISTERS] = {
      THRESHOLD_PERIOD, 0, (uint16_t)duty, (uint16_t)(duty >> 16), THRESHOLD_PULSE_PERIOD, 0, pulse, 0};
  return write_row(port, REG_THRESHOLD_FIRST, values, THRESHOLD_REGISTERS);
}

uint32_t fpga_pwm_period_ticks(uint32_t frequency_hz) {
  return frequency_hz == 0 ? 0u : (PWM_CLOCK_HZ + frequency_hz / 2u) / frequency_hz;
}

static uint32_t pwm_duty_ticks(uint32_t period_ticks, uint32_t duty_percent) {
  const uint32_t duty = duty_percent > PWM_FULL_DUTY ? PWM_FULL_DUTY : duty_percent;
  return (uint32_t)(((uint64_t)duty * period_ticks + PWM_FULL_DUTY / 2u) / PWM_FULL_DUTY);
}

static const uint16_t kPwmRegisters[PWM_PORTS][4] = {
    {0x2E, 0x2F, 0x30, 0x31},
    {0x32, 0x33, 0x34, 0x35},
    {0x5C, 0x5D, 0x5E, 0x60},
    {0x61, 0x62, 0x63, 0x64},
};

static void write_pair(const struct FpgaPort* port, const uint16_t* registers, uint32_t value) {
  port->write(registers[0], (uint16_t)value);
  port->write(registers[1], (uint16_t)(value >> 16));
}

void fpga_set_pwm(const struct FpgaPort* port, const uint8_t* payload, uint16_t length) {
  const uint8_t output = length > 0 ? payload[0] : 0u;
  const int known_output = output >= PWM_PORT_FIRST && output < PWM_PORT_FIRST + PWM_PORTS;
  if (length == 1 && known_output) {
    write_pair(port, &kPwmRegisters[output - PWM_PORT_FIRST][2], 0);
  } else if (length == 1 && output == PWM_STOP_ALL) {
    for (uint16_t i = 0; i < PWM_PORTS; ++i) write_pair(port, &kPwmRegisters[i][2], 0);
  } else if (length >= PWM_START_BYTES && known_output) {
    const uint16_t* registers = kPwmRegisters[output - PWM_PORT_FIRST];
    const uint32_t period = fpga_pwm_period_ticks(little_endian32(payload + 1));
    const uint32_t high = pwm_duty_ticks(period, little_endian32(payload + 5));
    write_pair(port, &registers[0], period - high);
    write_pair(port, &registers[2], high);
  }
}

static const uint16_t kSampleSpacingNsOfRateCode[RATE_INDEX_FASTEST + 1u] = {1,  2,  4,  5,   8,   10,   20, 25,
                                                                              40, 50, 100, 200, 250, 500, 1000};

static uint16_t selected_lanes(uint32_t mask) {
  uint16_t count = 0;
  uint32_t bits;
  for (bits = mask; bits != 0; bits &= bits - 1u) ++count;
  if (count == 1) return 1;
  if (count <= 2) return 2;
  if (count <= 4) return 4;
  if (count <= 8) return 8;
  if (count <= 16) return 16;
  return 32;
}

static uint16_t channel_count_code(uint32_t mask) {
  switch (selected_lanes(mask)) {
    case 1:
      return 0x50;
    case 2:
      return 0x00;
    case 4:
      return 0x10;
    case 8:
      return 0x20;
    case 16:
      return 0x30;
    default:
      return 0x40;
  }
}

static int channel_selected(uint32_t mask, uint8_t channel) { return (mask >> channel & 1u) != 0; }

static int write_channel_order(const struct FpgaPort* port, uint32_t mask) {
  uint8_t order[CHANNELS];
  uint16_t values[CHANNEL_SLOTS / 2u];
  uint8_t filled = 0;
  uint8_t channel;
  uint16_t i;
  if (selected_lanes(mask) > CHANNEL_SLOTS) mask = 0xFFFFFFFFu;
  for (channel = 0; channel < CHANNELS; ++channel) {
    if (channel_selected(mask, channel)) order[filled++] = channel;
  }
  for (channel = 0; channel < CHANNELS; ++channel) {
    if (!channel_selected(mask, channel)) order[filled++] = channel;
  }
  for (i = 0; i < CHANNEL_SLOTS / 2u; ++i) values[i] = (uint16_t)(order[2u * i] | (order[2u * i + 1u] << 8));
  return write_row(port, REG_CHANNEL_ORDER_FIRST, values, CHANNEL_SLOTS / 2u);
}

static int write_capture_settings(const struct FpgaPort* port, uint8_t rate_index, int16_t centivolts,
                                  uint32_t channel_mask, uint16_t kept_blocks) {
  const uint16_t rate_code = rate_index <= RATE_INDEX_FASTEST ? (uint16_t)(RATE_INDEX_FASTEST - rate_index) : 0u;
  if (fpga_set_threshold(port, centivolts) != 0) return -1;
  if (port->write(REG_RATE, rate_code) != 0) return -1;
  if (port->write(REG_CHANNEL_COUNT, channel_count_code(channel_mask)) != 0) return -1;
  if (write_channel_order(port, channel_mask) != 0) return -1;
  if (port->write(REG_KEPT_BLOCKS, kept_blocks) != 0) return -1;
  return port->write(REG_LIGHT, LIGHT_BLUE);
}

uint8_t fpga_start_capture(const struct FpgaPort* port, uint16_t design, uint8_t rate_index, int16_t centivolts,
                           uint32_t channel_mask, uint16_t kept_blocks) {
  if (port->write(REG_CONTROL, CONTROL_STOP) != 0) return DATA_FAULT_SETTING_LOST;
  const uint8_t fault = fpga_design_fault(port, design);
  if (fault != DATA_FAULT_NONE) return fault;
  if (write_capture_settings(port, rate_index, centivolts, channel_mask, kept_blocks) != 0) {
    return DATA_FAULT_SETTING_LOST;
  }
  port->start_data(kept_blocks);
  if (port->write(REG_ARM, 1) != 0 || port->write(REG_CONTROL, CONTROL_RUN) != 0) return DATA_FAULT_SETTING_LOST;
  return DATA_FAULT_NONE;
}

int fpga_capture_supported(uint8_t rate_index, uint32_t channel_mask) {
  if (rate_index > RATE_INDEX_FASTEST) return 0;
  return selected_lanes(channel_mask) <= 2u * kSampleSpacingNsOfRateCode[RATE_INDEX_FASTEST - rate_index];
}
