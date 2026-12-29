/*
 * SPDX-License-Identifier: MIT
 */

#include "usb3_requests.h"

enum {
  kTypeMask = 0x60u,
  kDirectionIn = 0x80u,
  kRecipientMask = 0x1Fu,
  kRecipientDevice = 0u,
  kRecipientInterface = 1u,
  kRecipientEndpoint = 2u,
  kGetStatus = 0u,
  kClearFeature = 1u,
  kSetFeature = 3u,
  kSetAddress = 5u,
  kGetDescriptor = 6u,
  kGetConfiguration = 8u,
  kSetConfiguration = 9u,
  kGetInterface = 10u,
  kSetInterface = 11u,
  kSetSel = 0x30u,
  kSetIsochDelay = 0x31u,
  kDescriptorDevice = 1u,
  kDescriptorConfig = 2u,
  kDescriptorString = 3u,
  kDescriptorQualifier = 6u,
  kDescriptorBos = 15u,
  kDeviceDescriptorBytes = 18u,
  kFeatureEndpointHalt = 0u,
  kFeatureFunctionSuspend = 0u,
  kFeatureU1Enable = 48u,
  kFeatureU2Enable = 49u,
  kStatusU1Enabled = 0x04u,
  kStatusU2Enabled = 0x08u,
  kSelBytes = 6u,
  kConfigurationValue = 1u,
  kVendorDeviceOut = 0x40u,
  kVendorDeviceIn = 0xC0u,
};

static const uint8_t kEmptyString[2] = {0x02, 0x03};

void usb3_setup_parse(const uint8_t bytes[8], struct Usb3Setup* setup) {
  setup->request_type = bytes[0];
  setup->request = bytes[1];
  setup->value = (uint16_t)(bytes[2] | (bytes[3] << 8));
  setup->index = (uint16_t)(bytes[4] | (bytes[5] << 8));
  setup->length = (uint16_t)(bytes[6] | (bytes[7] << 8));
}

int usb3_setup_is_standard(const struct Usb3Setup* setup) { return (setup->request_type & kTypeMask) == 0; }

int usb3_setup_is_in(const struct Usb3Setup* setup) { return (setup->request_type & kDirectionIn) != 0; }

static struct Usb3Answer stall(void) { return (struct Usb3Answer){USB3_ANSWER_STALL, 0, 0, USB3_ACTION_NONE, 0}; }

static struct Usb3Answer no_data(enum Usb3Action action, uint8_t argument) {
  return (struct Usb3Answer){USB3_ANSWER_NO_DATA, 0, 0, action, argument};
}

static struct Usb3Answer data(const uint8_t* bytes, uint16_t own_length, uint16_t asked) {
  const uint16_t length = asked < own_length ? asked : own_length;
  return (struct Usb3Answer){USB3_ANSWER_DATA, bytes, length, USB3_ACTION_NONE, 0};
}

static uint16_t total_length(const uint8_t* descriptor) { return (uint16_t)(descriptor[2] | (descriptor[3] << 8)); }

static struct Usb3Answer descriptor(const struct Usb3Setup* setup, const struct Usb3Descriptors* descriptors) {
  const uint8_t type = (uint8_t)(setup->value >> 8);
  const uint8_t index = (uint8_t)setup->value;
  if (setup->request_type != kDirectionIn) return stall();
  if (type == kDescriptorDevice) return data(descriptors->device, kDeviceDescriptorBytes, setup->length);
  if (type == kDescriptorConfig) return data(descriptors->config, total_length(descriptors->config), setup->length);
  if (type == kDescriptorBos) return data(descriptors->bos, total_length(descriptors->bos), setup->length);
  if (type == kDescriptorQualifier && descriptors->qualifier != 0) {
    return data(descriptors->qualifier, descriptors->qualifier[0], setup->length);
  }
  if (type != kDescriptorString) return stall();
  if (index >= descriptors->string_count) return data(kEmptyString, sizeof kEmptyString, setup->length);
  return data(descriptors->strings[index], descriptors->strings[index][0], setup->length);
}

int usb3_setup_ends_enumeration(const struct Usb3Setup* setup, const struct Usb3Descriptors* descriptors) {
  const uint8_t type = (uint8_t)(setup->value >> 8);
  const uint8_t index = (uint8_t)setup->value;
  if (!usb3_setup_is_standard(setup)) return 0;
  if (setup->request == kSetConfiguration) return setup->value == kConfigurationValue;
  if (setup->request != kGetDescriptor) return 0;
  if (type == kDescriptorConfig) return setup->length >= total_length(descriptors->config);
  return type == kDescriptorString && index != 0 && index < descriptors->string_count;
}

