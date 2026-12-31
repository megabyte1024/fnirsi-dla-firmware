/*
 * SPDX-License-Identifier: MIT
 */

#include "usb2.h"

#include "usb2_registers.h"

enum : uint8_t { kEp0Size = 64 };

enum : uint8_t {
  kReqGetStatus = 0,
  kReqClearFeature = 1,
  kReqSetAddress = 5,
  kReqGetDescriptor = 6,
  kReqGetConfiguration = 8,
  kReqSetConfiguration = 9,
  kDescDevice = 1,
  kDescConfiguration = 2,
  kDescString = 3,
  kDescQualifier = 6,
  kTypeMask = 0x60,
};

static const uint8_t kDeviceDescriptor[] = {18, 1, 0x00, 0x02, 0xFF, 0x00, 0x00, kEp0Size, 0x86, 0x1A, 0x37, 0x55,
                                            0x00, 0x01, 0, 0, 0, 1};
static const uint8_t kQualifierDescriptor[] = {10, 6, 0x00, 0x02, 0xFF, 0x00, 0x00, kEp0Size, 1, 0};
static const uint8_t kConfigurationDescriptor[] = {
    9, 2, 39, 0, 1, 1, 0, 0x80, 50,
    9, 4, 0, 0, 3, 0xFF, 0x00, 0x00, 0,
    7, 5, 0x81, 2, 0x00, 0x02, 0,
    7, 5, 0x02, 2, 0x00, 0x02, 0,
    7, 5, 0x82, 2, 0x00, 0x02, 0,
};
static const uint8_t kLanguageDescriptor[] = {4, 3, 0x09, 0x04};

static uint8_t ep0_buffer[kEp0Size] __attribute__((section(".dmadata"), aligned(16)));
static uint8_t ep2_rx_buffer[kUsb2CommandPacketBytes] __attribute__((section(".dmadata"), aligned(16)));
static uint8_t ep2_tx_buffer[kUsb2CommandPacketBytes] __attribute__((section(".dmadata"), aligned(16)));
static uint8_t pending_address;
static uint8_t configuration;

static void reset_command_endpoint(void) {
  R16_UEP2_T_LEN = 0;
  R8_UEP2_TX_CTRL = USB2_RESPOND_NAK;
  R8_UEP2_RX_CTRL = USB2_RESPOND_ACK;
}

static void reset_endpoints(void) {
  R8_USB_DEV_AD = 0;
  pending_address = 0;
  configuration = 0;
  R16_UEP0_T_LEN = 0;
  R8_UEP0_TX_CTRL = USB2_RESPOND_NAK;
  R8_UEP0_RX_CTRL = USB2_RESPOND_ACK;
  reset_command_endpoint();
}

void usb2_init(void) {
  R8_USB_CTRL = 0;
  R8_USB_CTRL = USB2_HIGH_SPEED_DEVICE;
  R8_USB_INT_EN = USB2_FLAG_SETUP | USB2_FLAG_TRANSFER | USB2_FLAG_BUS_RESET;
  R8_UEP2_3_MOD = USB2_EP2_RX_ENABLE | USB2_EP2_TX_ENABLE;
  R16_UEP0_MAX_LEN = kEp0Size;
  R16_UEP2_MAX_LEN = kUsb2CommandPacketBytes;
  R32_UEP0_RT_DMA = (uint32_t)(uintptr_t)ep0_buffer;
  R32_UEP2_RX_DMA = (uint32_t)(uintptr_t)ep2_rx_buffer;
  R32_UEP2_TX_DMA = (uint32_t)(uintptr_t)ep2_tx_buffer;
  reset_endpoints();
}

static int32_t answer(const uint8_t* data, uint16_t length, uint16_t requested) {
  const uint16_t sent = length < requested ? length : requested;
  for (uint16_t i = 0; i < sent; ++i) ep0_buffer[i] = data[i];
  return sent;
}

