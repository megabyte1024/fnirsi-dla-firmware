/*
 * SPDX-License-Identifier: MIT
 */

#include "data_path.h"


#define SEQUENCE_SHIFT 21u
#define SEQUENCE_MASK 0x1Fu

enum { kEndMarkerNone = 0, kEndMarkerDue = 1, kEndMarkerSent = 2 };

static uint32_t wrap(uint32_t offset) { return offset % DATA_RING_BYTES; }

static void set_fault(struct DataPath* path, uint8_t fault) {
  if (path->stopped || path->fault != DATA_FAULT_NONE) return;
  path->fault = fault;
  path->fault_at = path->received;
  path->paused = 1;
}

void data_path_start(struct DataPath* path, uint32_t* rx0, uint32_t* rx1) {
  path->window = 0;
  path->block = 0;
  path->paused = 0;
  path->in_flight = 0;
  path->fault = DATA_FAULT_NONE;
  path->stopped = 0;
  path->restarts = 0;
  path->pending = 0;
  path->send = 0;
  path->transfer_bytes = 0;
  path->transfer_packets = 0;
  path->received = 0;
  path->taken = 0;
  path->fault_at = 0;
  path->end_marker = kEndMarkerNone;
  path->idle_marker_done = 0;
  path->held = 0;
  path->numbered = 0;
  path->skip = 0;
  path->next_block = 0;
  path->kept_blocks = 0;
  path->oldest_held = 0;
  *rx0 = 0;
  *rx1 = DATA_BLOCK_BYTES;
}

int data_path_block(struct DataPath* path, int status_ok, struct DataRx* rx) {
  const uint32_t landing = wrap(path->window + path->block * DATA_BLOCK_BYTES);
  if (path->stopped || path->fault != DATA_FAULT_NONE) return 0;
  if (!status_ok) {
    if (path->received == 0 && path->restarts < DATA_START_RESTARTS) {
      ++path->restarts;
      rx->offset0 = path->window;
      rx->offset1 = path->window + DATA_BLOCK_BYTES;
      return DATA_RX_RESTART;
    }
    set_fault(path, DATA_FAULT_RECEIVE);
    return 0;
  }
  if (wrap(landing + DATA_RING_BYTES - path->send) < path->pending) {
    set_fault(path, DATA_FAULT_OVERWRITE);
    return 0;
  }
  path->received += DATA_BLOCK_BYTES;
  if (path->block == 0) {
    path->block = 1;
    path->paused = (uint8_t)(path->pending > DATA_RESUME_PENDING_BYTES - DATA_WINDOW_BYTES);
    return 0;
  }
  path->block = 0;
  path->pending += DATA_WINDOW_BYTES - path->skip;
  path->skip = 0;
  path->window = wrap(path->window + DATA_WINDOW_BYTES);
  rx->offset0 = path->window;
  rx->offset1 = path->window + DATA_BLOCK_BYTES;
  return 1;
}

void data_path_fault(struct DataPath* path, uint8_t fault) { set_fault(path, fault); }

int data_path_resume(struct DataPath* path) {
  if (path->stopped || path->fault != DATA_FAULT_NONE || !path->paused || path->block != 0) return 0;
  if (path->pending > DATA_RESUME_PENDING_BYTES) return 0;
  path->paused = 0;
  return 1;
}

int data_path_next(struct DataPath* path, struct DataTransfer* transfer) {
  uint32_t bytes = path->pending;
  if (path->stopped || path->fault != DATA_FAULT_NONE || path->held || path->in_flight || bytes == 0) return 0;
  if (path->end_marker == kEndMarkerSent) return 0;
  if (bytes > DATA_TRANSFER_PACKETS * DATA_PACKET_BYTES) bytes = DATA_TRANSFER_PACKETS * DATA_PACKET_BYTES;
  if (bytes > DATA_RING_BYTES - path->send) bytes = DATA_RING_BYTES - path->send;
  transfer->offset = path->send;
  transfer->packets = (uint8_t)((bytes + DATA_PACKET_BYTES - 1u) / DATA_PACKET_BYTES);
  transfer->last_bytes = (uint16_t)(bytes - (transfer->packets - 1u) * DATA_PACKET_BYTES);
  path->transfer_bytes = bytes;
  path->transfer_packets = transfer->packets;
  path->in_flight = 1;
  path->idle_marker_done = 0;
  return 1;
}

