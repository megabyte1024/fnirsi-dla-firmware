/*
 * SPDX-License-Identifier: MIT
 */

#include "app_protocol.h"

#include <string.h>

#include "data_path.h"
#include "fpga_steps.h"
#include "little_endian.h"
#include "model.h"

#define COMMAND_MARK 0x0Au
#define CMD_DEVICE_DATA 0x10u
#define CMD_FLUSH 0x0Bu
#define CMD_VERSION 0x81u
#define CMD_BOOT_SELECT 0x89u
#define CMD_RESET 0x90u
#define BOOTLOADER_NEXT 1u
#define CMD_STATUS_LIGHT 0x87u
#define FRAME_MARK_OFFSET 8u
#define FRAME_HEADER_BYTES 12u
#define FRAME_END 0x0Bu
#define FRAME_PARAMETERS 0x11u
#define FRAME_START 0x12u
#define FRAME_STOP 0x15u
#define PARAMETERS_RATE_INDEX 9u
#define PARAMETERS_THRESHOLD 10u
#define PARAMETERS_BYTES 12u
#define START_CHANNEL_MASK 1u
#define START_PACKED 3u
#define START_KEPT_BLOCKS 4u
#define START_BYTES 6u
#define START_CHANNEL_MASK_HIGH 6u
#define START_BYTES_DL32 8u
#define START_PACKED_BIT 0x01u
#define START_COMPRESS_BIT 0x08u
#define FRAME_PWM 0x17u
#define FRAME_EXIT 0x18u
#define FRAME_THRESHOLD 0x19u
#define DEVICE_DATA_BYTES 19u
#define DEVICE_DATA_USB_GENERATION 7u
#define DEVICE_DATA_NAME 13u

static uint16_t device_data(const struct AppHardware* hardware, uint8_t* reply) {
  static const uint8_t kTemplate[DEVICE_DATA_BYTES] = {0x0A, 0x02, 0x0D, 0x00, 0xFF, 0x00, 0x01, 0x03, 0x20, 0x01,
                                                       0x00, 0x01, 0x00, 'D',  'L',  '1',  '6',  0x00, 0x0B};
  uint16_t i;
  if (hardware->model != MODEL_DL16 && hardware->model != MODEL_DL32) return APP_REPLY_BYTES;
  for (i = 0; i < DEVICE_DATA_BYTES; ++i) reply[i] = kTemplate[i];
  reply[DEVICE_DATA_USB_GENERATION] = hardware->usb_generation();
  if (hardware->model == MODEL_DL32) {
    reply[DEVICE_DATA_NAME + 2] = '3';
    reply[DEVICE_DATA_NAME + 3] = '2';
  }
  return APP_REPLY_BYTES;
}

static uint16_t reply_status(uint8_t* reply, uint8_t command, uint8_t status) {
  reply[0] = COMMAND_MARK;
  reply[1] = command;
  reply[2] = status;
  return APP_REPLY_BYTES;
}

static void put_little_endian(uint8_t* bytes, uint64_t value, uint8_t count) {
  uint8_t i;
  for (i = 0; i < count; ++i) bytes[i] = (uint8_t)(value >> (8u * i));
}

static uint16_t stream_state(const struct AppHardware* hardware, uint8_t* reply) {
  enum { kFaultAt = 16 };
  struct AppStreamState stream = {0, 0};
  hardware->stream_state(&stream);
  memset(reply, 0, APP_REPLY_BYTES);
  reply_status(reply, APP_CMD_STREAM_STATE, 1);
  reply[3] = stream.fault;
  put_little_endian(reply + kFaultAt, stream.fault_at, 8);
  return APP_REPLY_BYTES;
}

uint16_t app_resume_reply(const struct DataBlocks* blocks, uint8_t* reply) {
  memset(reply, 0, APP_REPLY_BYTES);
  reply_status(reply, APP_CMD_RESUME, blocks->refused == DATA_REFUSED_NONE ? 1u : 0u);
  reply[3] = blocks->refused;
  put_little_endian(reply + 4, blocks->block, 4);
  put_little_endian(reply + 8, blocks->oldest_held, 4);
  put_little_endian(reply + 12, blocks->sent, 4);
  return APP_REPLY_BYTES;
}

uint16_t app_vendor_request(const struct AppHardware* hardware, uint8_t request, uint16_t value, uint16_t index,
                            uint16_t max_length, uint8_t* reply) {
  uint8_t full[APP_REPLY_BYTES];
  const uint16_t length = max_length < APP_VENDOR_REPLY_BYTES ? max_length : (uint16_t)APP_VENDOR_REPLY_BYTES;
  (void)value;
  (void)index;
  if (length == 0 || request != APP_CMD_STREAM_STATE) return 0;
  stream_state(hardware, full);
  memcpy(reply, full, length);
  return length;
}

int app_stop_capture(const struct AppHardware* hardware) {
  hardware->stop_data();
  return fpga_queue_stop(hardware->fpga_queue) == 0;
}

