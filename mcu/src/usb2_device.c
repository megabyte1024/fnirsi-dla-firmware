/*
 * SPDX-License-Identifier: MIT
 */

#include "usb2_device.h"

#include <stdalign.h>
#include <string.h>

#include "blackbox.h"
#include "data_link.h"
#include "data_path.h"
#include "delay.h"
#include "usb2_registers.h"
#include "usb3_descriptors.h"
#include "usb3_requests.h"

enum : uint32_t {
  kControlPacketBytes = 64u,
  kBulkPacketBytes = 512u,
  kReplyBytes = 64u,
  kSampleEndpoint = 1u,
  kCommandEndpoint = 2u,
  kEndpointIn = 0x80u,
  kLongestPacketUs = 12u,
  kBlackboxPacketTooLate = 0x47u,
  kCommandWindowEveryMs = 8u,
  kPacketsInCommandWindow = 14u,
  kPacketsWhileFrameArrives = 64u,
  kEnabledFlags = USB2_FLAG_SETUP | USB2_FLAG_TRANSFER | USB2_FLAG_BUS_RESET,
  kEventMask = USB2_STATUS_ENDPOINT_MASK | (USB2_STATUS_TOKEN_MASK << USB2_STATUS_TOKEN_SHIFT),
  kSamplePacketTaken = kSampleEndpoint | (USB2_TOKEN_IN << USB2_STATUS_TOKEN_SHIFT),
};

static const uint8_t kDevice[] = {18, 1, 0x10, 0x02, 0xFF, 0x80, 0x55, kControlPacketBytes,
                                  0x86, 0x1A, 0x37, 0x55, 0x00, 0x01, 1, 2, 3, 1};
static const uint8_t kQualifier[] = {10, 6, 0x10, 0x02, 0xFF, 0x80, 0x55, kControlPacketBytes, 1, 0};
static const uint8_t kConfiguration[] = {
    9, 2, 39, 0, 1, 1, 0, 0x80, 250,
    9, 4, 0, 0, 3, 0xFF, 0xFF, 0xFF, 0,
    7, 5, kSampleEndpoint | kEndpointIn, 2, 0x00, 0x02, 0,
    7, 5, kCommandEndpoint, 2, 0x00, 0x02, 0,
    7, 5, kCommandEndpoint | kEndpointIn, 2, 0x00, 0x02, 0,
};
static const struct Usb3Descriptors kDescriptors = {
    .device = kDevice,
    .config = kConfiguration,
    .bos = usb3_bos_descriptor,
    .qualifier = kQualifier,
    .strings = usb3_string_descriptors,
    .string_count = USB3_STRING_DESCRIPTORS,
};

static alignas(16) uint8_t control_buffer[kControlPacketBytes] __attribute__((section(".dmadata")));
static alignas(16) uint8_t command_buffer[kBulkPacketBytes] __attribute__((section(".dmadata")));
static alignas(16) uint8_t reply_buffer[kReplyBytes] __attribute__((section(".dmadata")));

static Usb3CommandHandler command_handler;
static Usb3VendorHandler vendor_handler;
static Usb3VendorCommandHandler vendor_command_handler;
static Usb3SampleDone sample_done;
static struct Usb3DeviceStatus device_status;
static uint8_t vendor_reply[kControlPacketBytes - 1u];
static uint8_t standard_scratch[2];
static uint8_t pending_address;
static volatile uint8_t configured;
static volatile uint8_t enumerated;
static volatile uint8_t host_seen;
static volatile uint8_t reset_seen;
static volatile uint8_t burst_armed;
static uint32_t burst_address;
static uint32_t burst_left;
static uint16_t packet_length;
static uint8_t armed_toggle;
static uint32_t next_address;
static uint8_t control_open;
static uint8_t packets_with_commands_open;

static void forget_burst(void) { burst_armed = 0; }

static void set_command_response(uint8_t response) {
  R8_UEP2_RX_CTRL = (uint8_t)((R8_UEP2_RX_CTRL & ~USB2_RESPONSE_MASK) | response);
}

static void answer_busy_while_flagged(void) {
  R8_USB_CTRL = USB2_HIGH_SPEED_DEVICE;
  set_command_response(USB2_RESPOND_ACK);
}

static void refuse_commands_then_go_on_alone(void) {
  const int refused_since_packet_before = (R8_UEP2_RX_CTRL & USB2_RESPONSE_MASK) == USB2_RESPOND_NAK;
  set_command_response(USB2_RESPOND_NAK);
  if (refused_since_packet_before) R8_USB_CTRL = USB2_HIGH_SPEED_DEVICE_NEVER_BUSY;
}

static void set_sample_response(uint8_t response) {
  R8_UEP1_TX_CTRL = (uint8_t)((R8_UEP1_TX_CTRL & ~USB2_RESPONSE_MASK) | response);
}

