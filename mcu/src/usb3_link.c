/*
 * SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2021 Nanjing Qinheng Microelectronics Co., Ltd.
 * Copyright (c) 2022 Benjamin VERNOUX
 * Copyright (c) 2023 Quarkslab
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 * http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 *
 * Changed from wch-ch56x-lib usb/usb30.c: link bring-up, link interrupt and bus reset rewritten as plain
 * functions without the library's device state.
 */

#include "usb3_link.h"

#include "delay.h"
#include "usb3_registers.h"

enum : uint32_t {
  kStartLinkCfg = 0x140u,
  kStartLinkCtrl = 0x12u,
  kStartPolls = 0x4C4B41u,
  kRunLinkCtrl = 2u,
  kLinkCfgSuperSpeed = 2u,
  kEndpoints = 8u,
  kPowerU0 = 0u,
  kPowerU1 = 1u,
  kPowerU2 = 2u,
  kPowerU3 = 3u,
  kRestartPauseMs = 10u,
  kBusResetPauseMs = 20u,
  kNoLinkPauseUs = 2000u,
  kWarmResetPauseUs = 2u,
};

static uint8_t send_port_capability;
static Usb3EndpointsInit init_endpoints;

static void switch_power(uint32_t mode) {
  while ((USBSS_LINK_STATUS & USB3_STATUS_LINK_BUSY) != 0) {
  }
  USBSS_LINK_CTRL &= ~USB3_POWER_MODE_MASK;
  USBSS_LINK_CTRL |= mode;
}

void usb3_link_set_address(uint8_t address) {
  USBSS_USB_CONTROL &= USB3_CONTROL_ADDRESS_KEEP;
  USBSS_USB_CONTROL |= (uint32_t)address << USB3_CONTROL_ADDRESS_SHIFT;
}

void usb3_link_start(Usb3EndpointsInit endpoints_init) {
  init_endpoints = endpoints_init;
  USB3_PFIC_ENABLE0 = 1u << USB3_IRQ_DEVICE;
  USB3_PFIC_ENABLE0 = 1u << USB3_IRQ_LINK;
  USBSS_LINK_CFG = kStartLinkCfg;
  USBSS_LINK_CTRL = kStartLinkCtrl;
  for (uint32_t polls = kStartPolls; (USBSS_LINK_STATUS & USB3_STATUS_LINK_BUSY) != 0;) {
    if (--polls == 0) {
      for (;;) {
      }
    }
  }
  for (uint32_t endpoint = 0; endpoint < kEndpoints; ++endpoint) {
    USBSS_UEP_TX_CTRL(endpoint) = 0;
    USBSS_UEP_RX_CTRL(endpoint) = 0;
  }
  USBSS_USB_STATUS = USB3_DEVICE_STATUS_CLEAR;
  USBSS_USB_CONTROL = USB3_CONTROL_DEVICE;
  USBSS_UEP_CFG = 0;
  USBSS_LINK_CFG |= kLinkCfgSuperSpeed;
  USBSS_LINK_INT_CTRL = USB3_LINK_INTERRUPTS;
  USBSS_LINK_CTRL = kRunLinkCtrl;
  init_endpoints();
}

void usb3_link_stop(void) {
  USB3_PFIC_DISABLE0 = 1u << USB3_IRQ_DEVICE;
  USB3_PFIC_DISABLE0 = 1u << USB3_IRQ_LINK;
  switch_power(kPowerU2);
  USBSS_LINK_CFG = USB3_LINK_PIPE_RESET | USB3_LINK_LFPS_RX_PD;
  USBSS_LINK_CTRL = USB3_CTRL_GO_DISABLED | kPowerU3;
  USBSS_LINK_INT_CTRL = 0;
  USBSS_USB_CONTROL = USB3_CONTROL_FORCE_RESET | USB3_CONTROL_CLEAR_ALL;
}

static void restart(uint32_t pause_ms) {
  usb3_link_stop();
  delay_ms(pause_ms);
  usb3_link_start(init_endpoints);
}

