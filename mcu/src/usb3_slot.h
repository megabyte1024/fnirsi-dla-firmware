/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB3_SLOT_H
#define FNIRSI_DLA_USB3_SLOT_H

#include <stdint.h>

enum Usb3SlotUser { USB3_SLOT_FREE, USB3_SLOT_SAMPLES, USB3_SLOT_CONTROL, USB3_SLOT_REPLY };

struct Usb3Slot {
  uint8_t user;
  uint8_t waiting;
  uint8_t last;
  uint32_t turns;
};

void usb3_slot_reset(struct Usb3Slot* slot);
int usb3_slot_take(struct Usb3Slot* slot, enum Usb3SlotUser user);
enum Usb3SlotUser usb3_slot_release(struct Usb3Slot* slot, enum Usb3SlotUser user);
enum Usb3SlotUser usb3_slot_put_last(struct Usb3Slot* slot, enum Usb3SlotUser user);
int usb3_slot_others_wait(const struct Usb3Slot* slot);

#endif