static void reset_endpoints(void) {
  R8_USB_DEV_AD = 0;
  pending_address = 0;
  configured = 0;
  device_status = (struct Usb3DeviceStatus){0};
  control_open = 0;
  packets_with_commands_open = 0;
  forget_burst();
  R16_UEP0_T_LEN = 0;
  R8_UEP0_TX_CTRL = USB2_RESPOND_NAK;
  R8_UEP0_RX_CTRL = USB2_RESPOND_ACK;
  R16_UEP1_T_LEN = 0;
  R8_UEP1_TX_CTRL = USB2_RESPOND_NAK | USB2_AUTO_TOGGLE;
  R16_UEP2_T_LEN = 0;
  R8_UEP2_TX_CTRL = USB2_RESPOND_NAK;
  R8_UEP2_RX_CTRL = USB2_RESPOND_ACK;
}

void usb2_device_start(Usb3CommandHandler handler, Usb3VendorHandler vendor, Usb3VendorCommandHandler vendor_command) {
  command_handler = handler;
  vendor_handler = vendor;
  vendor_command_handler = vendor_command;
  host_seen = 0;
  reset_seen = 0;
  enumerated = 0;
  R8_USB_CTRL = USB2_CLEAR_ALL;
  R8_USB_CTRL = 0;
  R8_UEP4_1_MOD = USB2_EP1_TX_ENABLE | USB2_EP1_DOUBLE_BUFFER;
  R8_UEP2_3_MOD = USB2_EP2_RX_ENABLE | USB2_EP2_TX_ENABLE;
  R16_UEP0_MAX_LEN = kControlPacketBytes;
  R16_UEP2_MAX_LEN = kBulkPacketBytes;
  R32_UEP0_RT_DMA = (uint32_t)(uintptr_t)control_buffer;
  R32_UEP2_RX_DMA = (uint32_t)(uintptr_t)command_buffer;
  R32_UEP2_TX_DMA = (uint32_t)(uintptr_t)reply_buffer;
  reset_endpoints();
  R8_USB_INT_FG = 0xFF;
  R8_USB_INT_EN = kEnabledFlags;
  R8_USB_CTRL = USB2_HIGH_SPEED_DEVICE;
  R32_PFIC_IENR1 = 1u << USB2_IRQ_DEVICE;
}

void usb2_device_stop(void) {
  R32_PFIC_IRER1 = 1u << USB2_IRQ_DEVICE;
  R8_USB_INT_EN = 0;
  R8_USB_CTRL = USB2_CLEAR_ALL;
  configured = 0;
  forget_burst();
}

static void set_sample_buffer(uint8_t toggle, uint32_t address) {
  *(toggle != 0 ? &R32_UEP1_RX_DMA : &R32_UEP1_TX_DMA) = address;
}

static uint32_t address_after_armed_packet(void) {
  uint32_t next_burst;
  if (burst_left >= 2u * kBulkPacketBytes) return burst_address + kBulkPacketBytes;
  return burst_left == kBulkPacketBytes && data_link_fast(&next_burst) ? next_burst : 0;
}

static void prepare_next_packet(void) {
  next_address = address_after_armed_packet();
  if (next_address != 0) set_sample_buffer(armed_toggle ^ USB2_TOGGLE_1, next_address);
  const int reply_offered = (R8_UEP2_TX_CTRL & USB2_RESPONSE_MASK) == USB2_RESPOND_ACK;
  if (next_address != 0 && !control_open && !reply_offered && packets_with_commands_open == 0) {
    refuse_commands_then_go_on_alone();
  } else {
    answer_busy_while_flagged();
  }
  if (packets_with_commands_open != 0) --packets_with_commands_open;
}

static void arm_packet(void) {
  packet_length = (uint16_t)(burst_left < kBulkPacketBytes ? burst_left : kBulkPacketBytes);
  armed_toggle = R8_UEP1_TX_CTRL & USB2_TOGGLE_1;
  set_sample_buffer(armed_toggle, burst_address);
  R16_UEP1_T_LEN = packet_length;
  prepare_next_packet();
  set_sample_response(USB2_RESPOND_ACK);
}

static int sample_packet_gone(void) { return burst_armed && (R8_UEP1_TX_CTRL & USB2_TOGGLE_1) != armed_toggle; }

static int next_packet_goes_out(void) {
  uint32_t next_burst;
  if (next_address != 0 && (burst_left != kBulkPacketBytes || data_link_fast(&next_burst))) return 1;
  answer_busy_while_flagged();
  set_sample_response(USB2_RESPOND_NAK);
  return 0;
}

