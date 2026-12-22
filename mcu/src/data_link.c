/*
 * SPDX-License-Identifier: MIT
 */

#include "data_link.h"

#include <stdalign.h>
#include <stdint.h>
#include <string.h>

#include "ch569_regs.h"
#include "app_protocol.h"
#include "data_path.h"
#include "delay.h"
#include "fpga_link.h"
#include "interrupts.h"
#include "usb3.h"
#include "blackbox.h"

#define FLAG_TRANSMIT_DONE 0x01u
#define FLAG_RECEIVE_DONE 0x02u
#define FLAG_FIFO_OVERFLOW 0x04u
#define STATUS_ERRORS 0x06u
#define STATUS_SEQUENCE_MISMATCH 0x04u
#define RX_SEQUENCE_MASK 0x0Fu
#define RX_TOGGLE 0x10u
#define REG_REWIND_LOW 0xC7u
#define REG_REWIND_HIGH 0xC8u
#define BLACKBOX_REWIND 0x68u
#define BLACKBOX_TWO_BLOCKS 0x69u

enum { kResumeNone = 0, kResumeAsked = 1, kResumeRewound = 2, kResumeAnswered = 3 };

static alignas(16) uint8_t ring[DATA_RING_STORAGE_BYTES] __attribute__((section(".dmadata")));

static struct DataPath path;
static uint8_t running;
static uint8_t last_sequence;
static uint32_t started_ms;
static uint32_t blocks;
static uint32_t status_errors;
static uint32_t fifo_overflows;
static uint32_t sequence_mismatches;
static uint32_t pauses;
static uint32_t resumes;
static uint8_t first_bad_status;
static uint16_t last_length0;
static uint16_t last_length1;
static uint8_t pb22;
static uint32_t transfers;
static uint32_t partial_takes;
static uint64_t blocks_granted;
static uint8_t fast_ready;
static uint32_t fast_address;
static uint8_t fault_logged;
static uint32_t last_data_ms;
static uint32_t transfers_seen;
static uint32_t last_take_ticks;
static uint8_t resume_phase;
static uint32_t resume_since_ms;
static struct DataBlocks resume_answer;

uint8_t* data_link_ring(void) { return ring; }

static void set_pb22(uint8_t level) {
  if (level == pb22) return;
  pb22 = level;
  if (level) ++pauses;
  blackbox_log(level ? 0x60u : 0x61u, (uint32_t)path.received);
  blackbox_log(level ? 0x63u : 0x64u, R32_STK_CNTL);
  if (level) {
    blackbox_log(0x62u, (uint32_t)path.pending);
    blackbox_log(0x65u, last_take_ticks);
    blackbox_log(0x66u, (uint32_t)path.taken);
  }
  fpga_link_set_pb22(level);
}

static void reset_receive_sequence(void) {
  if ((R8_HSPI_RX_SC & RX_TOGGLE) != 0) R8_HSPI_RX_SC = RX_TOGGLE;
  R8_HSPI_RX_SC = 0;
}

static uint32_t blocks_outstanding(void) { return (uint32_t)blocks_granted - blocks; }

static void grant_block(void) {
  ++blocks_granted;
  fpga_link_toggle_pb23();
}

static void grant_blocks(void) {
  if (!running || path.stopped || path.fault != DATA_FAULT_NONE || path.held) return;
  while (data_path_may_grant(blocks_granted, path.received, path.taken)) grant_block();
}

static void plan_fast(void) {
  struct DataTransfer after;
  fast_ready = (uint8_t)data_path_after(&path, &after);
  if (fast_ready) fast_address = (uint32_t)(uintptr_t)ring + after.offset;
}

static void offer_next(void) {
  struct DataTransfer transfer;
  if (data_path_next(&path, &transfer)) {
    ++transfers;
    usb3_sample_send(ring + transfer.offset, transfer.packets, transfer.last_bytes);
    plan_fast();
  }
}

static void sample_done(uint8_t packets_left);

static void hold(void) {
  data_path_hold(&path);
  fast_ready = 0;
  usb3_sample_reset(sample_done);
}

static void hold_while_usb_unconfigured(void) {
  if (!usb3_configured() && !path.held) hold();
}

int data_link_fast(uint32_t* address) {
  if (!fast_ready || path.stopped || path.fault != DATA_FAULT_NONE) return 0;
  *address = fast_address;
  return 1;
}

