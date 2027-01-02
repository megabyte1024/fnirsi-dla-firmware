/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB2_DEVICE_H
#define FNIRSI_DLA_USB2_DEVICE_H

#include <stdint.h>

#include "usb3.h"

void usb2_device_start(Usb3CommandHandler handler, Usb3VendorHandler vendor, Usb3VendorCommandHandler vendor_command);
void usb2_device_stop(void);
void usb2_device_interrupt(void);
int usb2_device_configured(void);
int usb2_device_enumerated(void);
int usb2_device_host_seen(void);
int usb2_device_take_reset(void);
void usb2_device_command_reply(const uint8_t* reply, uint16_t length);
void usb2_device_let_commands_in(uint32_t now_ms);
void usb2_device_sample_send(const uint8_t* data, uint8_t packets, uint16_t last_bytes);
void usb2_device_sample_reset(Usb3SampleDone done);

#endif
