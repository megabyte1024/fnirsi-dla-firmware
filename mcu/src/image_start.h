/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_IMAGE_START_H
#define FNIRSI_DLA_IMAGE_START_H

#include <stdint.h>

static inline int image_begins_with_jump(uint32_t first_word) {
  const uint32_t jal_opcode_and_rd_mask = 0xFFFu;
  const uint32_t jal_to_x0 = 0x06Fu;
  return (first_word & jal_opcode_and_rd_mask) == jal_to_x0;
}

#endif
