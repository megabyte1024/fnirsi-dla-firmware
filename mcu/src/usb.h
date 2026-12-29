/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB_H
#define FNIRSI_DLA_USB_H

#include <stdint.h>

#include "usb3.h"

enum UsbGeneration { USB_GENERATION_NONE = 0, USB_GENERATION_2 = 2, USB_GENERATION_3 = 3 };

struct UsbHandlers {
  Usb3CommandHandler command;
  Usb3VendorHandler vendor;
  Usb3VendorCommandHandler vendor_command;
};

void usb_switch_to(enum UsbGeneration generation, const struct UsbHandlers* handlers);
enum UsbGeneration usb_generation(void);
int usb_configured(void);
int usb_enumerated(void);
int usb_take_reset(void);
void usb_command_reply(const uint8_t* reply, uint16_t length);
void usb_sample_send(const uint8_t* data, uint8_t packets, uint16_t last_bytes);
void usb_sample_reset(Usb3SampleDone done);

#endif
