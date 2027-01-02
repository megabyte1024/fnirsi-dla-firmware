/*
 * SPDX-License-Identifier: MIT
 */

#include "fpga_start.h"

#include "blackbox.h"
#include "data_link.h"
#include "data_path.h"
#include "fpga_link.h"
#include "fpga_steps.h"
#include "system.h"
#include "uart.h"
#include "uptime.h"

enum : uint32_t {
  kBlackboxWriteFailed = 0x44,
  kDesignTimeoutMs = 3000,
  kDesignLookIntervalMs = 5,
  kIdleBeforeReloadMs = 1000,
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

static int write_or_report(uint16_t reg, uint16_t value) {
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

const struct FpgaPort fpga_port = {
    .write = write_or_report, .read = read_quietly, .start_data = data_link_start};

static void wait_feeding_watchdog(uint32_t milliseconds) {
  const uint32_t began_ms = uptime_advance();
  do {
    watchdog_feed();
  } while (uptime_advance() - began_ms < milliseconds);
}

static void await_design(const struct FpgaPort* port, uint16_t design) {
  const uint32_t began_ms = uptime_advance();
  do {
    wait_feeding_watchdog(kDesignLookIntervalMs);
  } while (fpga_design_fault(port, design) != DATA_FAULT_NONE && uptime_advance() - began_ms < kDesignTimeoutMs);
}

void fpga_start_before_usb(const struct FpgaPort* port, uint16_t design) {
  fpga_link_init();
  await_design(port, design);
  // WHY: Unplugged after a capture, inputs read a constant 1 until a loaded FPGA idles and loses its supply.
  wait_feeding_watchdog(kIdleBeforeReloadMs);
  fpga_link_reload_fpga();
  await_design(port, design);
  fpga_show_idle(port);
}
