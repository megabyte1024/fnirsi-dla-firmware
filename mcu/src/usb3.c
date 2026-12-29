/*
 * SPDX-License-Identifier: MIT
 */

#include "usb3.h"

#include <stdalign.h>
#include <string.h>

#include "blackbox.h"
#include "ch569_regs.h"
#include "data_link.h"
#include "data_path.h"
#include "delay.h"
#include "flash.h"
#include "sample_offer.h"
#include "usb3_descriptors.h"
#include "usb3_link.h"
#include "usb3_registers.h"
#include "usb3_requests.h"
#include "usb3_slot.h"

enum : uint32_t {
  kPacketBytes = 1024u,
  kCommandBurst = 3u,
  kReplyBytes = 64u,
  kSampleEndpoint = 1u,
  kCommandEndpoint = 2u,
  kEndpointIn = 0x80u,
  kUsb2OffSettleMs = 100u,
  kErdyOut = 1u,
  kErdyIn = 3u,
  kErdyEndpointShift = 2u,
  kErdyPacketsShift = 6u,
  kEndpointShift = 8u,
  kEndpointMask = 7u,
  kDirectionInShift = 12u,
  kLastPacketBytesMask = 0xFFFFu,
  kVendorReplyBytes = 64u,
  kSetupWords = 2u,
  kSetupPolls = 200u,
  kNoSetup = 0xFFFFFFFFu,
};

static alignas(16) uint8_t control_buffer[USB3_CONTROL_PACKET_BYTES] __attribute__((section(".dmadata")));
static alignas(16) uint8_t command_buffer[kPacketBytes * kCommandBurst] __attribute__((section(".dmadata")));
static alignas(16) uint8_t reply_buffer[kReplyBytes] __attribute__((section(".dmadata")));

static Usb3CommandHandler command_handler;
static Usb3VendorHandler vendor_handler;
static Usb3VendorCommandHandler vendor_command_handler;
static uint8_t vendor_reply[kVendorReplyBytes];
static uint8_t standard_scratch[2];
static struct Usb3DeviceStatus device_status;
static volatile uint8_t configured;
static volatile uint8_t link_trained;
static volatile uint8_t link_up;
static volatile uint8_t enumerated;
static uint8_t enumeration_ending;
static uint8_t pending_address;
static uint8_t address_pending;
static uint8_t command_burst_armed;
static uint16_t reply_length;
static uint32_t reply_sequence;
static uint8_t reply_offered;
static uint8_t reply_gave_way;
static uint8_t reply_crossed_by_setup;
static Usb3SampleDone sample_done;
static volatile uint8_t reset_seen;
static struct SampleOffer offer;
static struct Usb3Slot slot;
static const uint8_t* burst_data;
static uint8_t burst_packets;
static uint16_t burst_last_bytes;
static uint8_t burst_waiting;
static uint32_t control_response;
static uint8_t control_receives;
static uint32_t control_left[kSetupWords];

static const struct Usb3Descriptors kDescriptors = {
    .device = usb3_device_descriptor,
    .config = usb3_config_descriptor,
    .bos = usb3_bos_descriptor,
    .strings = usb3_string_descriptors,
    .string_count = USB3_STRING_DESCRIPTORS,
};

static uint32_t packets_of(uint32_t control) { return (control >> USB3_EP_PACKETS_SHIFT) & USB3_EP_PACKETS_MASK; }

static uint32_t in_ready(uint32_t packets, uint32_t last_bytes) {
  return (1u << USB3_EP_TX_ENABLE_SHIFT) | (USB3_EP_RESPONSE_ACK << USB3_EP_RESPONSE_SHIFT) |
         (packets << USB3_EP_PACKETS_SHIFT) | (last_bytes & USB3_EP_LENGTH_MASK);
}

static void send_erdy(uint32_t endpoint, uint32_t direction, uint32_t packets) {
  USBSS_USB_FC_CTRL = (endpoint << kErdyEndpointShift) | (packets << kErdyPacketsShift) | direction;
}