void data_link_fast_taken(void) {
  struct DataTransfer transfer;
  fast_ready = 0;
  last_take_ticks = R32_STK_CNTL;
  data_path_taken(&path, 0);
  if (data_path_next(&path, &transfer)) {
    ++transfers;
    plan_fast();
  }
  if (path.fault != DATA_FAULT_NONE || !running) return;
  hold_while_usb_unconfigured();
  if (data_path_resume(&path)) ++resumes;
  set_pb22(path.paused);
  grant_blocks();
}

static void advance(void) {
  if (path.fault != DATA_FAULT_NONE && !fault_logged) {
    fault_logged = 1;
    blackbox_log(0x50, path.fault);
    blackbox_log(0x51, (uint32_t)path.fault_at);
    blackbox_log(0x52, first_bad_status);
    blackbox_log(0x53, R32_STK_CNTL);
    blackbox_log(0x54, last_take_ticks);
    blackbox_log(0x55, (uint32_t)path.taken);
  }
  hold_while_usb_unconfigured();
  if (data_path_resume(&path)) ++resumes;
  offer_next();
  set_pb22(path.paused);
  grant_blocks();
}

static void send_end_marker_if_due(void) {
  if (data_path_end_marker_now(&path)) usb3_sample_send(ring, 1, 0);
}

static void sample_done(uint8_t packets_left) {
  if (data_path_end_marker_in_flight(&path)) {
    if (packets_left != 0) {
      usb3_sample_send(ring, 1, 0);
    } else {
      data_path_end_marker_done(&path);
      offer_next();
      advance();
    }
    return;
  }
  if (packets_left != 0) ++partial_takes;
  last_take_ticks = R32_STK_CNTL;
  data_path_taken(&path, packets_left);
  offer_next();
  advance();
}

static uint32_t address_of(uint32_t offset) { return (uint32_t)(uintptr_t)ring + offset; }

void data_link_start(uint16_t kept_blocks) {
  blocks_granted = DATA_BLOCKS_GRANTED_AT_START;
  fast_ready = 0;
  uint32_t rx0;
  uint32_t rx1;
  data_path_start(&path, &rx0, &rx1);
  path.kept_blocks = kept_blocks;
  R32_HSPI_RX_ADDR0 = address_of(rx0);
  R32_HSPI_RX_ADDR1 = address_of(rx1);
  reset_receive_sequence();
  R8_HSPI_INT_FLAG = FLAG_RECEIVE_DONE | FLAG_FIFO_OVERFLOW;
  last_sequence = (uint8_t)(R8_HSPI_RX_SC & RX_SEQUENCE_MASK);
  started_ms = clock_now_ms();
  last_data_ms = started_ms;
  transfers_seen = 0;
  blocks = 0;
  status_errors = 0;
  fifo_overflows = 0;
  sequence_mismatches = 0;
  pauses = 0;
  resumes = 0;
  first_bad_status = 0;
  transfers = 0;
  partial_takes = 0;
  fault_logged = 0;
  resume_phase = kResumeNone;
  usb3_sample_reset(sample_done);
  pb22 = 1;
  set_pb22(0);
  running = 1;
  interrupts_enable_hspi();
}

static uint32_t block_number_at(uint32_t landing) {
  uint32_t number;
  memcpy(&number, ring + landing + DATA_BLOCK_NUMBER_AT, sizeof number);
  return number;
}

static int take_block(uint8_t status) {
  struct DataRx rx;
  const int status_ok = (status & STATUS_ERRORS) == 0;
  ++blocks;
  const uint32_t user_field = path.block == 0 ? R32_HSPI_UDF0 : R32_HSPI_UDF1;
  const uint8_t marked_fault = status_ok ? data_block_fault(user_field) : DATA_FAULT_NONE;
  if (marked_fault != DATA_FAULT_NONE) {
    data_path_fault(&path, marked_fault);
    return 0;
  }
  if (status_ok) data_path_number(&path, block_number_at(data_path_landing(&path)));
  const int result = data_path_block(&path, status_ok, &rx);
  if (result == 1) {
    R32_HSPI_RX_ADDR1 = address_of(rx.offset1);
  } else if (result == DATA_RX_RESTART) {
    R32_HSPI_RX_ADDR0 = address_of(rx.offset0);
    R32_HSPI_RX_ADDR1 = address_of(rx.offset1);
    reset_receive_sequence();
    last_sequence = (uint8_t)(R8_HSPI_RX_SC & RX_SEQUENCE_MASK);
    return 0;
  } else if (path.block == 1) {
    R32_HSPI_RX_ADDR0 = address_of((path.window + DATA_WINDOW_BYTES) % DATA_RING_BYTES);
  }
  return path.fault == DATA_FAULT_NONE && !path.stopped;
}

