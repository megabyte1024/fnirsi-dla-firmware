/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB_CHOICE_H
#define FNIRSI_DLA_USB_CHOICE_H

#include <stdint.h>

#define USB_CHOICE_TRAINING_MS 1000u
#define USB_CHOICE_ADDRESS_MS 4000u

enum UsbChoiceStep { USB_CHOICE_STAY, USB_CHOICE_GO_USB2, USB_CHOICE_GO_USB3 };

enum UsbChoicePhase { USB_CHOICE_TRYING_USB3, USB_CHOICE_WAITING_ON_USB2, USB_CHOICE_DECIDED };

struct UsbChoice {
  enum UsbChoicePhase phase;
  uint32_t since_ms;
  uint8_t usb2_host_was_seen;
};

struct UsbSeen {
  uint8_t usb3_trained;
  uint8_t usb3_addressed;
  uint8_t usb2_host;
};

void usb_choice_start(struct UsbChoice* choice, uint32_t now_ms);
enum UsbChoiceStep usb_choice_next(struct UsbChoice* choice, const struct UsbSeen* seen, uint32_t now_ms);

#endif
