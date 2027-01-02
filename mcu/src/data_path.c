/*
 * SPDX-License-Identifier: MIT
 */

#include "data_path.h"

#define SEQUENCE_SHIFT 21u
#define SEQUENCE_MASK 0x1Fu
#define PACKETS_HIT_BY_TRAILER 1u
#define MOST_PACKETS_WAITING (DATA_RING_PACKETS - PACKETS_HIT_BY_TRAILER)

_Static_assert(DATA_RECEIVE_TRAILER_BYTES > 0u &&
                   DATA_RECEIVE_TRAILER_BYTES <= PACKETS_HIT_BY_TRAILER * DATA_PACKET_BYTES,
               "HSPI writes its trailer behind a block, onto the oldest packet of a full ring");
_Static_assert(DATA_RING_BLOCKS % 2u == 0u, "a slot always belongs to the same one of the two HSPI receive buffers");

enum { kEndMarkerNone = 0, kEndMarkerDue = 1, kEndMarkerSent = 2 };

static int working(const struct DataPath* path) { return !path->stopped && path->fault == DATA_FAULT_NONE; }

static uint32_t packets_waiting(const struct DataPath* path) {
  return path->blocks_received * DATA_BLOCK_PACKETS - path->packets_taken;
}

static uint32_t offset_of_waiting(const struct DataPath* path, uint32_t waiting) {
  const uint32_t landing = path->landing_slot * DATA_BLOCK_PACKETS;
  return (landing >= waiting ? landing - waiting : landing + DATA_RING_PACKETS - waiting) * DATA_PACKET_BYTES;
}

static int ring_holds(const struct DataPath* path, uint32_t blocks) {
  return blocks * DATA_BLOCK_PACKETS - path->packets_taken <= MOST_PACKETS_WAITING;
}

void data_path_start(struct DataPath* path) {
  *path = (struct DataPath){.blocks_granted = DATA_BLOCKS_GRANTED_AT_START};
}

uint32_t data_path_slot(const struct DataPath* path, uint32_t blocks_ahead) {
  return (path->landing_slot + blocks_ahead) % DATA_RING_BLOCKS * DATA_BLOCK_BYTES;
}

uint64_t data_path_received_bytes(const struct DataPath* path) {
  return ((uint64_t)path->blocks_received_wraps << 32 | path->blocks_received) * DATA_BLOCK_BYTES;
}

uint64_t data_path_fault_at(const struct DataPath* path) {
  return path->fault == DATA_FAULT_NONE ? 0 : data_path_received_bytes(path);
}

void data_path_fault(struct DataPath* path, uint8_t fault) {
  if (working(path)) path->fault = fault;
}

int data_path_block(struct DataPath* path) {
  if (!working(path)) return 0;
  if (!ring_holds(path, path->blocks_received + 1u)) {
    path->fault = DATA_FAULT_OVERWRITE;
    return 0;
  }
  if (++path->blocks_received == 0) ++path->blocks_received_wraps;
  path->landing_slot = (path->landing_slot + 1u) % DATA_RING_BLOCKS;
  return 1;
}

int data_path_next(struct DataPath* path, struct DataTransfer* transfer) {
  const uint32_t waiting = packets_waiting(path);
  if (!working(path) || path->held || path->packets_in_flight != 0 || waiting == 0) return 0;
  if (path->end_marker == kEndMarkerSent) return 0;
  transfer->offset = offset_of_waiting(path, waiting);
  transfer->packets = (uint8_t)(DATA_BLOCK_PACKETS - path->packets_taken % DATA_BLOCK_PACKETS);
  path->packets_in_flight = transfer->packets;
  path->idle_marker_done = 0;
  return 1;
}

int data_path_after(const struct DataPath* path, uint32_t* offset) {
  const uint32_t waiting = packets_waiting(path) - path->packets_in_flight;
  if (!working(path) || path->packets_in_flight == 0 || waiting == 0) return 0;
  *offset = offset_of_waiting(path, waiting);
  return 1;
}