static int32_t standard_request(void) {
  const uint8_t request = ep0_buffer[1];
  const uint8_t value_low = ep0_buffer[2];
  const uint8_t value_high = ep0_buffer[3];
  const uint8_t index_low = ep0_buffer[4];
  const uint16_t requested = (uint16_t)(ep0_buffer[6] | (ep0_buffer[7] << 8));
  static const uint8_t zero_status[2] = {0, 0};
  switch (request) {
    case kReqGetDescriptor:
      if (value_high == kDescDevice) return answer(kDeviceDescriptor, sizeof kDeviceDescriptor, requested);
      if (value_high == kDescConfiguration) {
        return answer(kConfigurationDescriptor, sizeof kConfigurationDescriptor, requested);
      }
      if (value_high == kDescQualifier) return answer(kQualifierDescriptor, sizeof kQualifierDescriptor, requested);
      if (value_high == kDescString && value_low == 0) {
        return answer(kLanguageDescriptor, sizeof kLanguageDescriptor, requested);
      }
      return -1;
    case kReqSetAddress:
      pending_address = value_low;
      return 0;
    case kReqSetConfiguration:
      configuration = value_low;
      reset_command_endpoint();
      return 0;
    case kReqGetConfiguration:
      return answer(&configuration, 1, requested);
    case kReqGetStatus:
      return answer(zero_status, 2, requested);
    case kReqClearFeature:
      if ((index_low & 0x7F) == 2) {
        if ((index_low & 0x80) != 0) {
          R8_UEP2_TX_CTRL = USB2_RESPOND_NAK;
        } else {
          R8_UEP2_RX_CTRL = USB2_RESPOND_ACK;
        }
      }
      return 0;
    default:
      return -1;
  }
}

static void on_setup(void) {
  const int32_t length = (ep0_buffer[0] & kTypeMask) == 0 ? standard_request() : -1;
  if (length < 0) {
    R16_UEP0_T_LEN = 0;
    R8_UEP0_TX_CTRL = USB2_RESPOND_STALL;
    R8_UEP0_RX_CTRL = USB2_RESPOND_STALL;
    return;
  }
  R16_UEP0_T_LEN = (uint16_t)length;
  R8_UEP0_TX_CTRL = USB2_RESPOND_ACK | USB2_TOGGLE_1;
  R8_UEP0_RX_CTRL = USB2_RESPOND_ACK | USB2_TOGGLE_1;
}

static void on_ep0(uint8_t token) {
  if (token == USB2_TOKEN_IN && pending_address != 0) {
    R8_USB_DEV_AD = pending_address;
    pending_address = 0;
  }
  R16_UEP0_T_LEN = 0;
  R8_UEP0_TX_CTRL = USB2_RESPOND_NAK;
  R8_UEP0_RX_CTRL = USB2_RESPOND_ACK | USB2_TOGGLE_1;
}

static void on_ep2(uint8_t token, uint8_t status, Usb2CommandHandler handler) {
  if (token == USB2_TOKEN_OUT) {
    if ((status & USB2_STATUS_TOGGLE_OK) == 0) return;
    R8_UEP2_RX_CTRL ^= USB2_TOGGLE_1;
    const uint16_t reply = handler(ep2_rx_buffer, R16_USB_RX_LEN, ep2_tx_buffer);
    if (reply != 0) {
      R16_UEP2_T_LEN = reply;
      R8_UEP2_TX_CTRL = (uint8_t)((R8_UEP2_TX_CTRL & ~USB2_RESPONSE_MASK) | USB2_RESPOND_ACK);
    }
  } else if (token == USB2_TOKEN_IN) {
    R8_UEP2_TX_CTRL = (uint8_t)(((R8_UEP2_TX_CTRL ^ USB2_TOGGLE_1) & ~USB2_RESPONSE_MASK) | USB2_RESPOND_NAK);
  }
}

void usb2_poll(Usb2CommandHandler handler) {
  const uint8_t flags = R8_USB_INT_FG;
  if ((flags & USB2_FLAG_BUS_RESET) != 0) {
    reset_endpoints();
    R8_USB_INT_FG = USB2_FLAG_BUS_RESET;
  }
  if ((flags & USB2_FLAG_SETUP) != 0) {
    on_setup();
    R8_USB_INT_FG = USB2_FLAG_SETUP;
  }
  if ((flags & USB2_FLAG_TRANSFER) != 0) {
    const uint8_t status = R8_USB_INT_ST;
    const uint8_t endpoint = status & USB2_STATUS_ENDPOINT_MASK;
    const uint8_t token = (status >> USB2_STATUS_TOKEN_SHIFT) & USB2_STATUS_TOKEN_MASK;
    if (endpoint == 0) on_ep0(token);
    if (endpoint == 2) on_ep2(token, status, handler);
    R8_USB_INT_FG = USB2_FLAG_TRANSFER;
  }
}

int usb2_configured(void) { return configuration != 0; }
