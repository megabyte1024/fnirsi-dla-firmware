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
#define REG_LIGHT 0x42u
#define REG_DESIGN_ID 0xE1u
#define LIGHT_RED 6u
#define LIGHT_GREEN 5u
#define LIGHT_BLUE 3u
#define REG_OUTPUTS 0x60u
#define WORDS_OF_OUTPUT 4u
#define THRESHOLD_LEVEL_OUTPUT 4u
#define THRESHOLD_PULSE_OUTPUT 5u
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
#define REG_SPACING 0x0Au
#define RATES 15u
#define REG_LANES 0x19u
#define REG_CHANNEL_ORDER_FIRST 0x20u
#define CHANNELS 32u
#define ALL_CHANNELS 0xFFFFFFFFu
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
  const int result = port->read(REG_DESIGN_ID, &design);
  if (result == FPGA_READ_WITHOUT_REPLY) return DATA_FAULT_WRONG_DESIGN;
  if (result != 0) return DATA_FAULT_SETTING_LOST;
  return design == expected ? DATA_FAULT_NONE : DATA_FAULT_WRONG_DESIGN;
}

void fpga_show_idle(const struct FpgaPort* port) { port->write(REG_LIGHT, LIGHT_RED); }

void fpga_show_ready(const struct FpgaPort* port) { port->write(REG_LIGHT, LIGHT_GREEN); }

void fpga_stop(const struct FpgaPort* port) {
  port->write(REG_CONTROL, CONTROL_STOP);
  fpga_show_ready(port);
}

static int set_output(const struct FpgaPort* port, uint8_t output, uint32_t low_ticks, uint32_t high_ticks) {
  const uint32_t low = low_ticks - 2u;
  const uint32_t high = high_ticks - 2u;
  const uint16_t words[WORDS_OF_OUTPUT] = {(uint16_t)low, (uint16_t)(low >> 16), (uint16_t)high, (uint16_t)(high >> 16)};
  return write_row(port, (uint16_t)(REG_OUTPUTS + WORDS_OF_OUTPUT * output), words, WORDS_OF_OUTPUT);
}

static void stop_output(const struct FpgaPort* port, uint8_t output) { set_output(port, output, 1, 0); }

int fpga_set_threshold(const struct FpgaPort* port, int16_t centivolts) {
  const uint32_t duty = fpga_threshold_duty(centivolts);
  const uint32_t level = duty < THRESHOLD_PERIOD ? duty : THRESHOLD_PERIOD;
  const uint32_t pulse =
      centivolts > THRESHOLD_PULSE_CHANGE_CENTIVOLTS ? THRESHOLD_PULSE_POSITIVE : THRESHOLD_PULSE_NOT_POSITIVE;
  if (set_output(port, THRESHOLD_LEVEL_OUTPUT, THRESHOLD_PERIOD - level, level) != 0) return -1;
  return set_output(port, THRESHOLD_PULSE_OUTPUT, THRESHOLD_PULSE_PERIOD - pulse, pulse);
}

uint32_t fpga_pwm_period_ticks(uint32_t frequency_hz) {
  return frequency_hz == 0 ? 0u : (PWM_CLOCK_HZ + frequency_hz / 2u) / frequency_hz;
}

static uint32_t pwm_duty_ticks(uint32_t period_ticks, uint32_t duty_percent) {
  const uint32_t duty = duty_percent > PWM_FULL_DUTY ? PWM_FULL_DUTY : duty_percent;
  return (uint32_t)(((uint64_t)duty * period_ticks + PWM_FULL_DUTY / 2u) / PWM_FULL_DUTY);
}

void fpga_set_pwm(const struct FpgaPort* port, const uint8_t* payload, uint16_t length) {
  const uint8_t command = length > 0 ? payload[0] : 0u;
  const uint8_t output = (uint8_t)(command - PWM_PORT_FIRST);
  if (length == 1 && command == PWM_STOP_ALL) {
    for (uint8_t i = 0; i < PWM_PORTS; ++i) stop_output(port, i);
  } else if (length == 1 && output < PWM_PORTS) {
    stop_output(port, output);
  } else if (length >= PWM_START_BYTES && output < PWM_PORTS) {
    const uint32_t period = fpga_pwm_period_ticks(little_endian32(payload + 1));
    const uint32_t high = pwm_duty_ticks(period, little_endian32(payload + 5));
    if (period == 0) {
      stop_output(port, output);
    } else {
      set_output(port, output, period - high, high);
    }
  }
}

static const uint16_t kSampleSpacingNs[RATES] = {1000, 500, 250, 200, 100, 50, 40, 25, 20, 10, 8, 5, 4, 2, 1};

static uint16_t lanes_log2(uint32_t mask) {
  uint32_t count = 0;
  uint16_t log2 = 0;
  for (; mask != 0; mask &= mask - 1u) ++count;
  while (1u << log2 < count) ++log2;
  return log2;
}

static uint8_t* append_channels(uint8_t* order, uint32_t mask) {
  for (uint8_t channel = 0; channel < CHANNELS; ++channel) {
    if ((mask >> channel & 1u) != 0) *order++ = channel;
  }
  return order;
}

static int write_channel_order(const struct FpgaPort* port, uint32_t mask) {
  uint8_t order[CHANNELS];
  uint16_t pairs[CHANNELS / 2u];
  append_channels(append_channels(order, mask), ~mask);
  for (uint32_t i = 0; i < CHANNELS / 2u; ++i) pairs[i] = (uint16_t)(order[2u * i] | order[2u * i + 1u] << 8);
  return write_row(port, REG_CHANNEL_ORDER_FIRST, pairs, CHANNELS / 2u);
}

static int write_capture_settings(const struct FpgaPort* port, uint8_t rate_index, int16_t centivolts,
                                  uint32_t channel_mask, uint16_t kept_blocks) {
  const uint16_t lanes = lanes_log2(channel_mask);
  if (fpga_set_threshold(port, centivolts) != 0) return -1;
  if (port->write(REG_SPACING, kSampleSpacingNs[rate_index]) != 0) return -1;
  if (port->write(REG_LANES, lanes) != 0) return -1;
  if (write_channel_order(port, 1u << lanes == CHANNELS ? ALL_CHANNELS : channel_mask) != 0) return -1;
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
  return port->write(REG_CONTROL, CONTROL_RUN) == 0 ? DATA_FAULT_NONE : DATA_FAULT_SETTING_LOST;
}

int fpga_capture_supported(uint8_t rate_index, uint32_t channel_mask) {
  return rate_index < RATES && 1u << lanes_log2(channel_mask) <= 2u * kSampleSpacingNs[rate_index];
}