static void arm_command_receive(void) {
  USBSS_UEP2_RX_DMA = (uint32_t)(uintptr_t)command_buffer;
  command_burst_armed = kCommandBurst;
  USBSS_UEP2_RX_CTRL |= (kCommandBurst << USB3_EP_PACKETS_SHIFT) | (USB3_EP_RESPONSE_ACK << USB3_EP_RESPONSE_SHIFT);
}

static void arm_samples(void) {
  burst_waiting = 0;
  USBSS_UEP1_TX_DMA = (uint32_t)(uintptr_t)burst_data;
  USBSS_UEP1_TX_CTRL &= USB3_EP_SEQUENCE_MASK;
  sample_offer_arm(&offer, burst_packets, USBSS_UEP1_TX_CTRL);
  USBSS_UEP1_TX_CTRL |= in_ready(burst_packets, burst_last_bytes);
  send_erdy(kSampleEndpoint, kErdyIn, burst_packets);
}

static void arm_control(void) {
  if (control_receives) {
    USBSS_UEP0_RX_CTRL = control_response;
  } else {
    USBSS_UEP0_TX_CTRL = control_response;
  }
  USBSS_USB_FC_CTRL = USB3_ERDY_EP0;
}

static void arm_reply(void);

static void start_turn(enum Usb3SlotUser user) {
  switch (user) {
    case USB3_SLOT_SAMPLES:
      arm_samples();
      break;
    case USB3_SLOT_CONTROL:
      arm_control();
      break;
    case USB3_SLOT_REPLY:
      arm_reply();
      break;
    case USB3_SLOT_FREE:
      break;
  }
}

static void end_turn(enum Usb3SlotUser user) { start_turn(usb3_slot_release(&slot, user)); }

static void drop_samples(void) {
  sample_offer_arm(&offer, 0, 0);
  burst_waiting = 0;
  end_turn(USB3_SLOT_SAMPLES);
}

static volatile uint32_t* setup_words(void) { return (volatile uint32_t*)(void*)control_buffer; }

static void remember_control_buffer(void) {
  for (uint32_t i = 0; i < kSetupWords; ++i) control_left[i] = setup_words()[i];
}

static void empty_control_buffer(void) {
  for (uint32_t i = 0; i < kSetupWords; ++i) setup_words()[i] = kNoSetup;
  remember_control_buffer();
}

static int setup_arrived(void) {
  for (uint32_t polls = 0; polls < kSetupPolls; ++polls) {
    for (uint32_t i = 0; i < kSetupWords; ++i) {
      if (setup_words()[i] != control_left[i]) return 1;
    }
  }
  return 0;
}

static void refuse_lost_setup(void) {
  blackbox_log(0x19, USBSS_UEP1_TX_CTRL);
  USBSS_UEP0_RX_CTRL = USB3_EP_STALL_ONE;
  USBSS_UEP0_TX_CTRL = USB3_EP_STALL_ONE;
  USBSS_USB_FC_CTRL = USB3_ERDY_EP0;
}

static void forget_reply(void) {
  reply_offered = 0;
  reply_gave_way = 0;
  reply_crossed_by_setup = 0;
}

static void end_offered_reply(void) {
  uint32_t sequence = USBSS_UEP2_TX_CTRL & USB3_EP_SEQUENCE_MASK;
  if (reply_crossed_by_setup && sequence == reply_sequence) {
    sequence = (sequence + USB3_EP_SEQUENCE_ONE) & USB3_EP_SEQUENCE_MASK;
  }
  USBSS_UEP2_TX_CTRL = sequence;
  forget_reply();
  end_turn(USB3_SLOT_REPLY);
}

static void init_endpoints(void) {
  forget_reply();
  empty_control_buffer();
  usb3_slot_reset(&slot);
  sample_offer_arm(&offer, 0, 0);
  burst_waiting = 0;
  USBSS_UEP_CFG = USB3_EP0_RX_ENABLE | USB3_EP0_TX_ENABLE;
  USBSS_UEP0_DMA = (uint32_t)(uintptr_t)control_buffer;
  USBSS_UEP_CFG |= USB3_EP1_TX_ENABLE;
  USBSS_UEP1_TX_DMA = (uint32_t)(uintptr_t)data_link_ring();
  USBSS_UEP_CFG |= USB3_EP2_TX_ENABLE;
  USBSS_UEP2_TX_DMA = (uint32_t)(uintptr_t)reply_buffer;
  USBSS_UEP_CFG |= USB3_EP2_RX_ENABLE;
  arm_command_receive();
}

