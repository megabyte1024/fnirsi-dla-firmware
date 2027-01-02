/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_DATA_PATH_H
#define FNIRSI_DLA_DATA_PATH_H

#include <stdint.h>

#define DATA_RING_BLOCKS 12u
#define DATA_BLOCK_BYTES 4096u
#define DATA_PACKET_BYTES 1024u
#define DATA_BLOCK_PACKETS (DATA_BLOCK_BYTES / DATA_PACKET_BYTES)
#define DATA_TRANSFER_PACKETS DATA_BLOCK_PACKETS
#define DATA_RING_PACKETS (DATA_RING_BLOCKS * DATA_BLOCK_PACKETS)
#define DATA_RING_BYTES (DATA_RING_BLOCKS * DATA_BLOCK_BYTES)
#define DATA_IDLE_MARKER_MS 2u
#define DATA_RESUME_WAIT_MS 500u
#define DATA_ABANDONED_MS 10000u
#define DATA_FPGA_QUIET_MS 500u
#define DATA_BLOCKS_IN_FLIGHT 2u
#define DATA_BLOCKS_GRANTED_AT_START 1u
#define DATA_RECEIVE_TRAILER_BYTES 16u
#define DATA_BLOCK_NUMBER_AT 4068u
#define DATA_RING_STORAGE_BYTES (DATA_RING_BYTES + DATA_RECEIVE_TRAILER_BYTES)

#define DATA_FAULT_NONE 0u
#define DATA_FAULT_RECEIVE 1u
#define DATA_FAULT_FIFO_OVERFLOW 2u
#define DATA_FAULT_LOST_BLOCK 3u
#define DATA_FAULT_OVERWRITE 4u
#define DATA_FAULT_PACKETS 5u
#define DATA_FAULT_FPGA_OVERFLOW 7u
#define DATA_FAULT_MEMORY_CHECK 8u
#define DATA_FAULT_PACKED_UNSUPPORTED 9u
#define DATA_FAULT_RATE_UNSUPPORTED 10u
#define DATA_FAULT_BLOCK_NUMBER 11u
#define DATA_FAULT_SETTING_LOST 12u
#define DATA_FAULT_WRONG_DESIGN 13u
#define DATA_FAULT_ACKNOWLEDGE_LOST 14u
#define DATA_FAULT_FPGA_SILENT 15u
#define DATA_OVERFLOW_MARK (1u << 25)
#define DATA_MEMORY_CHECK_MARK (1u << 24)

#define DATA_REFUSED_NONE 0u
#define DATA_REFUSED_NOT_HELD 1u
#define DATA_REFUSED_NOT_SENT 2u
#define DATA_REFUSED_NOT_RUNNING 3u
#define DATA_REFUSED_BUSY 4u
#define DATA_REFUSED_NO_BLOCKS 5u
#define DATA_REFUSED_LINK 6u
#define DATA_REFUSED_BY_FPGA 7u

struct DataPath {
  uint32_t blocks_received;
  uint32_t blocks_received_wraps;
  uint32_t blocks_granted;
  uint32_t packets_taken;
  uint32_t landing_slot;
  uint8_t packets_in_flight;
  uint8_t fault;
  uint8_t stopped;
  uint8_t end_marker;
  uint8_t idle_marker_done;
  uint8_t held;
  uint8_t numbered;
  uint32_t next_block;
  uint32_t kept_blocks;
  uint32_t oldest_held;
};

struct DataBlocks {
  uint8_t refused;
  uint32_t block;
  uint32_t oldest_held;
  uint32_t sent;
};

struct DataTransfer {
  uint32_t offset;
  uint8_t packets;
};

void data_path_start(struct DataPath* path);
int data_path_block(struct DataPath* path);
uint32_t data_path_slot(const struct DataPath* path, uint32_t blocks_ahead);
uint64_t data_path_received_bytes(const struct DataPath* path);
uint64_t data_path_fault_at(const struct DataPath* path);
void data_path_fault(struct DataPath* path, uint8_t fault);
void data_path_stop(struct DataPath* path);
int data_path_end_marker_now(struct DataPath* path);
int data_path_end_marker_done(struct DataPath* path);
int data_path_end_marker_in_flight(const struct DataPath* path);
int data_path_idle_marker_now(struct DataPath* path);
int data_path_next(struct DataPath* path, struct DataTransfer* transfer);
int data_path_after(const struct DataPath* path, uint32_t* offset);
void data_path_taken(struct DataPath* path, uint8_t packets_left);
int data_path_may_grant(const struct DataPath* path);
uint8_t data_block_fault(uint32_t user_field);
void data_path_hold(struct DataPath* path);
void data_path_drop(struct DataPath* path);
void data_path_let_go(struct DataPath* path);
void data_path_number(struct DataPath* path, uint32_t number);
uint8_t data_path_rewind_check(const struct DataPath* path, uint32_t block);
void data_path_rewind(struct DataPath* path, uint32_t block);
uint8_t data_packets_left(uint8_t offered, uint32_t tx_control_at_offer, uint32_t tx_control_now);

#endif
