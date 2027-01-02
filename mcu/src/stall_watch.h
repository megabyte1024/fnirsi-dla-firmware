/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_STALL_WATCH_H
#define FNIRSI_DLA_STALL_WATCH_H

#include <stdint.h>

#define STALL_WATCH_TICKS 7500u
#define GIVE_WAY_TICKS 300000u

struct StallWatch {
  uint32_t transfers;
  uint32_t since_ticks;
  int armed;
};

int stall_watch_due(struct StallWatch* watch, uint32_t limit_ticks, int armed, uint32_t transfers,
                    uint32_t now_ticks);

#endif
