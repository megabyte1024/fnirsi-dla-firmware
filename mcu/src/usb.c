/*
 * SPDX-License-Identifier: MIT
 */

#include "usb.h"

#include "usb2_device.h"

static enum UsbGeneration active = USB_GENERATION_NONE;

static int on_usb2(void) { return active == USB_GENERATION_2; }

void usb_switch_to(enum UsbGeneration generation, const struct UsbHandlers* handlers) {
  if (active == USB_GENERATION_3) usb3_stop();
  if (active == USB_GENERATION_2) usb2_device_stop();
  active = generation;
  if (generation == USB_GENERATION_3) usb3_init(handlers->command, handlers->vendor, handlers->vendor_command);
  if (generation == USB_GENERATION_2) {
    usb2_device_start(handlers->command, handlers->vendor, handlers->vendor_command);
  }
}

enum UsbGeneration usb_generation(void) { return active; }

int usb_configured(void) { return on_usb2() ? usb2_device_configured() : usb3_configured(); }

int usb_enumerated(void) { return on_usb2() ? usb2_device_enumerated() : usb3_enumerated(); }

int usb_take_reset(void) { return on_usb2() ? usb2_device_take_reset() : usb3_take_reset(); }

void usb_command_reply(const uint8_t* reply, uint16_t length) {
  if (on_usb2()) {
    usb2_device_command_reply(reply, length);
  } else {
    usb3_command_reply(reply, length);
  }
}

void usb_sample_send(const uint8_t* data, uint8_t packets, uint16_t last_bytes) {
  if (on_usb2()) {
    usb2_device_sample_send(data, packets, last_bytes);
  } else {
    usb3_sample_send(data, packets, last_bytes);
  }
}

void usb_sample_reset(Usb3SampleDone done) {
  if (on_usb2()) {
    usb2_device_sample_reset(done);
  } else {
    usb3_sample_reset(done);
  }
}