static void sample_packet_taken(int next_goes_out) {
  if (next_goes_out) {
    const int burst_ends = burst_left == kBulkPacketBytes;
    burst_address = next_address;
    burst_left = burst_ends ? DATA_TRANSFER_PACKETS * DATA_PACKET_BYTES : burst_left - kBulkPacketBytes;
    armed_toggle ^= USB2_TOGGLE_1;
    prepare_next_packet();
    if (burst_ends) data_link_fast_taken();
    return;
  }
  burst_address += packet_length;
  burst_left -= packet_length;
  if (burst_left != 0) {
    arm_packet();
    return;
  }
  forget_burst();
  if (sample_done != NULL) sample_done(0);
}

static void take_sample_packet_if_gone(void) {
  if (sample_packet_gone()) sample_packet_taken(next_packet_goes_out());
}

static void halt_samples(void) {
  blackbox_repeat(kBlackboxPacketTooLate);
  data_link_hold();
  set_sample_response(USB2_RESPOND_STALL);
}

static void on_sample_packet(void) {
  const int next_goes_out = next_packet_goes_out();
  R8_USB_INT_FG = USB2_FLAG_TRANSFER;
  if (sample_packet_gone()) {
    sample_packet_taken(next_goes_out);
  } else if (burst_armed) {
    halt_samples();
  }
}

static uint8_t event_endpoint(uint8_t status) { return status & USB2_STATUS_ENDPOINT_MASK; }

static uint8_t event_token(uint8_t status) {
  return (uint8_t)((status >> USB2_STATUS_TOKEN_SHIFT) & USB2_STATUS_TOKEN_MASK);
}

static void withdraw_burst(void) {
  forget_burst();
  answer_busy_while_flagged();
  delay_us(kLongestPacketUs);
  const uint8_t toggle = R8_UEP1_TX_CTRL & USB2_TOGGLE_1;
  const int nothing_on_wire = (R8_USB_INT_FG & USB2_FLAG_TRANSFER) != 0;
  set_sample_response(USB2_RESPOND_NAK);
  if (!nothing_on_wire) delay_us(kLongestPacketUs);
  const int event_waits = (R8_USB_INT_FG & USB2_FLAG_TRANSFER) != 0;
  if (!event_waits || (R8_USB_INT_ST & kEventMask) != kSamplePacketTaken) return;
  if (!nothing_on_wire && (R8_UEP1_TX_CTRL & USB2_TOGGLE_1) == toggle) R8_UEP1_TX_CTRL ^= USB2_TOGGLE_1;
  R8_USB_INT_FG = USB2_FLAG_TRANSFER;
}

static void clear_halt(uint8_t endpoint_address) {
  if (endpoint_address == kCommandEndpoint) {
    R8_UEP2_RX_CTRL = USB2_RESPOND_ACK;
  } else if (endpoint_address == (kCommandEndpoint | kEndpointIn)) {
    R8_UEP2_TX_CTRL = USB2_RESPOND_NAK;
  } else if (endpoint_address == (kSampleEndpoint | kEndpointIn)) {
    withdraw_burst();
    data_link_hold();
    R8_UEP1_TX_CTRL = USB2_RESPOND_NAK | USB2_AUTO_TOGGLE;
  }
}

static void apply_action(const struct Usb3Answer* answer) {
  switch (answer->action) {
    case USB3_ACTION_SET_ADDRESS:
      pending_address = answer->argument;
      break;
    case USB3_ACTION_CONFIGURE:
    case USB3_ACTION_UNCONFIGURE:
      withdraw_burst();
      R8_UEP1_TX_CTRL = USB2_RESPOND_NAK | USB2_AUTO_TOGGLE;
      R8_UEP2_TX_CTRL = USB2_RESPOND_NAK;
      R8_UEP2_RX_CTRL = USB2_RESPOND_ACK;
      configured = answer->action == USB3_ACTION_CONFIGURE;
      break;
    case USB3_ACTION_CLEAR_HALT:
      clear_halt(answer->argument);
      break;
    case USB3_ACTION_NONE:
      break;
  }
}

static void stall_control(void) {
  control_open = 0;
  R16_UEP0_T_LEN = 0;
  R8_UEP0_TX_CTRL = USB2_RESPOND_STALL;
  R8_UEP0_RX_CTRL = USB2_RESPOND_STALL;
}

