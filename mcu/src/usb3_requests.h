/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB3_REQUESTS_H
#define FNIRSI_DLA_USB3_REQUESTS_H

#include <stdint.h>

#include "usb3.h"

#define USB3_CONTROL_PACKET_BYTES 512u

struct Usb3Setup {
  uint8_t request_type;
  uint8_t request;
  uint16_t value;
  uint16_t index;
  uint16_t length;
};

struct Usb3Descriptors {
  const uint8_t* device;
  const uint8_t* config;
  const uint8_t* bos;
  const uint8_t* qualifier;
  const uint8_t* const* strings;
  uint8_t string_count;
};

struct Usb3DeviceStatus {
  uint8_t configuration;
  uint8_t u1_enabled;
  uint8_t u2_enabled;
};

enum Usb3AnswerKind { USB3_ANSWER_STALL, USB3_ANSWER_NO_DATA, USB3_ANSWER_DATA, USB3_ANSWER_RECEIVE };

enum Usb3Action {
  USB3_ACTION_NONE,
  USB3_ACTION_SET_ADDRESS,
  USB3_ACTION_CONFIGURE,
  USB3_ACTION_UNCONFIGURE,
  USB3_ACTION_CLEAR_HALT,
};

struct Usb3Answer {
  enum Usb3AnswerKind kind;
  const uint8_t* data;
  uint16_t length;
  enum Usb3Action action;
  uint8_t argument;
};

void usb3_setup_parse(const uint8_t bytes[8], struct Usb3Setup* setup);
int usb3_setup_is_standard(const struct Usb3Setup* setup);
int usb3_setup_is_in(const struct Usb3Setup* setup);
int usb3_setup_ends_enumeration(const struct Usb3Setup* setup, const struct Usb3Descriptors* descriptors);
struct Usb3Answer usb3_standard_answer(const struct Usb3Setup* setup, const struct Usb3Descriptors* descriptors,
                                       struct Usb3DeviceStatus* status, uint8_t scratch[2]);
struct Usb3Answer usb3_vendor_answer(const struct Usb3Setup* setup, Usb3VendorCommandHandler command,
                                     Usb3VendorHandler read, uint8_t* reply, uint16_t reply_capacity);

#endif