static void reinit_endpoints(void) {
  USBSS_UEP1_TX_CTRL = 0;
  USBSS_UEP2_TX_CTRL = 0;
  USBSS_UEP2_RX_CTRL = 0;
  init_endpoints();
}

static void set_serial_from_chip_id(void) {
  enum : uint32_t { kChipIdAddress = 0x77FE4u, kChipIdWords = 2u };
  uint32_t words[kChipIdWords];
  uint8_t chip_id[USB3_CHIP_ID_BYTES];
  if (flash_read(kChipIdAddress, words, kChipIdWords) != kFlashOk) return;
  for (uint32_t i = 0; i < USB3_CHIP_ID_BYTES; ++i) chip_id[i] = (uint8_t)(words[i / 4u] >> (8u * (i % 4u)));
  usb3_set_chip_id(chip_id);
}

void usb3_init(Usb3CommandHandler handler, Usb3VendorHandler vendor, Usb3VendorCommandHandler vendor_command) {
  command_handler = handler;
  vendor_handler = vendor;
  vendor_command_handler = vendor_command;
  link_trained = 0;
  set_serial_from_chip_id();
  blackbox_log(1, 0);
  USBHS_USB_CONTROL = 0;
  blackbox_log(2, 0);
  delay_ms(kUsb2OffSettleMs);
  blackbox_log(3, USBSS_LINK_STATUS);
  usb3_link_start(init_endpoints);
  blackbox_log(4, USBSS_LINK_STATUS);
}

static void clear_halt(uint8_t endpoint_address) {
  blackbox_log(0x43, endpoint_address);
  blackbox_log(0x46, R32_STK_CNTL);
  if (endpoint_address == kCommandEndpoint) {
    USBSS_UEP2_RX_CTRL = 0;
    arm_command_receive();
    send_erdy(kCommandEndpoint, kErdyOut, kCommandBurst);
  } else if (endpoint_address == (kCommandEndpoint | kEndpointIn)) {
    USBSS_UEP2_TX_CTRL = 0;
    USBSS_UEP2_TX_DMA = (uint32_t)(uintptr_t)reply_buffer;
    forget_reply();
    end_turn(USB3_SLOT_REPLY);
  } else if (endpoint_address == (kSampleEndpoint | kEndpointIn)) {
    USBSS_UEP1_TX_CTRL = 0;
    drop_samples();
    data_link_hold();
  }
}

static void apply_action(const struct Usb3Answer* answer) {
  switch (answer->action) {
    case USB3_ACTION_SET_ADDRESS:
      pending_address = answer->argument;
      address_pending = 1;
      break;
    case USB3_ACTION_CONFIGURE:
      reinit_endpoints();
      configured = 1;
      break;
    case USB3_ACTION_UNCONFIGURE:
      reinit_endpoints();
      configured = 0;
      break;
    case USB3_ACTION_CLEAR_HALT:
      clear_halt(answer->argument);
      break;
    case USB3_ACTION_NONE:
      break;
  }
}

