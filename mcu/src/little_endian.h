/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_LITTLE_ENDIAN_H
#define FNIRSI_DLA_LITTLE_ENDIAN_H

#include <stdint.h>

static inline uint16_t little_endian16(const uint8_t* bytes) { return (uint16_t)(bytes[0] | (bytes[1] << 8)); }

static inline uint32_t little_endian32(const uint8_t* bytes) {
  return (uint32_t)little_endian16(bytes) | ((uint32_t)little_endian16(bytes + 2) << 16);
}

static inline void put_little_endian32(uint8_t* bytes, uint32_t value) {
  bytes[0] = (uint8_t)value;
  bytes[1] = (uint8_t)(value >> 8);
  bytes[2] = (uint8_t)(value >> 16);
  bytes[3] = (uint8_t)(value >> 24);
}

#endif
