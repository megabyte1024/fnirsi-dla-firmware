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
#define DESIGN_TIMEOUT_MS 3000u
#define REG_THRESHOLD_PERIOD_LOW 0x36u
#define THRESHOLD_PERIOD 1000u
#define THRESHOLD_PULSE_POSITIVE 100u
#define THRESHOLD_PULSE_NOT_POSITIVE 25u
#define THRESHOLD_PULSE_CHANGE_CENTIVOLTS 52
#define PWM_PORTS 4u
#define PWM_PORT_FIRST 0x10u
#define PWM_STOP_ALL 0x14u
#define PWM_START_BYTES 9u
#define PWM_FULL_DUTY 100u
#define PWM_CLOCK_HZ 200000000u
#define THRESHOLD_STEPS 8u
#define REG_RATE 0x0Au
#define RATE_INDEX_FASTEST 14u
#define REG_CHANNEL_COUNT 0x19u
#define REG_CHANNEL_ORDER_FIRST 0x1Au
#define CHANNELS 32u
#define CHANNEL_SLOTS 16u
#define REG_KEPT_BLOCKS 0xD1u
#define KEPT_BLOCKS_STEPS 1u

#define WRITE(reg, value) {FPGA_STEP_WRITE, (reg), (value)}
#define AWAIT_DESIGN(id, ms) {FPGA_STEP_AWAIT_DESIGN, (id), (ms)}
#define IDLE_BEFORE_RELOAD_MS 1000u
#define NO_DESIGN 0u
#define IDLE(ms) {FPGA_STEP_IDLE, 0u, (ms)}
#define RELOAD_FPGA {FPGA_STEP_RELOAD_FPGA, 0u, 0u}
#define LOOK(light) WRITE(REG_LIGHT, (light))
#define IDLE_LOOK LOOK(LIGHT_RED)
#define READY_LOOK LOOK(LIGHT_GREEN)
#define COUNT(steps) ((uint16_t)(sizeof(steps) / sizeof((steps)[0])))

static uint16_t free_steps(const struct FpgaQueue* queue) { return (uint16_t)(FPGA_QUEUE_STEPS - queue->count); }

static void copy_step(struct FpgaStep* to, const struct FpgaStep* from) {
  to->kind = from->kind;
  to->reg = from->reg;
  to->value = from->value;
}

static void push_unchecked(struct FpgaQueue* queue, const struct FpgaStep* step) {
  copy_step(&queue->steps[(queue->head + queue->count) % FPGA_QUEUE_STEPS], step);
  ++queue->count;
}

static int push_all(struct FpgaQueue* queue, const struct FpgaStep* steps, uint16_t count) {
  uint16_t i;
  if (free_steps(queue) < count) return -1;
  for (i = 0; i < count; ++i) push_unchecked(queue, &steps[i]);
  return 0;
}

int fpga_queue_push(struct FpgaQueue* queue, uint8_t kind, uint16_t reg, uint16_t value) {
  const struct FpgaStep step = {kind, reg, value};
  return push_all(queue, &step, 1);
}

int fpga_queue_pop(struct FpgaQueue* queue, struct FpgaStep* step) {
  if (queue->count == 0) return -1;
  copy_step(step, &queue->steps[queue->head]);
  queue->head = (uint16_t)((queue->head + 1u) % FPGA_QUEUE_STEPS);
  --queue->count;
  return 0;
}

uint32_t fpga_threshold_duty(int16_t centivolts) {
  const int32_t numerator = (centivolts > THRESHOLD_PULSE_CHANGE_CENTIVOLTS ? 22800 : 10490) - 25 * (int32_t)centivolts;
  return numerator < 0 ? 0u : (uint32_t)numerator / 22u;
}

uint16_t fpga_design_for_model(uint8_t model) {
  return model == MODEL_DL32 ? FPGA_DESIGN_ID_DL32 : FPGA_DESIGN_ID_DL16;
}

int fpga_queue_startup(struct FpgaQueue* queue, uint16_t design) {
  // WHY: Unplugged after a capture, inputs read a constant 1 until a loaded FPGA idles and loses its supply.
  const struct FpgaStep kSteps[] = {
      AWAIT_DESIGN(design, DESIGN_TIMEOUT_MS),
      IDLE(IDLE_BEFORE_RELOAD_MS),
      RELOAD_FPGA,
      AWAIT_DESIGN(design, DESIGN_TIMEOUT_MS),
      IDLE_LOOK,
  };
  return push_all(queue, kSteps, COUNT(kSteps));
}

static int data_start_queued(const struct FpgaQueue* queue) {
  uint16_t i;
  for (i = 0; i < queue->count; ++i) {
    if (queue->steps[(queue->head + i) % FPGA_QUEUE_STEPS].kind == FPGA_STEP_DATA_START) return 1;
  }
  return 0;
}