static void control_setup(void) {
  struct Usb3Setup setup;
  struct Usb3Answer answer;
  USBSS_UEP0_RX_CTRL = 0;
  USBSS_UEP0_TX_CTRL = 0;
  address_pending = 0;
  enumeration_ending = 0;
  reply_crossed_by_setup |= reply_offered;
  end_turn(USB3_SLOT_CONTROL);
  if (!setup_arrived()) {
    refuse_lost_setup();
    return;
  }
  usb3_setup_parse(control_buffer, &setup);
  empty_control_buffer();
  enumeration_ending = (uint8_t)usb3_setup_ends_enumeration(&setup, &kDescriptors);
  if (usb3_setup_is_standard(&setup)) {
    answer = usb3_standard_answer(&setup, &kDescriptors, &device_status, standard_scratch);
  } else {
    answer = usb3_vendor_answer(&setup, vendor_command_handler, vendor_handler, vendor_reply, sizeof vendor_reply);
  }
  apply_action(&answer);
  control_receives = !usb3_setup_is_in(&setup);
  if (control_receives) {
    control_response = answer.kind == USB3_ANSWER_STALL ? USB3_EP_STALL_ONE : USB3_EP0_ACK_ONE;
  } else {
    if (answer.kind == USB3_ANSWER_DATA) {
      memcpy(control_buffer, answer.data, answer.length);
      remember_control_buffer();
    }
    control_response = answer.kind == USB3_ANSWER_STALL ? USB3_EP_STALL_ONE : (USB3_EP0_TX_ACK_ONE | answer.length);
  }
  const int data_stage = answer.kind == USB3_ANSWER_DATA || answer.kind == USB3_ANSWER_RECEIVE;
  if (!data_stage || usb3_slot_take(&slot, USB3_SLOT_CONTROL)) arm_control();
}

static void control_out_done(void) {
  const uint32_t control = USBSS_UEP0_RX_CTRL;
  if ((control & USB3_EP0_RX_SETUP) != 0) {
    control_setup();
    return;
  }
  if ((control & USB3_EP0_RX_STATUS) != 0) {
    if (address_pending) {
      address_pending = 0;
      link_up = 1;
      configured = 0;
      usb3_link_set_address(pending_address);
    }
    if (enumeration_ending) enumerated = 1;
    USBSS_UEP0_RX_CTRL = 0;
    USBSS_UEP0_TX_CTRL = 0;
    end_turn(USB3_SLOT_CONTROL);
    return;
  }
  empty_control_buffer();
  USBSS_UEP0_RX_CTRL = USB3_EP0_ACK_ONE;
  USBSS_USB_FC_CTRL = USB3_ERDY_EP0;
  end_turn(USB3_SLOT_CONTROL);
}

static void control_in_done(void) {
  USBSS_UEP0_RX_CTRL = USB3_EP0_ACK_ONE;
  USBSS_UEP0_TX_CTRL = USB3_EP0_TX_ACK_ONE;
  USBSS_USB_FC_CTRL = USB3_ERDY_EP0;
  end_turn(USB3_SLOT_CONTROL);
}

static void arm_reply(void) {
  reply_offered = 1;
  reply_gave_way = 0;
  reply_sequence = USBSS_UEP2_TX_CTRL & USB3_EP_SEQUENCE_MASK;
  USBSS_UEP2_TX_DMA = (uint32_t)(uintptr_t)reply_buffer;
  USBSS_UEP2_TX_CTRL |= in_ready(1, reply_length);
  send_erdy(kCommandEndpoint, kErdyIn, 1);
}

static void command_done(void) {
  if (reply_offered) end_offered_reply();
  const uint32_t control = USBSS_UEP2_RX_CTRL;
  const uint32_t last_bytes = control & kLastPacketBytesMask;
  const uint32_t received = command_burst_armed - packets_of(control);
  const int short_packet = ((control >> USB3_EP_RX_SHORT_PACKET_SHIFT) & 1u) != 0;
  const uint32_t length = short_packet ? kPacketBytes * (received - 1u) + last_bytes : kPacketBytes * received;
  const uint16_t answer_length = command_handler(command_buffer, (uint16_t)length, reply_buffer);
  if (answer_length > 0) {
    reply_length = answer_length;
    if (usb3_slot_take(&slot, USB3_SLOT_REPLY)) arm_reply();
  }
  USBSS_UEP2_RX_CTRL &= USB3_EP_SEQUENCE_MASK;
  arm_command_receive();
  send_erdy(kCommandEndpoint, kErdyOut, kCommandBurst);
}

static void reply_done(void) {
  USBSS_UEP2_TX_CTRL &= USB3_EP_SEQUENCE_MASK;
  if (slot.user != USB3_SLOT_REPLY) return;
  if (USBSS_UEP2_TX_CTRL == reply_sequence) {
    arm_reply();
    return;
  }
  USBSS_UEP2_TX_DMA = 0;
  forget_reply();
  end_turn(USB3_SLOT_REPLY);
}

