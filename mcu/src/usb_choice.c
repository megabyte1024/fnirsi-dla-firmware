/*
 * SPDX-License-Identifier: MIT
 */

#include "usb_choice.h"

void usb_choice_start(struct UsbChoice* choice, uint32_t now_ms) {
  choice->phase = USB_CHOICE_TRYING_USB3;
  choice->since_ms = now_ms;
  choice->usb2_host_was_seen = 0;
}

static enum UsbChoiceStep try_usb3(struct UsbChoice* choice, const struct UsbSeen* seen, uint32_t now_ms) {
  const uint32_t limit_ms = seen->usb3_trained ? USB_CHOICE_ADDRESS_MS : USB_CHOICE_TRAINING_MS;
  if (seen->usb3_addressed) {
    choice->phase = USB_CHOICE_DECIDED;
    return USB_CHOICE_STAY;
  }
  if (now_ms - choice->since_ms < limit_ms) return USB_CHOICE_STAY;
  choice->phase = choice->usb2_host_was_seen ? USB_CHOICE_DECIDED : USB_CHOICE_WAITING_ON_USB2;
  return USB_CHOICE_GO_USB2;
}

enum UsbChoiceStep usb_choice_next(struct UsbChoice* choice, const struct UsbSeen* seen, uint32_t now_ms) {
  if (choice->phase == USB_CHOICE_TRYING_USB3) return try_usb3(choice, seen, now_ms);
  if (choice->phase == USB_CHOICE_DECIDED || !seen->usb2_host) return USB_CHOICE_STAY;
  // WHY: Try USB 3 again: a PC that was still starting at power-up would otherwise keep analyzer on USB 2.
  choice->phase = USB_CHOICE_TRYING_USB3;
  choice->since_ms = now_ms;
  choice->usb2_host_was_seen = 1;
  return USB_CHOICE_GO_USB3;
}
