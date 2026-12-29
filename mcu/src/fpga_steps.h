/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_FPGA_STEPS_H
#define FNIRSI_DLA_FPGA_STEPS_H

#include <stdint.h>

#define FPGA_QUEUE_STEPS 512u
#define FPGA_STEP_WRITE 0u
#define FPGA_STEP_AWAIT_DESIGN 1u
#define FPGA_STEP_DATA_START 2u
#define FPGA_STEP_DATA_STOP 3u
#define FPGA_STEP_START_BEGIN 4u
#define FPGA_STEP_START_SETTING 5u
#define FPGA_STEP_START_CHECK_DESIGN 6u
#define FPGA_STEP_IDLE 7u
#define FPGA_STEP_RELOAD_FPGA 8u
#define FPGA_DESIGN_ID_DL16 16009u
#define FPGA_DESIGN_ID_DL32 32009u

struct FpgaStep {
  uint8_t kind;
  uint16_t reg;
  uint16_t value;
};

struct FpgaQueue {
  struct FpgaStep steps[FPGA_QUEUE_STEPS];
  uint16_t head;
  uint16_t count;
};

struct FpgaPort {
  int (*write)(uint16_t reg, uint16_t value);
  int (*read)(uint16_t reg, uint16_t* value);
  uint32_t (*now_ms)(void);
  void (*start_data)(uint16_t kept_blocks);
  void (*stop_data)(void);
  void (*start_failed)(uint8_t fault);
  void (*reload_fpga)(void);
};

struct FpgaRunner {
  uint32_t wait_start_ms;
  uint32_t wait_ms;
  uint8_t waiting;
  uint16_t awaited_design;
};

int fpga_queue_push(struct FpgaQueue* queue, uint8_t kind, uint16_t reg, uint16_t value);
int fpga_queue_pop(struct FpgaQueue* queue, struct FpgaStep* step);
uint32_t fpga_threshold_duty(int16_t centivolts);

uint16_t fpga_design_for_model(uint8_t model);
int fpga_queue_startup(struct FpgaQueue* queue, uint16_t design);
int fpga_queue_stop(struct FpgaQueue* queue);
int fpga_queue_exit(struct FpgaQueue* queue);
int fpga_queue_ready(struct FpgaQueue* queue);
int fpga_queue_threshold(struct FpgaQueue* queue, int16_t centivolts);
int fpga_queue_pwm(struct FpgaQueue* queue, const uint8_t* payload, uint16_t length);
uint32_t fpga_pwm_period_ticks(uint32_t frequency_hz);
int fpga_queue_capture_start(struct FpgaQueue* queue, uint16_t design, uint8_t rate_index, int16_t centivolts,
                             uint32_t channel_mask, uint16_t kept_blocks);
int fpga_capture_supported(uint8_t rate_index, uint32_t channel_mask);

void fpga_runner_poll(struct FpgaRunner* runner, struct FpgaQueue* queue, const struct FpgaPort* port);

#endif