static void sample_transfer_done(void) {
  const uint32_t control = USBSS_UEP1_TX_CTRL;
  uint32_t address;
  uint8_t left;
  const uint8_t offered = offer.packets;
  if (packets_of(control) == 0 && sample_offer_armed(&offer) && !usb3_slot_others_wait(&slot) &&
      data_link_fast(&address)) {
    const uint32_t sequence = control & USB3_EP_SEQUENCE_MASK;
    USBSS_UEP1_TX_DMA = address;
    USBSS_UEP1_TX_CTRL = sequence | in_ready(DATA_TRANSFER_PACKETS, DATA_PACKET_BYTES);
    send_erdy(kSampleEndpoint, kErdyIn, DATA_TRANSFER_PACKETS);
    sample_offer_arm(&offer, DATA_TRANSFER_PACKETS, sequence);
    data_link_fast_taken();
    USBSS_USB_STATUS = USB3_DEVICE_TRANSFER_DONE;
    return;
  }
  USBSS_UEP1_TX_CTRL &= USB3_EP_SEQUENCE_MASK;
  if (sample_offer_done(&offer, USBSS_UEP1_TX_CTRL, &left)) {
    if (reply_gave_way && left < offered) end_offered_reply();
    end_turn(USB3_SLOT_SAMPLES);
    if (sample_done != NULL) sample_done(left);
  }
  USBSS_USB_STATUS = USB3_DEVICE_TRANSFER_DONE;
}

static void link_message(uint32_t status) {
  if ((status & USB3_DEVICE_LMP_RECEIVED) != 0) {
    if ((USBSS_LMP_RX_DATA0 & USB3_LMP_SUBTYPE_MASK) == USB3_LMP_PORT_CONFIGURATION) {
      USBSS_LMP_TX_DATA0 = USB3_LMP_PORT_CONFIGURATION_ACCEPTED;
      USBSS_LMP_TX_DATA1 = 0;
      USBSS_LMP_TX_DATA2 = 0;
    }
    USBSS_USB_STATUS = USB3_DEVICE_LMP_RECEIVED;
    return;
  }
  if ((status & USB3_DEVICE_ITP) != 0) USBSS_USB_STATUS = USB3_DEVICE_ITP;
}

void usb3_interrupt(void) {
  const uint32_t status = USBSS_USB_STATUS;
  if ((status & USB3_DEVICE_TRANSFER_DONE) == 0) {
    link_message(status);
    return;
  }
  const uint32_t endpoint = (status >> kEndpointShift) & kEndpointMask;
  const int in = ((status >> kDirectionInShift) & 1u) != 0;
  if (endpoint == kSampleEndpoint && in) {
    sample_transfer_done();
  } else if (endpoint == kCommandEndpoint) {
    if (in) {
      reply_done();
    } else {
      command_done();
    }
  } else if (endpoint == 0) {
    if (in) {
      control_in_done();
    } else {
      control_out_done();
    }
  }
}

void usb3_link_interrupt(void) {
  const uint32_t flags = USBSS_LINK_INT_FLAG;
  blackbox_log(0x10, flags);
  const uint32_t events = usb3_link_service();
  if ((events & USB3_LINK_EVENT_READY) != 0) link_trained = 1;
  if ((events & (USB3_LINK_EVENT_READY | USB3_LINK_EVENT_DETACHED | USB3_LINK_EVENT_NO_TERMINATION)) != 0) {
    configured = 0;
  }
  if ((flags & (USB3_FLAG_HOT_RESET | USB3_FLAG_WARM_RESET)) != 0) reset_seen = 1;
  if ((flags & USB3_FLAG_HOT_RESET) != 0) {
    USBSS_UEP0_RX_CTRL = 0;
    reinit_endpoints();
    device_status = (struct Usb3DeviceStatus){0};
    configured = 0;
  }
  if ((flags & USB3_FLAG_LINK_READY) != 0 && sample_offer_armed(&offer)) {
    const uint32_t left = packets_of(USBSS_UEP1_TX_CTRL);
    if (left != 0) {
      send_erdy(kSampleEndpoint, kErdyIn, left);
      blackbox_log(0x16, left);
    }
  }
}

