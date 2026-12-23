/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_FLASH_STATUS_H
#define FNIRSI_DLA_FLASH_STATUS_H

#include <stdint.h>

#include "flash.h"

static inline int flash_read_status(uint32_t address, uint32_t* words, uint32_t word_count) {
  return flash_read(address, words, word_count) == kFlashOk ? 0 : -1;
}

static inline int flash_erase_status(uint32_t address) { return flash_erase_sector(address) == kFlashOk ? 0 : -1; }

static inline int flash_write_status(uint32_t address, const uint32_t* words, uint32_t word_count) {
  return flash_write(address, words, word_count) == kFlashOk ? 0 : -1;
}

#endif
