/*
 * SPDX-License-Identifier: MIT
 */

#include <stddef.h>

#include "app_protocol.h"
#include "blackbox.h"
#include "data_link.h"
#include "data_path.h"
#include "delay.h"
#include "flash.h"
#include "interrupts.h"
#include "fpga_link.h"
#include "fpga_steps.h"
#include "model.h"
#include "settings.h"
#include "stall_watch.h"
#include "system.h"
#include "uart.h"
#include "usb3.h"

enum : uint8_t {
  kTestModeBlackbox = 6,
  kTestModeBlackboxClear = 7,
  kTestModeDataLink = 8,
  kTestModeSampleEndpoint = 10,
  kTestModeFpgaQueue = 13,
  kTestModeResetKeep = 16,
  kTestModePb24 = 20,
};

enum : uint32_t {
  kUsbDropReplySettleMs = 20,
  kUsbDropQuietMs = 100,
  kBlackboxUsbDropBegin = 0x5D,
  kBlackboxUsbDropEnd = 0x5E,
};

static uint8_t model_kept_at_start;
static uint32_t scheduled_drop_ms;
static uint32_t scheduled_drop_at_ms;

static void restart(void) {
  uart_write("app: reset\r\n");
  uart_flush();
  software_reset();
}

static void log_register(const char* what, uint16_t reg, uint32_t value, int result) {
  uart_write(what);
  uart_write_hex(reg, 4);
  uart_write(" ");
  uart_write_hex(value, 8);
  if (result == 0) {
    uart_write(" ok\r\n");
    return;
  }
  uart_write(" failed ");
  uart_write_hex((uint32_t)-result, 2);
  uart_write("\r\n");
}

static int fpga_write(uint16_t reg, uint16_t value) {
  const int result = fpga_link_write(reg, value);
  log_register("fpga w ", reg, value, result);
  return result;
}

static int fpga_read(uint16_t reg, uint32_t* word) {
  struct FpgaLinkReply answer = {0, 0, 0, 0};
  const int result = fpga_link_read(reg, &answer);
  *word = answer.word;
  log_register("fpga r ", reg, answer.word, result);
  return result;
}

static int queued_write(uint16_t reg, uint16_t value) {
  const int result = fpga_link_write(reg, value);
  if (result != 0) {
    log_register("fpga w ", reg, value, result);
    blackbox_log(0x44, ((uint32_t)reg << 16) | value);
  }
  return result;
}

static int queued_read(uint16_t reg, uint16_t* value) {
  struct FpgaLinkReply answer = {0, 0, 0, 0};
  if (fpga_link_read(reg, &answer) != kFpgaLinkOk) return -1;
  *value = (uint16_t)answer.word;
  return 0;
}

static void start_data(uint16_t kept_blocks) { data_link_start(kept_blocks); }

static struct FpgaQueue fpga_queue;
static struct FpgaRunner fpga_runner;
static const struct FpgaPort fpga_port = {queued_write, queued_read, clock_now_ms, start_data, data_link_stop};

static struct AppHardware hardware = {
    .boot_selection = settings_boot_selection,
    .set_boot_selection = settings_store_boot_selection,
    .reset = restart,
    .model = 0,
    .fpga_write = fpga_write,
    .fpga_read = fpga_read,
    .fpga_queue = &fpga_queue,
    .stop_data = data_link_stop,
    .stream_state = data_link_stream_state,
    .fpga_runner = &fpga_runner,
    .fault_start = data_link_fault_start,
    .hold_data = data_link_hold,
    .ask_resume = data_link_ask_resume,
};
static struct AppState state;
static struct StallWatch stall_watch;
static struct StallWatch give_way_watch;
static struct StallWatch control_watch;


static void put32(uint8_t* bytes, uint32_t value) {
  bytes[0] = (uint8_t)value;
  bytes[1] = (uint8_t)(value >> 8);
  bytes[2] = (uint8_t)(value >> 16);
  bytes[3] = (uint8_t)(value >> 24);
}