static void receive(void) {
  const uint8_t status = R8_HSPI_RTX_STATUS;
  const uint8_t sequence = (uint8_t)(R8_HSPI_RX_SC & RX_SEQUENCE_MASK);
  R8_HSPI_INT_FLAG = FLAG_RECEIVE_DONE;
  last_length0 = R16_HSPI_RX_LEN0;
  last_length1 = R16_HSPI_RX_LEN1;
  const uint8_t arrived = (uint8_t)((sequence - last_sequence) & RX_SEQUENCE_MASK);
  if (arrived != 1u) ++sequence_mismatches;
  last_sequence = sequence;
  if ((status & STATUS_ERRORS) != 0) {
    ++status_errors;
    if (first_bad_status == 0) first_bad_status = status;
    take_block(status);
    return;
  }
  if (arrived == 0u || arrived > DATA_BLOCKS_IN_FLIGHT) {
    ++blocks;
    data_path_fault(&path, DATA_FAULT_LOST_BLOCK);
    return;
  }
  if (arrived == DATA_BLOCKS_IN_FLIGHT) blackbox_log(BLACKBOX_TWO_BLOCKS, path.next_block);
  uint8_t taken = 0;
  while (taken < arrived && take_block(status)) ++taken;
}

void data_link_interrupt(void) {
  if ((R8_HSPI_INT_FLAG & FLAG_TRANSMIT_DONE) != 0) {
    R8_HSPI_INT_FLAG = FLAG_TRANSMIT_DONE;
    fpga_link_note_transmit_done();
  }
  if (!running) {
    R8_HSPI_INT_FLAG = FLAG_RECEIVE_DONE | FLAG_FIFO_OVERFLOW;
    return;
  }
  if ((R8_HSPI_INT_FLAG & FLAG_FIFO_OVERFLOW) != 0) {
    R8_HSPI_INT_FLAG = FLAG_FIFO_OVERFLOW;
    ++fifo_overflows;
    data_path_fault(&path, DATA_FAULT_FIFO_OVERFLOW);
  }
  if ((R8_HSPI_INT_FLAG & FLAG_RECEIVE_DONE) != 0) receive();
  advance();
}

static void put32(uint8_t* bytes, uint32_t value) {
  bytes[0] = (uint8_t)value;
  bytes[1] = (uint8_t)(value >> 8);
  bytes[2] = (uint8_t)(value >> 16);
  bytes[3] = (uint8_t)(value >> 24);
}

void data_link_status(uint8_t* bytes) {
  put32(bytes, (uint32_t)path.received);
  put32(bytes + 4, (uint32_t)(path.received >> 32));
  put32(bytes + 8, (uint32_t)path.taken);
  put32(bytes + 12, blocks);
  put32(bytes + 16, status_errors);
  put32(bytes + 20, sequence_mismatches);
  put32(bytes + 24, partial_takes);
  put32(bytes + 28, pauses);
  put32(bytes + 32, resumes);
  put32(bytes + 36, started_ms);
  put32(bytes + 40, transfers);
  put32(bytes + 44, (uint32_t)path.fault_at);
  bytes[48] = path.fault;
  bytes[49] = first_bad_status;
  bytes[50] = (uint8_t)(running | path.stopped << 1 | path.restarts << 4);
  bytes[51] = pb22;
  bytes[52] = (uint8_t)last_length0;
  bytes[53] = (uint8_t)(last_length0 >> 8);
  bytes[54] = (uint8_t)last_length1;
  bytes[55] = (uint8_t)(last_length1 >> 8);
  bytes[56] = last_sequence;
  bytes[57] = R8_HSPI_RX_SC;
  bytes[58] = R8_HSPI_INT_FLAG;
  bytes[59] = R8_HSPI_RTX_STATUS;
}

void data_link_fault_start(uint8_t fault) {
  uint32_t rx0;
  uint32_t rx1;
  data_path_start(&path, &rx0, &rx1);
  data_path_fault(&path, fault);
  blackbox_log(0x50, path.fault);
}