int fpga_queue_stop(struct FpgaQueue* queue) {
  static const struct FpgaStep kSteps[] = {
      WRITE(REG_CONTROL, CONTROL_STOP),
      READY_LOOK,
  };
  static const struct FpgaStep kStepsAfterQueuedStart[] = {
      WRITE(REG_CONTROL, CONTROL_STOP),
      {FPGA_STEP_DATA_STOP, 0u, 0u},
      READY_LOOK,
  };
  if (data_start_queued(queue)) return push_all(queue, kStepsAfterQueuedStart, COUNT(kStepsAfterQueuedStart));
  return push_all(queue, kSteps, COUNT(kSteps));
}

int fpga_queue_exit(struct FpgaQueue* queue) {
  static const struct FpgaStep kSteps[] = {IDLE_LOOK};
  return push_all(queue, kSteps, COUNT(kSteps));
}

int fpga_queue_ready(struct FpgaQueue* queue) {
  static const struct FpgaStep kSteps[] = {READY_LOOK};
  return push_all(queue, kSteps, COUNT(kSteps));
}

static uint16_t add_write(struct FpgaStep* steps, uint16_t count, uint16_t reg, uint16_t value) {
  steps[count].kind = FPGA_STEP_WRITE;
  steps[count].reg = reg;
  steps[count].value = value;
  return (uint16_t)(count + 1u);
}

static uint16_t add_threshold(struct FpgaStep* steps, uint16_t count, int16_t centivolts) {
  const uint32_t duty = fpga_threshold_duty(centivolts);
  count = add_write(steps, count, REG_THRESHOLD_PERIOD_LOW, THRESHOLD_PERIOD);
  count = add_write(steps, count, 0x37, 0);
  count = add_write(steps, count, 0x38, (uint16_t)(duty & 0xFFFFu));
  count = add_write(steps, count, 0x39, (uint16_t)(duty >> 16));
  count = add_write(steps, count, 0x3A, 100);
  count = add_write(steps, count, 0x3B, 0);
  count = add_write(steps, count, 0x3C,
                    (uint16_t)(centivolts > THRESHOLD_PULSE_CHANGE_CENTIVOLTS ? THRESHOLD_PULSE_POSITIVE
                                                                               : THRESHOLD_PULSE_NOT_POSITIVE));
  return add_write(steps, count, 0x3D, 0);
}