int usb3_configured(void) { return configured; }

int usb3_link_trained(void) { return link_trained; }

int usb3_link_up(void) { return link_up; }

int usb3_enumerated(void) { return enumerated; }

void usb3_stop(void) { usb3_link_stop(); }

void usb3_sample_send(const uint8_t* data, uint8_t packets, uint16_t last_bytes) {
  burst_data = data;
  burst_packets = packets;
  burst_last_bytes = last_bytes;
  burst_waiting = 1;
  if (usb3_slot_take(&slot, USB3_SLOT_SAMPLES)) arm_samples();
}

void usb3_command_reply(const uint8_t* reply, uint16_t length) {
  if (!configured || length > kReplyBytes) return;
  memcpy(reply_buffer, reply, length);
  reply_length = length;
  if (usb3_slot_take(&slot, USB3_SLOT_REPLY)) arm_reply();
}

int usb3_take_reset(void) {
  const int seen = reset_seen;
  reset_seen = 0;
  return seen;
}

int usb3_sample_armed(void) { return sample_offer_armed(&offer) || burst_waiting; }

void usb3_sample_nudge(void) {
  const uint32_t left = packets_of(USBSS_UEP1_TX_CTRL);
  if (!sample_offer_armed(&offer) || left == 0) return;
  send_erdy(kSampleEndpoint, kErdyIn, left);
  blackbox_repeat(0x17);
}

int usb3_turn_blocks_others(void) { return slot.user != USB3_SLOT_FREE && usb3_slot_others_wait(&slot); }

uint32_t usb3_turns(void) { return slot.turns; }

static void halt_samples(void) {
  drop_samples();
  data_link_hold();
  USBSS_UEP1_TX_CTRL = (USBSS_UEP1_TX_CTRL & USB3_EP_SEQUENCE_MASK) | USB3_EP_STALL_ONE;
  send_erdy(kSampleEndpoint, kErdyIn, 1);
}

static void refuse_control(void) {
  control_response = USB3_EP_STALL_ONE;
  arm_control();
  end_turn(USB3_SLOT_CONTROL);
}

static void put_reply_back(void) {
  USBSS_UEP2_TX_CTRL &= USB3_EP_SEQUENCE_MASK;
  reply_gave_way = 1;
  start_turn(usb3_slot_put_last(&slot, USB3_SLOT_REPLY));
}

int usb3_control_unfinished(void) { return slot.user == USB3_SLOT_CONTROL && !control_receives; }

void usb3_control_nudge(void) {
  const uint32_t event_waits = (USBSS_UEP0_RX_CTRL | USBSS_UEP0_TX_CTRL) & USB3_EP_EVENT;
  if (!usb3_control_unfinished() || event_waits != 0) return;
  USBSS_UEP0_RX_CTRL = USB3_EP0_ACK_ONE;
  USBSS_USB_FC_CTRL = USB3_ERDY_EP0;
  blackbox_log(0x1A, USBSS_UEP0_TX_CTRL);
}

void usb3_turn_give_way(void) {
  blackbox_log(0x18, slot.user);
  switch (slot.user) {
    case USB3_SLOT_SAMPLES:
      halt_samples();
      break;
    case USB3_SLOT_CONTROL:
      refuse_control();
      break;
    case USB3_SLOT_REPLY:
      put_reply_back();
      break;
    default:
      break;
  }
}

void usb3_sample_reset(Usb3SampleDone done) {
  sample_done = done;
  USBSS_UEP1_TX_CTRL &= USB3_EP_SEQUENCE_MASK;
  drop_samples();
}

void usb3_sample_state(uint32_t* values) {
  values[0] = USBSS_UEP1_TX_CTRL;
  values[1] = USBSS_UEP1_TX_DMA;
  values[2] = USBSS_USB_STATUS;
  values[3] = USBSS_LINK_STATUS;
}