int app_vendor_command(const struct AppHardware* hardware, uint8_t request, uint16_t value, uint16_t index) {
  (void)value;
  (void)index;
  return request == APP_CMD_STREAM_STOP && app_stop_capture(hardware);
}

static uint16_t refuse(uint8_t command, uint8_t reason, uint8_t* reply) {
  reply_status(reply, command, 0);
  reply[3] = reason;
  return APP_REPLY_BYTES;
}

static uint16_t refuse_short(uint8_t command, uint8_t* reply) { return refuse(command, APP_FPGA_BAD_LENGTH, reply); }

static uint16_t resume(const struct AppHardware* hardware, const uint8_t* command, uint16_t length,
                       uint8_t* reply) {
  struct DataBlocks blocks = {DATA_REFUSED_NONE, 0, 0, 0};
  if (length < 6) return refuse_short(APP_CMD_RESUME, reply);
  blocks.block = little_endian32(command + 2);
  blocks.refused = hardware->ask_resume(blocks.block);
  if (blocks.refused == DATA_REFUSED_NONE) return 0;
  return app_resume_reply(&blocks, reply);
}

static uint16_t reply_fpga(uint8_t* reply, uint8_t command, int result) {
  reply_status(reply, command, result == 0 ? 1u : 0u);
  reply[3] = (uint8_t)(result < 0 ? -result : 0);
  return APP_REPLY_BYTES;
}

static uint16_t fpga_write(const struct AppHardware* hardware, const uint8_t* command, uint16_t length,
                           uint8_t* reply) {
  if (length < 6) return refuse_short(APP_CMD_FPGA_WRITE, reply);
  return reply_fpga(reply, APP_CMD_FPGA_WRITE,
                    hardware->fpga_write(little_endian16(command + 2), little_endian16(command + 4)));
}

static uint16_t fpga_read(const struct AppHardware* hardware, const uint8_t* command, uint16_t length,
                          uint8_t* reply) {
  uint32_t word = 0;
  int result;
  if (length < 4) return refuse_short(APP_CMD_FPGA_READ, reply);
  // WHY: The answer would land in place of a block of samples, and the capture would end with a fault.
  if (hardware->streaming()) return refuse(APP_CMD_FPGA_READ, APP_FPGA_STREAMING, reply);
  result = hardware->fpga_read(little_endian16(command + 2), &word);
  reply_fpga(reply, APP_CMD_FPGA_READ, result);
  if (result == 0) put_little_endian(reply + 4, word, 4);
  return APP_REPLY_BYTES;
}

static int is_frame(const uint8_t* command, uint16_t length) {
  return length > FRAME_HEADER_BYTES && command[0] == 0 && command[7] == 0 && command[FRAME_MARK_OFFSET] == COMMAND_MARK;
}

static void note_threshold(struct AppState* state, int16_t centivolts) {
  state->threshold_applied = 1;
  state->threshold_applied_centivolts = centivolts;
}

void app_forget_threshold(struct AppState* state) { state->threshold_applied = 0; }

int app_take_usb_drop(struct AppState* state, struct AppUsbDrop* drop) {
  *drop = state->usb_drop;
  memset(&state->usb_drop, 0, sizeof state->usb_drop);
  return drop->milliseconds != 0u;
}

static uint16_t usb_drop(struct AppState* state, const uint8_t* command, uint16_t length, uint8_t* reply) {
  const uint16_t milliseconds = length < 4 ? 0u : little_endian16(command + 2);
  const uint16_t delay_ms = length < 6 ? 0u : little_endian16(command + 4);
  const int accepted = milliseconds >= 1u && milliseconds <= APP_USB_DROP_MAX_MS;
  if (accepted) {
    state->usb_drop.milliseconds = milliseconds;
    state->usb_drop.delay_ms = delay_ms;
  }
  reply_status(reply, APP_CMD_USB_DROP, accepted ? 1u : 0u);
  put_little_endian(reply + 4, milliseconds, 2);
  put_little_endian(reply + 6, delay_ms, 2);
  return APP_REPLY_BYTES;
}

static uint32_t start_channel_mask(uint8_t model, const uint8_t* payload, uint16_t payload_length) {
  const uint32_t mask = little_endian16(payload + START_CHANNEL_MASK);
  if (model != MODEL_DL32 || payload_length < START_BYTES_DL32) return mask;
  return mask | ((uint32_t)little_endian16(payload + START_CHANNEL_MASK_HIGH) << 16);
}