int fpga_queue_threshold(struct FpgaQueue* queue, int16_t centivolts) {
  struct FpgaStep steps[THRESHOLD_STEPS];
  return push_all(queue, steps, add_threshold(steps, 0, centivolts));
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

static uint16_t add_pair(struct FpgaStep* steps, uint16_t count, const uint16_t* registers, uint32_t value) {
  count = add_write(steps, count, registers[0], (uint16_t)(value & 0xFFFFu));
  return add_write(steps, count, registers[1], (uint16_t)(value >> 16));
}

int fpga_queue_pwm(struct FpgaQueue* queue, const uint8_t* payload, uint16_t length) {
  struct FpgaStep steps[2 * PWM_PORTS];
  uint16_t count = 0;
  const uint8_t port = length > 0 ? payload[0] : 0u;
  const int known_port = port >= PWM_PORT_FIRST && port < PWM_PORT_FIRST + PWM_PORTS;
  if (length == 1 && known_port) {
    count = add_pair(steps, count, &kPwmRegisters[port - PWM_PORT_FIRST][2], 0);
  } else if (length == 1 && port == PWM_STOP_ALL) {
    uint16_t i;
    for (i = 0; i < PWM_PORTS; ++i) count = add_pair(steps, count, &kPwmRegisters[i][2], 0);
  } else if (length >= PWM_START_BYTES && known_port) {
    const uint16_t* registers = kPwmRegisters[port - PWM_PORT_FIRST];
    const uint32_t period = fpga_pwm_period_ticks(little_endian32(payload + 1));
    const uint32_t high = pwm_duty_ticks(period, little_endian32(payload + 5));
    count = add_pair(steps, count, &registers[0], period - high);
    count = add_pair(steps, count, &registers[2], high);
  }
  return push_all(queue, steps, count);
}

#define START_END_STEPS 2u
#define CAPTURE_LOOK_STEPS 1u
#define CAPTURE_START_STEPS \
  (2u + THRESHOLD_STEPS + 2u + CHANNEL_SLOTS / 2u + KEPT_BLOCKS_STEPS + CAPTURE_LOOK_STEPS + 1u + START_END_STEPS)

static void put(struct FpgaQueue* queue, uint8_t kind, uint16_t reg, uint16_t value) {
  const struct FpgaStep step = {kind, reg, value};
  push_unchecked(queue, &step);
}

static void put_setting(struct FpgaQueue* queue, uint16_t reg, uint16_t value) {
  put(queue, FPGA_STEP_START_SETTING, reg, value);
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

static void put_channel_order(struct FpgaQueue* queue, uint32_t mask) {
  uint8_t order[CHANNELS];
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
  for (i = 0; i < CHANNEL_SLOTS / 2u; ++i) {
    put_setting(queue, (uint16_t)(REG_CHANNEL_ORDER_FIRST + i),
                (uint16_t)(order[2u * i] | (order[2u * i + 1u] << 8)));
  }
}

int fpga_queue_capture_start(struct FpgaQueue* queue, uint16_t design, uint8_t rate_index, int16_t centivolts,
                             uint32_t channel_mask, uint16_t kept_blocks) {
  struct FpgaStep threshold[THRESHOLD_STEPS];
  uint16_t i;
  if (free_steps(queue) < CAPTURE_START_STEPS) return -1;
  add_threshold(threshold, 0, centivolts);
  put(queue, FPGA_STEP_START_BEGIN, REG_CONTROL, CONTROL_STOP);
  put(queue, FPGA_STEP_START_CHECK_DESIGN, REG_DESIGN_ID, design);
  for (i = 0; i < THRESHOLD_STEPS; ++i) put_setting(queue, threshold[i].reg, threshold[i].value);
  put_setting(queue, REG_RATE,
              rate_index <= RATE_INDEX_FASTEST ? (uint16_t)(RATE_INDEX_FASTEST - rate_index) : 0u);
  put_setting(queue, REG_CHANNEL_COUNT, channel_count_code(channel_mask));
  put_channel_order(queue, channel_mask);
  put_setting(queue, REG_KEPT_BLOCKS, kept_blocks);
  put_setting(queue, REG_LIGHT, LIGHT_BLUE);
  put(queue, FPGA_STEP_DATA_START, 0, kept_blocks);
  put_setting(queue, REG_ARM, 1);
  put_setting(queue, REG_CONTROL, CONTROL_RUN);
  return 0;
}

int fpga_capture_supported(uint8_t rate_index, uint32_t channel_mask) {
  if (rate_index > RATE_INDEX_FASTEST) return 0;
  return selected_lanes(channel_mask) <= 2u * kSampleSpacingNsOfRateCode[RATE_INDEX_FASTEST - rate_index];
}

static int write_or_repeat(const struct FpgaPort* port, const struct FpgaStep* step) {
  return port->write(step->reg, step->value) == 0 || port->write(step->reg, step->value) == 0;
}

static uint8_t design_fault(const struct FpgaPort* port, uint16_t expected) {
  uint16_t design = 0;
  if (port->read(REG_DESIGN_ID, &design) != 0 && port->read(REG_DESIGN_ID, &design) != 0) {
    return DATA_FAULT_SETTING_LOST;
  }
  return design == expected ? DATA_FAULT_NONE : DATA_FAULT_WRONG_DESIGN;
}

static void drop_rest_of_start(struct FpgaQueue* queue) {
  struct FpgaStep dropped;
  while (queue->count != 0 && (queue->steps[queue->head].kind == FPGA_STEP_START_CHECK_DESIGN ||
                               queue->steps[queue->head].kind == FPGA_STEP_START_SETTING ||
                               queue->steps[queue->head].kind == FPGA_STEP_DATA_START)) {
    fpga_queue_pop(queue, &dropped);
  }
}

static void start_wait(struct FpgaRunner* runner, const struct FpgaPort* port, uint32_t ms, uint16_t design) {
  runner->wait_start_ms = port->now_ms();
  runner->wait_ms = ms;
  runner->awaited_design = design;
  runner->waiting = 1;
}

void fpga_runner_poll(struct FpgaRunner* runner, struct FpgaQueue* queue, const struct FpgaPort* port) {
  struct FpgaStep step;
  if (runner->waiting) {
    uint16_t design = 0;
    const int answered = runner->awaited_design != NO_DESIGN && port->read(REG_DESIGN_ID, &design) == 0 &&
                         design == runner->awaited_design;
    if (!answered && (uint32_t)(port->now_ms() - runner->wait_start_ms) < runner->wait_ms) return;
    runner->waiting = 0;
  }
  while (fpga_queue_pop(queue, &step) == 0) {
    switch (step.kind) {
      case FPGA_STEP_WRITE:
        write_or_repeat(port, &step);
        break;
      case FPGA_STEP_START_CHECK_DESIGN: {
        const uint8_t fault = design_fault(port, step.value);
        if (fault != DATA_FAULT_NONE) {
          drop_rest_of_start(queue);
          port->start_failed(fault);
        }
        break;
      }
      case FPGA_STEP_START_BEGIN:
      case FPGA_STEP_START_SETTING:
        if (!write_or_repeat(port, &step)) {
          drop_rest_of_start(queue);
          port->start_failed(DATA_FAULT_SETTING_LOST);
        }
        break;
      case FPGA_STEP_DATA_START:
        port->start_data(step.value);
        break;
      case FPGA_STEP_DATA_STOP:
        port->stop_data();
        break;
      case FPGA_STEP_RELOAD_FPGA:
        port->reload_fpga();
        break;
      case FPGA_STEP_AWAIT_DESIGN:
        start_wait(runner, port, step.value, step.reg);
        return;
      case FPGA_STEP_IDLE:
        start_wait(runner, port, step.value, NO_DESIGN);
        return;
    }
  }
}