void data_link_stop(void) {
  if (!running) {
    usb3_sample_send(ring, 1, 0);
    return;
  }
  if (path.stopped) {
    send_end_marker_if_due();
    return;
  }
  data_path_stop(&path);
  set_pb22(path.paused);
  hold();
}

void data_link_hold(void) { hold(); }

int data_link_quiet(void) {
  return !running || path.stopped || path.fault != DATA_FAULT_NONE || blocks_outstanding() == 0u;
}

static int capture_running(void) { return running && !path.stopped && path.fault == DATA_FAULT_NONE; }

uint8_t data_link_ask_resume(uint32_t block) {
  if (resume_phase != kResumeNone) return DATA_REFUSED_BUSY;
  resume_phase = kResumeAsked;
  resume_since_ms = clock_now_ms();
  resume_answer.block = block;
  hold();
  return DATA_REFUSED_NONE;
}

int data_link_take_resume(struct DataBlocks* blocks) {
  if (resume_phase != kResumeAnswered) return 0;
  *blocks = resume_answer;
  resume_phase = kResumeNone;
  return 1;
}

static int rewind_fpga(uint32_t block) {
  return fpga_link_write(REG_REWIND_LOW, (uint16_t)block) == kFpgaLinkOk &&
         fpga_link_write(REG_REWIND_HIGH, (uint16_t)(block >> 16)) == kFpgaLinkOk;
}

static void describe_blocks(void) {
  resume_answer.oldest_held = path.oldest_held;
  resume_answer.sent = path.next_block;
}

static void answer_resume(uint8_t refused) {
  resume_answer.refused = refused;
  resume_phase = kResumeAnswered;
}

static void send_again(void) {
  usb3_sample_reset(sample_done);
  data_path_let_go(&path);
  grant_blocks();
}

static void begin_resume(uint32_t now_ms) {
  const uint32_t block = resume_answer.block;
  describe_blocks();
  if (!capture_running()) {
    answer_resume(DATA_REFUSED_NOT_RUNNING);
    return;
  }
  if (block == path.next_block) {
    answer_resume(DATA_REFUSED_NONE);
    data_path_drop(&path);
    send_again();
    return;
  }
  if (blocks_outstanding() != 0u) {
    if ((uint32_t)(now_ms - resume_since_ms) >= DATA_RESUME_WAIT_MS) answer_resume(DATA_REFUSED_NO_BLOCKS);
    return;
  }
  const uint8_t refused = data_path_rewind_check(&path, block);
  if (refused != DATA_REFUSED_NONE) {
    answer_resume(refused);
    return;
  }
  if (!rewind_fpga(block)) {
    answer_resume(DATA_REFUSED_LINK);
    return;
  }
  blackbox_log(BLACKBOX_REWIND, block);
  data_path_rewind(&path, block);
  resume_phase = kResumeRewound;
  resume_since_ms = now_ms;
  grant_block();
}

static void answer_with_first_block(uint32_t now_ms) {
  if (path.next_block != resume_answer.block) {
    answer_resume(DATA_REFUSED_NONE);
    send_again();
  } else if (path.fault == DATA_FAULT_BLOCK_NUMBER) {
    answer_resume(DATA_REFUSED_BY_FPGA);
  } else if (!capture_running()) {
    answer_resume(DATA_REFUSED_NOT_RUNNING);
  } else if ((uint32_t)(now_ms - resume_since_ms) >= DATA_RESUME_WAIT_MS) {
    answer_resume(DATA_REFUSED_NO_BLOCKS);
  }
}

void data_link_stream_state(struct AppStreamState* state) {
  state->fault = path.fault;
  state->fault_at = path.fault_at;
}

uint32_t data_link_transfers(void) { return transfers; }

void data_link_poll(uint32_t now_ms) {
  if (resume_phase == kResumeAsked) {
    begin_resume(now_ms);
  } else if (resume_phase == kResumeRewound) {
    answer_with_first_block(now_ms);
  }
  if (!running) return;
  if (transfers != transfers_seen) {
    transfers_seen = transfers;
    last_data_ms = now_ms;
  } else if ((uint32_t)(now_ms - last_data_ms) >= DATA_IDLE_MARKER_MS && data_path_idle_marker_now(&path)) {
    usb3_sample_send(ring, 1, 0);
  }
}

int data_link_streaming(void) { return capture_running(); }
