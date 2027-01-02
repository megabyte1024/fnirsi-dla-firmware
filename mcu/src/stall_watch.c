/*
 * SPDX-License-Identifier: MIT
 */

#include "stall_watch.h"

#include "ticks.h"

int stall_watch_due(struct StallWatch* watch, uint32_t limit_ticks, int armed, uint32_t transfers,
                    uint32_t now_ticks) {
  const int new_wait = !armed || !watch->armed || transfers != watch->transfers;
  watch->armed = armed;
  if (new_wait) {
    watch->transfers = transfers;
    watch->since_ticks = now_ticks;
    return 0;
  }
  if (systick_elapsed(watch->since_ticks, now_ticks) < limit_ticks) return 0;
  watch->since_ticks = now_ticks;
  return 1;
}
