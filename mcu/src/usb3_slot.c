/*
 * SPDX-License-Identifier: MIT
 */

#include "usb3_slot.h"

static uint8_t bit_of(enum Usb3SlotUser user) { return (uint8_t)(1u << user); }

static void give_turn(struct Usb3Slot* slot, enum Usb3SlotUser user) {
  slot->user = (uint8_t)user;
  ++slot->turns;
}

static const enum Usb3SlotUser kTurnOrder[] = {USB3_SLOT_CONTROL, USB3_SLOT_REPLY, USB3_SLOT_SAMPLES};

void usb3_slot_reset(struct Usb3Slot* slot) {
  slot->user = USB3_SLOT_FREE;
  slot->waiting = 0;
  slot->last = USB3_SLOT_FREE;
}

int usb3_slot_take(struct Usb3Slot* slot, enum Usb3SlotUser user) {
  if (slot->user == USB3_SLOT_FREE) give_turn(slot, user);
  if (slot->user == user) return 1;
  slot->waiting |= bit_of(user);
  return 0;
}

static void stop_waiting(struct Usb3Slot* slot, enum Usb3SlotUser user) {
  slot->waiting &= (uint8_t)~bit_of(user);
  if (slot->last == user) slot->last = USB3_SLOT_FREE;
}

static enum Usb3SlotUser next_waiting(const struct Usb3Slot* slot) {
  for (uint32_t i = 0; i < sizeof kTurnOrder / sizeof kTurnOrder[0]; ++i) {
    if ((slot->waiting & bit_of(kTurnOrder[i])) != 0 && slot->last != kTurnOrder[i]) return kTurnOrder[i];
  }
  return (enum Usb3SlotUser)slot->last;
}

enum Usb3SlotUser usb3_slot_release(struct Usb3Slot* slot, enum Usb3SlotUser user) {
  if (slot->user != user) {
    stop_waiting(slot, user);
    return USB3_SLOT_FREE;
  }
  slot->user = USB3_SLOT_FREE;
  const enum Usb3SlotUser next = next_waiting(slot);
  if (next != USB3_SLOT_FREE) {
    stop_waiting(slot, next);
    give_turn(slot, next);
  }
  return next;
}

enum Usb3SlotUser usb3_slot_put_last(struct Usb3Slot* slot, enum Usb3SlotUser user) {
  slot->waiting |= bit_of(user);
  slot->last = (uint8_t)user;
  return usb3_slot_release(slot, user);
}

int usb3_slot_others_wait(const struct Usb3Slot* slot) { return slot->waiting != 0; }