static void hot_reset(void) {
  USBSS_USB_CONTROL |= USB3_CONTROL_HOT_RESET_MARK;
  USBSS_LINK_INT_FLAG = USB3_FLAG_HOT_RESET;
  USBSS_UEP0_TX_CTRL = 0;
  USBSS_UEP1_TX_CTRL |= 0;
  USBSS_UEP2_TX_CTRL |= 0;
  USBSS_UEP2_RX_CTRL |= 0;
  usb3_link_set_address(0);
  USBSS_LINK_CTRL &= ~USB3_CTRL_TX_HOT_RESET;
}

uint32_t usb3_link_service(void) {
  uint32_t events = 0;
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_UX_EXIT) != 0) {
    USBSS_LINK_CFG = USB3_LINK_CFG_EQ_EN | USB3_LINK_DEEMPH_CFG | USB3_LINK_TERM_EN;
    switch_power(kPowerU0);
    USBSS_LINK_INT_FLAG = USB3_FLAG_UX_EXIT;
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_LINK_READY) != 0) {
    USBSS_LINK_INT_FLAG = USB3_FLAG_LINK_READY;
    if (send_port_capability) {
      USBSS_LMP_TX_DATA0 = USB3_LMP_PORT_CAPABILITY;
      USBSS_LMP_TX_DATA1 = USB3_LMP_UPSTREAM_BUFFERS;
      USBSS_LMP_TX_DATA2 = 0;
      send_port_capability = 0;
      events |= USB3_LINK_EVENT_READY;
    }
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_INACTIVE) != 0) {
    USBSS_LINK_INT_FLAG = USB3_FLAG_INACTIVE;
    switch_power(kPowerU2);
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_DISABLED) != 0) {
    USBSS_LINK_INT_FLAG = USB3_FLAG_DISABLED;
    restart(kRestartPauseMs);
    return events | USB3_LINK_EVENT_DETACHED;
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_RX_DETECT) != 0) {
    USBSS_LINK_INT_FLAG = USB3_FLAG_RX_DETECT;
    switch_power(kPowerU2);
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_TERM_PRESENT) != 0) {
    USBSS_LINK_INT_FLAG = USB3_FLAG_TERM_PRESENT;
    if ((USBSS_LINK_STATUS & USB3_STATUS_LINK_PRESENT) != 0) {
      switch_power(kPowerU2);
      USBSS_LINK_CTRL |= USB3_CTRL_POLLING_EN;
    } else {
      USBSS_LINK_INT_CTRL = 0;
      delay_us(kNoLinkPauseUs);
      restart(kBusResetPauseMs);
      events |= USB3_LINK_EVENT_NO_TERMINATION;
    }
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_TXEQ) != 0) {
    send_port_capability = 1;
    USBSS_LINK_INT_FLAG = USB3_FLAG_TXEQ;
    switch_power(kPowerU0);
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_WARM_RESET) != 0) {
    USBSS_LINK_INT_FLAG = USB3_FLAG_WARM_RESET;
    switch_power(kPowerU2);
    restart(kBusResetPauseMs);
    usb3_link_set_address(0);
    USBSS_LINK_CTRL |= USB3_CTRL_TX_WARM_RESET;
    while ((USBSS_LINK_STATUS & USB3_STATUS_RX_WARM_RESET) != 0) {
    }
    USBSS_LINK_CTRL &= ~USB3_CTRL_TX_WARM_RESET;
    delay_us(kWarmResetPauseUs);
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_HOT_RESET) != 0) {
    hot_reset();
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_GO_U1) != 0) {
    switch_power(kPowerU1);
    USBSS_LINK_INT_FLAG = USB3_FLAG_GO_U1;
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_GO_U2) != 0) {
    switch_power(kPowerU2);
    USBSS_LINK_INT_FLAG = USB3_FLAG_GO_U2;
  }
  if ((USBSS_LINK_INT_FLAG & USB3_FLAG_GO_U3) != 0) {
    switch_power(kPowerU2);
    USBSS_LINK_INT_FLAG = USB3_FLAG_GO_U3;
  }
  return events;
}
