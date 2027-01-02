/*
 * SPDX-License-Identifier: MIT
 */

#include "boot_protocol.h"
#include "delay.h"
#include "flash_status.h"
#include "settings.h"
#include "spi_flash.h"
#include "system.h"
#include "usb2.h"

static void restart(void) { software_reset(); }

static uint8_t cause(void) { return (uint8_t)reset_cause(); }

static const struct BootHardware kHardware = {
    flash_read_status, flash_erase_status, flash_write_status, settings_boot_selection, settings_store_boot_selection,
    restart,        cause,             spi_flash_prepare,                     spi_flash_id,
    spi_flash_read, spi_flash_erase_sector, spi_flash_program,
};

static struct BootUpdate update;

static uint16_t handle(const uint8_t* command, uint16_t length, uint8_t* reply) {
  return boot_handle_command(&update, &kHardware, command, length, reply);
}

int main(void) {
  clock_set_120mhz();
  if (boot_should_start_application(&kHardware)) {
    if (boot_application_wants_watchdog(&kHardware)) watchdog_start();
    const uintptr_t entry = BOOT_APP_ADDRESS;
    ((void (*)(void))entry)();
  }
  clock_init();
  usb2_init();
  for (;;) {
    usb2_poll(handle);
    if (boot_should_leave_unused(&update, &kHardware, usb2_configured(), clock_advance())) restart();
  }
}