static uint16_t usb3_test(const uint8_t* command, uint16_t length, uint8_t* reply) {
  uint32_t values[4] = {0, 0, 0, 0};
  uint16_t i;
  const uint8_t mode = length > 2 ? command[2] : 0;
  for (i = 0; i < APP_REPLY_BYTES; ++i) reply[i] = 0;
  reply[0] = 0x0A;
  reply[1] = 0xA5;
  reply[2] = mode;
  if (mode == kTestModeBlackbox) {
    const uint32_t first = length > 4 ? (uint32_t)(command[3] | (command[4] << 8)) : 0u;
    reply[4] = (uint8_t)blackbox_count();
    reply[5] = (uint8_t)(blackbox_count() >> 8);
    reply[6] = (uint8_t)(blackbox_count() >> 16);
    reply[7] = (uint8_t)(blackbox_count() >> 24);
    for (i = 0; i < 7; ++i) {
      uint32_t code = 0;
      uint32_t value = 0;
      blackbox_entry(first + i, &code, &value);
      put32(reply + 8 + 8 * i, code);
      put32(reply + 12 + 8 * i, value);
    }
    return APP_REPLY_BYTES;
  }
  if (mode == kTestModeResetKeep) {
    reply[4] = model_kept_at_start;
    reply[5] = model_kept_over_reset();
    reply[6] = (uint8_t)reset_cause();
    reply[7] = hardware.model;
    return APP_REPLY_BYTES;
  }
  if (mode == kTestModePb24) {
    const uint8_t level = length > 3 ? command[3] : 0u;
    fpga_link_set_pb24(level);
    app_forget_threshold(&state);
    reply[3] = level;
    return APP_REPLY_BYTES;
  }
  if (mode == kTestModeBlackboxClear) blackbox_clear();
  if (mode == kTestModeSampleEndpoint) usb3_sample_state(values);
  if (mode == kTestModeFpgaQueue) {
    put32(reply + 4, fpga_queue.count);
    put32(reply + 8, fpga_runner.waiting);
    put32(reply + 12, fpga_runner.wait_ms);
    put32(reply + 16, fpga_runner.wait_start_ms);
    put32(reply + 20, state.starts_refused);
    return APP_REPLY_BYTES;
  }
  if (mode == kTestModeDataLink) {
    data_link_status(reply + 4);
    return APP_REPLY_BYTES;
  }
  for (i = 0; i < 4; ++i) put32(reply + 4 + 4 * i, values[i]);
  return APP_REPLY_BYTES;
}

static uint16_t handle(const uint8_t* command, uint16_t length, uint8_t* reply) {
  if (length >= 2 && command[0] == 0x0A && command[1] == 0xA5) return usb3_test(command, length, reply);
  return app_handle_command(&state, &hardware, command, length, reply);
}

static uint16_t vendor(uint8_t request, uint16_t value, uint16_t index, uint16_t max_length, uint8_t* reply) {
  return app_vendor_request(&hardware, request, value, index, max_length, reply);
}

static int vendor_command(uint8_t request, uint16_t value, uint16_t index) {
  return app_vendor_command(&hardware, request, value, index);
}

static void wait_feeding_watchdog(uint32_t milliseconds, int (*done)(void)) {
  const uint32_t until = clock_now_ms() + milliseconds;
  while ((int32_t)(clock_now_ms() - until) < 0 && (done == NULL || !done())) watchdog_feed();
}