static void on_setup(void) {
  struct Usb3Setup setup;
  struct Usb3Answer answer;
  answer_busy_while_flagged();
  control_open = 1;
  usb3_setup_parse(control_buffer, &setup);
  pending_address = 0;
  if (usb3_setup_is_standard(&setup)) {
    answer = usb3_standard_answer(&setup, &kDescriptors, &device_status, standard_scratch);
  } else {
    answer = usb3_vendor_answer(&setup, vendor_command_handler, vendor_handler, vendor_reply, sizeof vendor_reply);
  }
  if (answer.kind == USB3_ANSWER_STALL || answer.kind == USB3_ANSWER_RECEIVE) {
    stall_control();
    return;
  }
  apply_action(&answer);
  if (usb3_setup_ends_enumeration(&setup, &kDescriptors)) enumerated = 1;
  if (answer.kind == USB3_ANSWER_DATA) memcpy(control_buffer, answer.data, answer.length);
  R16_UEP0_T_LEN = answer.kind == USB3_ANSWER_DATA ? answer.length : 0;
  R8_UEP0_TX_CTRL = USB2_RESPOND_ACK | USB2_TOGGLE_1;
  R8_UEP0_RX_CTRL = USB2_RESPOND_ACK | USB2_TOGGLE_1;
}

static void on_control_transfer(uint8_t token) {
  if (token == USB2_TOKEN_IN && pending_address != 0) {
    R8_USB_DEV_AD = pending_address;
    pending_address = 0;
  }
  if (token == USB2_TOKEN_OUT || R16_UEP0_T_LEN == 0) control_open = 0;
  R16_UEP0_T_LEN = 0;
  R8_UEP0_TX_CTRL = USB2_RESPOND_NAK;
  R8_UEP0_RX_CTRL = USB2_RESPOND_ACK | USB2_TOGGLE_1;
}

static void offer_reply(uint16_t length) {
  answer_busy_while_flagged();
  R16_UEP2_T_LEN = length;
  R8_UEP2_TX_CTRL = (uint8_t)((R8_UEP2_TX_CTRL & ~USB2_RESPONSE_MASK) | USB2_RESPOND_ACK);
}

static void on_command_transfer(uint8_t token, uint8_t status) {
  if (token == USB2_TOKEN_IN) {
    R8_UEP2_TX_CTRL = (uint8_t)(((R8_UEP2_TX_CTRL ^ USB2_TOGGLE_1) & ~USB2_RESPONSE_MASK) | USB2_RESPOND_NAK);
    return;
  }
  packets_with_commands_open = kPacketsWhileFrameArrives;
  if (token != USB2_TOKEN_OUT || (status & USB2_STATUS_TOGGLE_OK) == 0) return;
  R8_UEP2_RX_CTRL ^= USB2_TOGGLE_1;
  const uint16_t length = command_handler(command_buffer, R16_USB_RX_LEN, reply_buffer);
  if (length != 0) offer_reply(length);
}

static void on_other_transfer(uint8_t status) {
  take_sample_packet_if_gone();
  const uint8_t token = event_token(status);
  if (event_endpoint(status) == kCommandEndpoint) on_command_transfer(token, status);
  if (event_endpoint(status) == 0) on_control_transfer(token);
  R8_USB_INT_FG = USB2_FLAG_TRANSFER;
}

void usb2_device_interrupt(void) {
  const uint8_t flags = R8_USB_INT_FG & kEnabledFlags;
  const uint8_t status = R8_USB_INT_ST;
  if ((flags & USB2_FLAG_TRANSFER) != 0) {
    if ((status & kEventMask) == kSamplePacketTaken) {
      on_sample_packet();
    } else {
      on_other_transfer(status);
    }
  }
  if ((flags & USB2_FLAG_SETUP) != 0) {
    on_setup();
    R8_USB_INT_FG = USB2_FLAG_SETUP;
  }
  if ((flags & USB2_FLAG_BUS_RESET) != 0) {
    reset_endpoints();
    answer_busy_while_flagged();
    host_seen = 1;
    reset_seen = 1;
    R8_USB_INT_FG = USB2_FLAG_BUS_RESET;
  }
}

void usb2_device_let_commands_in(uint32_t now_ms) {
  if (now_ms % kCommandWindowEveryMs != 0) return;
  if (packets_with_commands_open == 0) packets_with_commands_open = kPacketsInCommandWindow;
  answer_busy_while_flagged();
}

int usb2_device_configured(void) { return configured; }

int usb2_device_enumerated(void) { return enumerated; }

int usb2_device_host_seen(void) { return host_seen; }

int usb2_device_take_reset(void) {
  const int seen = reset_seen;
  reset_seen = 0;
  return seen;
}

void usb2_device_command_reply(const uint8_t* reply, uint16_t length) {
  if (!configured || length > kReplyBytes) return;
  memcpy(reply_buffer, reply, length);
  offer_reply(length);
}

void usb2_device_sample_send(const uint8_t* data, uint8_t packets, uint16_t last_bytes) {
  burst_address = (uint32_t)(uintptr_t)data;
  burst_left = (packets - 1u) * DATA_PACKET_BYTES + last_bytes;
  burst_armed = 1;
  arm_packet();
}

void usb2_device_sample_reset(Usb3SampleDone done) {
  sample_done = done;
  withdraw_burst();
}
