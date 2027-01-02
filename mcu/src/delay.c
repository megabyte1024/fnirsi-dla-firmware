/*
 * SPDX-License-Identifier: MIT
 */

#include "delay.h"

#include <stddef.h>

#include "ch569_regs.h"
#include "system.h"
#include "ticks.h"

enum : uint32_t {
  kSysTickTicksPerMicrosecond = 120 / 8,
  kSysTickTicksPerMillisecond = kSysTickTicksPerMicrosecond * 1000,
  kSysTickEnableAndClear = 0x101,
  kSysTickCompareNever = 0xFFFFFFFFu,
};

static uint32_t last_ticks;
static uint32_t pending_ticks;
static volatile uint32_t now_ms;

void clock_init(void) {
  R32_STK_CTLR = 0;
  R32_STK_CMPLR = kSysTickCompareNever;
  R32_STK_CMPHR = kSysTickCompareNever;
  R32_STK_CTLR = kSysTickEnableAndClear;
  last_ticks = R32_STK_CNTL;
  pending_ticks = 0;
  now_ms = 0;
}

uint32_t clock_advance(void) {
  const uint32_t ticks = R32_STK_CNTL;
  pending_ticks += systick_elapsed(last_ticks, ticks);
  last_ticks = ticks;
  const uint32_t advanced_ms = now_ms + pending_ticks / kSysTickTicksPerMillisecond;
  now_ms = advanced_ms;
  pending_ticks %= kSysTickTicksPerMillisecond;
  return advanced_ms;
}

uint32_t clock_ms(void) { return now_ms; }

uint32_t clock_now_ticks(void) { return R32_STK_CNTL; }

void delay_us(uint32_t microseconds) {
  const uint32_t start = R32_STK_CNTL;
  const uint32_t ticks = microseconds * kSysTickTicksPerMicrosecond;
  while (systick_elapsed(start, R32_STK_CNTL) < ticks) {
  }
}

void delay_ms(uint32_t milliseconds) {
  while (milliseconds-- > 0) delay_us(1000);
}

void wait_feeding_watchdog(uint32_t milliseconds, int (*done)(void)) {
  const uint32_t began_ms = clock_advance();
  while (clock_advance() - began_ms < milliseconds && (done == NULL || !done())) watchdog_feed();
}