static void usb_drop_and_return(uint32_t milliseconds) {
  wait_feeding_watchdog(kUsbDropReplySettleMs, NULL);
  interrupts_off();
  data_link_hold();
  interrupts_on();
  wait_feeding_watchdog(kUsbDropQuietMs, data_link_quiet);
  uart_write("app: USB drop\r\n");
  blackbox_log(kBlackboxUsbDropBegin, milliseconds);
  interrupts_off();
  const uint32_t began_ms = clock_now_ms();
  usb3_stop();
  while (clock_now_ms() - began_ms < milliseconds) watchdog_feed();
  usb3_init(handle, vendor, vendor_command);
  blackbox_log(kBlackboxUsbDropEnd, clock_now_ms() - began_ms);
  interrupts_on();
  uart_write("app: USB back\r\n");
}

static uint8_t read_model(void) {
  uint32_t word = 0;
  return flash_read(MODEL_FACTORY_WORD_ADDRESS, &word, 1) == kFlashOk ? model_from_factory_word(word) : 0;
}

int main(void) {
  clock_set_120mhz();
  uart_init_115200();
  hardware.model = read_model();
  model_kept_at_start = model_kept_over_reset();
  model_keep_over_reset(hardware.model);
  uart_write("\r\nfnirsi-dla app ");
  uart_write_hex(APP_VERSION_MAJOR, 1);
  uart_write(".");
  uart_write_hex(APP_VERSION_MINOR, 1);
  uart_write(", cause ");
  uart_write_hex(reset_cause(), 1);
  uart_write(", model ");
  uart_write_hex(hardware.model, 2);
  uart_write("\r\n");
  blackbox_log(0x5B, reset_cause());
  clock_init();
  fpga_link_init();
  fpga_queue_startup(&fpga_queue);
  interrupts_init();
  usb3_init(handle, vendor, vendor_command);
  interrupts_on();
  uint8_t reported = 0;
  for (;;) {
    const uint32_t now_ms = clock_now_ms();
    if (app_usb3_should_retry(&state, now_ms, usb3_link_up())) {
      uart_write("app: no USB 3 link, trying again\r\n");
      blackbox_log(0x5C, now_ms);
      interrupts_off();
      usb3_stop();
      usb3_init(handle, vendor, vendor_command);
      interrupts_on();
    }
    interrupts_off();
    struct AppUsbDrop asked;
    if (app_take_usb_drop(&state, &asked)) {
      scheduled_drop_ms = asked.milliseconds;
      scheduled_drop_at_ms = now_ms + asked.delay_ms;
    }
    interrupts_on();
    if (scheduled_drop_ms != 0 && (int32_t)(now_ms - scheduled_drop_at_ms) >= 0) {
      const uint32_t milliseconds = scheduled_drop_ms;
      scheduled_drop_ms = 0;
      usb_drop_and_return(milliseconds);
      continue;
    }
    interrupts_off();
    if (usb3_take_reset()) app_usb_reset(&hardware);
    fpga_runner_poll(&fpga_runner, &fpga_queue, &fpga_port);
    data_link_poll(now_ms);
    struct DataBlocks resumed;
    if (data_link_take_resume(&resumed)) {
      uint8_t reply[APP_REPLY_BYTES];
      usb3_command_reply(reply, app_resume_reply(&resumed, reply));
    }
    if (stall_watch_due(&give_way_watch, GIVE_WAY_TICKS, usb3_turn_blocks_others(), usb3_turns(),
                        clock_now_ticks())) {
      usb3_turn_give_way();
    }
    if (stall_watch_due(&control_watch, STALL_WATCH_TICKS, usb3_control_unfinished(), usb3_turns(),
                        clock_now_ticks())) {
      usb3_control_nudge();
    }
    if (stall_watch_due(&stall_watch, STALL_WATCH_TICKS, data_link_streaming() && usb3_sample_armed(),
                        data_link_transfers(), clock_now_ticks())) {
      usb3_sample_nudge();
    }
    interrupts_on();
    if (app_watchdog_should_feed(&state, now_ms, usb3_configured())) {
      watchdog_feed();
    } else if (!reported) {
      uart_write("app: watchdog no longer fed\r\n");
      reported = 1;
    }
  }
}