void data_path_taken(struct DataPath* path, uint8_t packets_left) {
  const uint8_t offered = path->packets_in_flight;
  path->packets_in_flight = 0;
  if (offered == 0 || packets_left > offered) {
    data_path_fault(path, DATA_FAULT_PACKETS);
    return;
  }
  path->packets_taken += (uint32_t)offered - packets_left;
}

int data_path_may_grant(const struct DataPath* path) {
  return (int32_t)(path->blocks_granted - path->blocks_received) < (int32_t)DATA_BLOCKS_IN_FLIGHT &&
         ring_holds(path, path->blocks_granted + 1u);
}

uint8_t data_packets_left(uint8_t offered, uint32_t tx_control_at_offer, uint32_t tx_control_now) {
  const uint32_t sent = ((tx_control_now >> SEQUENCE_SHIFT) - (tx_control_at_offer >> SEQUENCE_SHIFT)) & SEQUENCE_MASK;
  return sent >= offered ? 0u : (uint8_t)(offered - sent);
}

uint8_t data_block_fault(uint32_t user_field) {
  if ((user_field & DATA_MEMORY_CHECK_MARK) != 0) return DATA_FAULT_MEMORY_CHECK;
  if ((user_field & DATA_OVERFLOW_MARK) != 0) return DATA_FAULT_FPGA_OVERFLOW;
  return DATA_FAULT_NONE;
}

void data_path_stop(struct DataPath* path) {
  path->stopped = 1;
  if (path->end_marker == kEndMarkerNone) path->end_marker = kEndMarkerDue;
}

int data_path_end_marker_now(struct DataPath* path) {
  if (!path->stopped || path->packets_in_flight != 0 || path->end_marker != kEndMarkerDue) return 0;
  path->end_marker = kEndMarkerSent;
  return 1;
}

int data_path_end_marker_in_flight(const struct DataPath* path) { return path->end_marker == kEndMarkerSent; }

int data_path_idle_marker_now(struct DataPath* path) {
  if (!working(path) || path->held || packets_waiting(path) != 0) return 0;
  if (path->end_marker != kEndMarkerNone || path->idle_marker_done) return 0;
  path->end_marker = kEndMarkerSent;
  path->idle_marker_done = 1;
  return 1;
}

int data_path_end_marker_done(struct DataPath* path) {
  if (path->end_marker != kEndMarkerSent) return 0;
  path->end_marker = kEndMarkerNone;
  return 1;
}

void data_path_hold(struct DataPath* path) {
  path->held = 1;
  path->packets_in_flight = 0;
  if (path->end_marker == kEndMarkerSent) path->end_marker = path->stopped ? kEndMarkerDue : kEndMarkerNone;
}

void data_path_drop(struct DataPath* path) {
  path->packets_taken = path->blocks_received * DATA_BLOCK_PACKETS;
  path->packets_in_flight = 0;
  path->end_marker = kEndMarkerNone;
  path->idle_marker_done = 1;
}

void data_path_let_go(struct DataPath* path) { path->held = 0; }

void data_path_number(struct DataPath* path, uint32_t number) {
  if (!working(path)) return;
  if (path->numbered && number != path->next_block) {
    path->fault = DATA_FAULT_BLOCK_NUMBER;
    return;
  }
  path->numbered = 1;
  path->next_block = number + 1u;
  if ((uint32_t)(path->next_block - path->oldest_held) > path->kept_blocks) {
    path->oldest_held = path->next_block - path->kept_blocks;
  }
}

uint8_t data_path_rewind_check(const struct DataPath* path, uint32_t block) {
  const uint32_t past_oldest = block - path->oldest_held;
  if (past_oldest <= (uint32_t)(path->next_block - path->oldest_held)) return DATA_REFUSED_NONE;
  return (int32_t)past_oldest < 0 ? DATA_REFUSED_NOT_HELD : DATA_REFUSED_NOT_SENT;
}

void data_path_rewind(struct DataPath* path, uint32_t block) {
  data_path_drop(path);
  path->numbered = 1;
  path->next_block = block;
}

