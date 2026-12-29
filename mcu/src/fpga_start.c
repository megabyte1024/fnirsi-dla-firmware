/*
 * SPDX-License-Identifier: MIT
 */

#include "fpga_start.h"

#include "blackbox.h"
#include "data_link.h"
#include "fpga_link.h"
#include "system.h"
#include "uart.h"
#include "uptime.h"

enum : uint32_t {
  kBlackboxWriteFailed = 0x44,
};

static void print_failed_command(const char* what, uint16_t reg, uint32_t value, int result) {
  uart_write(what);
  uart_write_hex(reg, 4);
  uart_write(" ");
  uart_write_hex(value, 8);
  uart_write(" failed ");
  uart_write_hex((uint32_t)-result, 2);
  uart_write("\r\n");
}

int fpga_register_read(uint16_t reg, uint32_t* word) {
  struct FpgaLinkReply answer = {0, 0, 0, 0};
  const int result = fpga_link_read(reg, &answer);
  *word = answer.word;
  if (result != kFpgaLinkOk) print_failed_command("fpga r ", reg, answer.word, result);
  return result;
}

int fpga_register_write(uint16_t reg, uint16_t value) {
  const int result = fpga_link_write(reg, value);
  if (result != kFpgaLinkOk) {
    print_failed_command("fpga w ", reg, value, result);
    blackbox_log(kBlackboxWriteFailed, ((uint32_t)reg << 16) | value);
  }
  return result;
}

static int read_quietly(uint16_t reg, uint16_t* value) {
  struct FpgaLinkReply answer = {0, 0, 0, 0};
  if (fpga_link_read(reg, &answer) != kFpgaLinkOk) return -1;
  *value = (uint16_t)answer.word;
  return 0;
}

struct FpgaPort fpga_port_to_hardware(void (*start_failed)(uint8_t fault)) {
  return (struct FpgaPort){
      .write = fpga_register_write,
      .read = read_quietly,
      .now_ms = uptime_ms,
      .start_data = data_link_start,
      .stop_data = data_link_stop,
      .start_failed = start_failed,
      .reload_fpga = fpga_link_reload_fpga,
  };
}

void fpga_start_before_usb(struct FpgaRunner* runner, struct FpgaQueue* queue, const struct FpgaPort* port,
                           uint16_t design) {
  fpga_link_init();
  fpga_queue_startup(queue, design);
  do {
    uptime_advance();
    fpga_runner_poll(runner, queue, port);
    watchdog_feed();
  } while (runner->waiting);
}
