/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB3_H
#define FNIRSI_DLA_USB3_H

#include <stdint.h>

typedef uint16_t (*Usb3CommandHandler)(const uint8_t* command, uint16_t length, uint8_t* reply);
typedef uint16_t (*Usb3VendorHandler)(uint8_t request, uint16_t value, uint16_t index, uint16_t max_length,
                                      uint8_t* reply);
typedef int (*Usb3VendorCommandHandler)(uint8_t request, uint16_t value, uint16_t index);
typedef void (*Usb3SampleDone)(uint8_t packets_left);

void usb3_init(Usb3CommandHandler handler, Usb3VendorHandler vendor, Usb3VendorCommandHandler vendor_command);
void usb3_interrupt(void);
void usb3_link_interrupt(void);
int usb3_configured(void);
int usb3_link_trained(void);
int usb3_link_up(void);
int usb3_enumerated(void);
int usb3_take_reset(void);
void usb3_stop(void);
void usb3_command_reply(const uint8_t* reply, uint16_t length);
void usb3_sample_send(const uint8_t* data, uint8_t packets, uint16_t last_bytes);
void usb3_sample_reset(Usb3SampleDone done);
int usb3_sample_armed(void);
void usb3_sample_nudge(void);
int usb3_turn_blocks_others(void);
uint32_t usb3_turns(void);
void usb3_turn_give_way(void);
int usb3_control_unfinished(void);
void usb3_control_nudge(void);
void usb3_sample_state(uint32_t* values);

#endif