int data_path_after(const struct DataPath* path, struct DataTransfer* transfer) {
  const uint32_t full = DATA_TRANSFER_PACKETS * DATA_PACKET_BYTES;
  uint32_t offset;
  if (path->stopped || path->fault != DATA_FAULT_NONE || !path->in_flight) return 0;
  if (path->pending < path->transfer_bytes + full) return 0;
  offset = wrap(path->send + path->transfer_bytes);
  if (offset + full > DATA_RING_BYTES) return 0;
  transfer->offset = offset;
  transfer->packets = DATA_TRANSFER_PACKETS;
  transfer->last_bytes = DATA_PACKET_BYTES;
  return 1;
}

void data_path_taken(struct DataPath* path, uint8_t packets_left) {
  uint32_t bytes;
  if (!path->in_flight || packets_left > path->transfer_packets) {
    path->in_flight = 0;
    set_fault(path, DATA_FAULT_PACKETS);
    return;
  }
  bytes = (uint32_t)(path->transfer_packets - packets_left) * DATA_PACKET_BYTES;
  if (bytes > path->transfer_bytes) bytes = path->transfer_bytes;
  path->send = wrap(path->send + bytes);
  path->pending -= bytes;
  path->taken += bytes;
  path->in_flight = 0;
}

int data_path_may_grant(uint64_t granted, uint64_t received, uint64_t taken) {
  return granted < received / DATA_BLOCK_BYTES + DATA_BLOCKS_IN_FLIGHT &&
         (granted + 1u) * DATA_BLOCK_BYTES + DATA_RECEIVE_TRAILER_BYTES - taken <= DATA_RING_BYTES;
}

uint8_t data_packets_left(uint8_t offered, uint32_t tx_control_at_offer, uint32_t tx_control_now) {
  const uint32_t sent = ((tx_control_now >> SEQUENCE_SHIFT) - (tx_control_at_offer >> SEQUENCE_SHIFT)) & SEQUENCE_MASK;
  return sent >= offered ? 0u : (uint8_t)(offered - sent);
}

int data_block_marks_overflow(uint32_t user_field) { return (user_field & DATA_OVERFLOW_MARK) != 0; }

uint8_t data_block_fault(uint32_t user_field) {
  if ((user_field & DATA_MEMORY_CHECK_MARK) != 0) return DATA_FAULT_MEMORY_CHECK;
  if (data_block_marks_overflow(user_field)) return DATA_FAULT_FPGA_OVERFLOW;
  return DATA_FAULT_NONE;
}

void data_path_stop(struct DataPath* path) {
  path->stopped = 1;
  path->paused = 0;
  if (path->end_marker == kEndMarkerNone) path->end_marker = kEndMarkerDue;
}

int data_path_end_marker_now(struct DataPath* path) {
  if (!path->stopped || path->in_flight || path->end_marker != kEndMarkerDue) return 0;
  path->end_marker = kEndMarkerSent;
  return 1;
}

int data_path_end_marker_in_flight(const struct DataPath* path) { return path->end_marker == kEndMarkerSent; }

int data_path_idle_marker_now(struct DataPath* path) {
  if (path->stopped || path->fault != DATA_FAULT_NONE || path->held || path->in_flight || path->pending != 0) {
    return 0;
  }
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
  path->in_flight = 0;
  if (path->end_marker == kEndMarkerSent) path->end_marker = path->stopped ? kEndMarkerDue : kEndMarkerNone;
}

uint32_t data_path_landing(const struct DataPath* path) { return wrap(path->window + path->block * DATA_BLOCK_BYTES); }

void data_path_drop(struct DataPath* path) {
  path->send = data_path_landing(path);
  path->skip = path->block * DATA_BLOCK_BYTES;
  path->pending = 0;
  path->taken = path->received;
  path->in_flight = 0;
  path->paused = 0;
  path->end_marker = kEndMarkerNone;
  path->idle_marker_done = 1;
}

void data_path_let_go(struct DataPath* path) { path->held = 0; }

void data_path_number(struct DataPath* path, uint32_t number) {
  if (path->stopped || path->fault != DATA_FAULT_NONE) return;
  if (path->numbered && number != path->next_block) {
    set_fault(path, DATA_FAULT_BLOCK_NUMBER);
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

