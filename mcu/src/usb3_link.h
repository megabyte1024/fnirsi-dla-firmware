/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_USB3_LINK_H
#define FNIRSI_DLA_USB3_LINK_H

#include <stdint.h>

enum : uint32_t {
  USB3_LINK_EVENT_READY = 1u << 0,
  USB3_LINK_EVENT_DETACHED = 1u << 1,
  USB3_LINK_EVENT_NO_TERMINATION = 1u << 2,
};

typedef void (*Usb3EndpointsInit)(void);

void usb3_link_start(Usb3EndpointsInit endpoints_init);
void usb3_link_stop(void);
uint32_t usb3_link_service(void);
void usb3_link_set_address(uint8_t address);

#endif