static struct Usb3Answer two_bytes(uint8_t* scratch, uint8_t low, uint16_t asked) {
  scratch[0] = low;
  scratch[1] = 0;
  return data(scratch, 2, asked);
}

static struct Usb3Answer device_status(const struct Usb3Setup* setup, const struct Usb3DeviceStatus* status,
                                       uint8_t* scratch) {
  const uint8_t recipient = setup->request_type & kRecipientMask;
  if ((setup->request_type & kDirectionIn) == 0 || recipient > kRecipientEndpoint) return stall();
  if (recipient != kRecipientDevice) return two_bytes(scratch, 0, setup->length);
  const uint8_t bits = (uint8_t)((status->u1_enabled ? kStatusU1Enabled : 0u) | (status->u2_enabled ? kStatusU2Enabled : 0u));
  return two_bytes(scratch, bits, setup->length);
}

static struct Usb3Answer feature(const struct Usb3Setup* setup, struct Usb3DeviceStatus* status) {
  const uint8_t recipient = setup->request_type & kRecipientMask;
  const int set = setup->request == kSetFeature;
  if ((setup->request_type & kDirectionIn) != 0) return stall();
  if (recipient == kRecipientEndpoint && setup->value == kFeatureEndpointHalt) {
    return set ? no_data(USB3_ACTION_NONE, 0) : no_data(USB3_ACTION_CLEAR_HALT, (uint8_t)setup->index);
  }
  if (recipient == kRecipientInterface && setup->value == kFeatureFunctionSuspend) return no_data(USB3_ACTION_NONE, 0);
  if (recipient != kRecipientDevice) return stall();
  if (setup->value == kFeatureU1Enable) {
    status->u1_enabled = (uint8_t)set;
    return no_data(USB3_ACTION_NONE, 0);
  }
  if (setup->value == kFeatureU2Enable) {
    status->u2_enabled = (uint8_t)set;
    return no_data(USB3_ACTION_NONE, 0);
  }
  return stall();
}

static struct Usb3Answer configuration(const struct Usb3Setup* setup, struct Usb3DeviceStatus* status) {
  if (setup->value == 0) {
    status->configuration = 0;
    return no_data(USB3_ACTION_UNCONFIGURE, 0);
  }
  if (setup->value != kConfigurationValue) return stall();
  status->configuration = kConfigurationValue;
  return no_data(USB3_ACTION_CONFIGURE, kConfigurationValue);
}

struct Usb3Answer usb3_standard_answer(const struct Usb3Setup* setup, const struct Usb3Descriptors* descriptors,
                                       struct Usb3DeviceStatus* status, uint8_t scratch[2]) {
  switch (setup->request) {
    case kGetDescriptor:
      return descriptor(setup, descriptors);
    case kSetAddress:
      return no_data(USB3_ACTION_SET_ADDRESS, (uint8_t)setup->value);
    case kGetConfiguration:
      scratch[0] = status->configuration;
      return data(scratch, 1, setup->length);
    case kSetConfiguration:
      return configuration(setup, status);
    case kGetStatus:
      return device_status(setup, status, scratch);
    case kClearFeature:
    case kSetFeature:
      return feature(setup, status);
    case kSetInterface:
      return setup->value == 0 ? no_data(USB3_ACTION_NONE, 0) : stall();
    case kGetInterface:
      scratch[0] = 0;
      return data(scratch, 1, setup->length);
    case kSetSel:
      return (struct Usb3Answer){USB3_ANSWER_RECEIVE, 0, kSelBytes, USB3_ACTION_NONE, 0};
    case kSetIsochDelay:
      return no_data(USB3_ACTION_NONE, 0);
    default:
      return stall();
  }
}

struct Usb3Answer usb3_vendor_answer(const struct Usb3Setup* setup, Usb3VendorCommandHandler command,
                                     Usb3VendorHandler read, uint8_t* reply, uint16_t reply_capacity) {
  if (setup->request_type == kVendorDeviceOut && setup->length == 0) {
    return command(setup->request, setup->value, setup->index) ? no_data(USB3_ACTION_NONE, 0) : stall();
  }
  if (setup->request_type != kVendorDeviceIn) return stall();
  const uint16_t asked = setup->length < reply_capacity ? setup->length : reply_capacity;
  const uint16_t length = read(setup->request, setup->value, setup->index, asked, reply);
  if (length == 0) return stall();
  return (struct Usb3Answer){USB3_ANSWER_DATA, reply, length, USB3_ACTION_NONE, 0};
}
