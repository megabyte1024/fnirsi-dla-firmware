/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_APP_PROTOCOL_H
#define FNIRSI_DLA_APP_PROTOCOL_H

#include <stdint.h>

struct FpgaQueue;
struct FpgaRunner;
struct DataBlocks;

#define APP_VERSION_MAJOR 0u
#define APP_VERSION_MINOR 89u
#define APP_REPLY_BYTES 64u
#define APP_VENDOR_REPLY_BYTES 24u
#define APP_OWN_MARK "megabyte"
#define APP_OWN_MARK_AT 9u
#define APP_BUSY_AT 17u
#define APP_THRESHOLD_AT 18u
#define APP_CMD_FPGA_WRITE 0xA0u
#define APP_CMD_FPGA_READ 0xA1u
#define APP_CMD_STREAM_STATE 0xA3u
#define APP_CMD_STREAM_STOP 0xA4u
#define APP_CMD_USB_DROP 0xA6u
#define APP_CMD_RESUME 0xA8u
#define APP_USB_DROP_MAX_MS 5000u
#define APP_FPGA_BAD_LENGTH 0xFFu
#define APP_WATCHDOG_GRACE_MS 10000u
#define APP_USB3_WAIT_MS 4000u

struct AppStreamState {
  uint8_t fault;
  uint64_t fault_at;
};

struct AppHardware {
  uint8_t (*boot_selection)(void);
  int (*set_boot_selection)(uint8_t selection);
  void (*reset)(void);
  uint8_t model;
  int (*fpga_write)(uint16_t reg, uint16_t value);
  int (*fpga_read)(uint16_t reg, uint32_t* word);
  struct FpgaQueue* fpga_queue;
  void (*stop_data)(void);
  void (*stream_state)(struct AppStreamState* state);
  struct FpgaRunner* fpga_runner;
  void (*fault_start)(uint8_t fault);
  void (*hold_data)(void);
  uint8_t (*ask_resume)(uint32_t block);
};

struct AppUsbDrop {
  uint32_t milliseconds;
  uint32_t delay_ms;
};

struct AppState {
  uint8_t rate_index;
  int16_t centivolts;
  uint8_t usb_was_configured;
  uint8_t usb3_link_was_up;
  uint32_t usb3_tries;
  uint32_t starts_refused;
  uint8_t threshold_applied;
  int16_t threshold_applied_centivolts;
  struct AppUsbDrop usb_drop;
};

uint16_t app_handle_command(struct AppState* state, const struct AppHardware* hardware, const uint8_t* command,
                            uint16_t length, uint8_t* reply);

void app_forget_threshold(struct AppState* state);
int app_take_usb_drop(struct AppState* state, struct AppUsbDrop* drop);
int app_watchdog_should_feed(struct AppState* state, uint32_t uptime_ms, int usb_configured);
int app_usb3_should_retry(struct AppState* state, uint32_t uptime_ms, int usb3_link_up);
void app_usb_reset(const struct AppHardware* hardware);
uint16_t app_resume_reply(const struct DataBlocks* blocks, uint8_t* reply);
uint16_t app_vendor_request(const struct AppHardware* hardware, uint8_t request, uint16_t value, uint16_t index,
                            uint16_t max_length, uint8_t* reply);
int app_vendor_command(const struct AppHardware* hardware, uint8_t request, uint16_t value, uint16_t index);

#endif
