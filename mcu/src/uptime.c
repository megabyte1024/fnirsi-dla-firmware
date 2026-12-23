/*
 * SPDX-License-Identifier: MIT
 */

#include "uptime.h"

#include "delay.h"

static volatile uint32_t now_ms;

uint32_t uptime_advance(void) {
  const uint32_t now = clock_now_ms();
  now_ms = now;
  return now;
}

uint32_t uptime_ms(void) { return now_ms; }