static void handle_frame(struct AppState* state, const struct AppHardware* hardware, const uint8_t* packet,
                         uint16_t length) {
  const uint16_t length_field = little_endian16(packet + 10);
  const uint8_t* payload = packet + FRAME_HEADER_BYTES;
  uint16_t payload_length;
  if (length_field < 2 || (uint32_t)FRAME_HEADER_BYTES + length_field - 2u >= length) return;
  payload_length = (uint16_t)(length_field - 2u);
  if (payload[payload_length] != FRAME_END) return;
  switch (packet[9]) {
    case FRAME_PARAMETERS:
      if (payload_length >= PARAMETERS_BYTES) {
        state->rate_index = payload[PARAMETERS_RATE_INDEX];
        state->centivolts = (int16_t)little_endian16(payload + PARAMETERS_THRESHOLD);
      }
      break;
    case FRAME_START:
      if (payload_length >= START_BYTES) {
        const uint8_t asked = payload[START_PACKED];
        const uint32_t channel_mask = start_channel_mask(hardware->model, payload, payload_length);
        if ((asked & (START_PACKED_BIT | START_COMPRESS_BIT)) != 0u) {
          hardware->fault_start(DATA_FAULT_PACKED_UNSUPPORTED);
          ++state->starts_refused;
        } else if (!fpga_capture_supported(state->rate_index, channel_mask)) {
          hardware->fault_start(DATA_FAULT_RATE_UNSUPPORTED);
          ++state->starts_refused;
        } else if (fpga_queue_capture_start(hardware->fpga_queue, fpga_design_for_model(hardware->model),
                                            state->rate_index, state->centivolts, channel_mask,
                                            little_endian16(payload + START_KEPT_BLOCKS)) != 0) {
          hardware->fault_start(DATA_FAULT_SETTING_LOST);
          ++state->starts_refused;
        } else {
          note_threshold(state, state->centivolts);
        }
      }
      break;
    case FRAME_STOP:
      app_stop_capture(hardware);
      break;
    case FRAME_EXIT:
      fpga_queue_exit(hardware->fpga_queue);
      break;
    case FRAME_THRESHOLD:
      if (payload_length >= 2) {
        const int16_t centivolts = (int16_t)little_endian16(payload);
        if (fpga_queue_threshold(hardware->fpga_queue, centivolts) == 0) note_threshold(state, centivolts);
      }
      break;
    case FRAME_PWM:
      fpga_queue_pwm(hardware->fpga_queue, payload, payload_length);
      break;
    default:
      break;
  }
}

uint16_t app_handle_command(struct AppState* state, const struct AppHardware* hardware, const uint8_t* command,
                            uint16_t length, uint8_t* reply) {
  uint16_t i;
  if (is_frame(command, length)) {
    handle_frame(state, hardware, command, length);
    return 0;
  }
  if (length < 2 || command[0] != COMMAND_MARK) return 0;
  for (i = 0; i < APP_REPLY_BYTES; ++i) reply[i] = 0;
  switch (command[1]) {
    case CMD_VERSION:
      reply_status(reply, CMD_VERSION, 1);
      reply[3] = hardware->boot_selection() == BOOTLOADER_NEXT ? 0x62u : 0x61u;
      reply[4] = APP_VERSION_MAJOR;
      reply[5] = APP_VERSION_MINOR;
      reply[6] = 1;
      reply[8] = (uint8_t)(hardware->model == MODEL_DL16 || hardware->model == MODEL_DL32 ? 1u : 0u);
      memcpy(reply + APP_OWN_MARK_AT, APP_OWN_MARK, sizeof APP_OWN_MARK - 1u);
      reply[APP_BUSY_AT] = (uint8_t)(hardware->fpga_queue->count != 0u || hardware->fpga_runner->waiting ? 1u : 0u);
      reply[APP_THRESHOLD_AT] = state->threshold_applied;
      reply[APP_THRESHOLD_AT + 1] = (uint8_t)state->threshold_applied_centivolts;
      reply[APP_THRESHOLD_AT + 2] = (uint8_t)((uint16_t)state->threshold_applied_centivolts >> 8);
      return APP_REPLY_BYTES;
    case CMD_FLUSH:
      for (i = 0; i < APP_REPLY_BYTES; ++i) reply[i] = 0xFF;
      return APP_REPLY_BYTES;
    case CMD_DEVICE_DATA:
      return device_data(hardware, reply);
    case CMD_BOOT_SELECT: {
      const uint8_t selection = (uint8_t)(length > 2 && command[2] != 0 ? BOOTLOADER_NEXT : 0u);
      return reply_status(reply, CMD_BOOT_SELECT, hardware->set_boot_selection(selection) == 0 ? 1u : 0u);
    }
    case CMD_RESET:
      hardware->reset();
      return 0;
    case CMD_STATUS_LIGHT:
      if (length > 2 && command[2] == 1) fpga_queue_ready(hardware->fpga_queue);
      return 0;
    case APP_CMD_FPGA_WRITE:
      return fpga_write(hardware, command, length, reply);
    case APP_CMD_FPGA_READ:
      return fpga_read(hardware, command, length, reply);
    case APP_CMD_STREAM_STATE:
      return stream_state(hardware, reply);
    case APP_CMD_RESUME:
      return resume(hardware, command, length, reply);
    case APP_CMD_USB_DROP:
      return usb_drop(state, command, length, reply);
    default:
      return 0;
  }
}

int app_watchdog_should_feed(struct AppState* state, uint32_t uptime_ms, int usb_enumerated) {
  if (usb_enumerated) state->usb_was_enumerated = 1;
  return state->usb_was_enumerated || uptime_ms < APP_WATCHDOG_GRACE_MS;
}
