/*
 * SPDX-License-Identifier: MIT
 */

#include "data_link.h"

#include <stdalign.h>
#include <stdint.h>

#include "ch569_regs.h"
#include "app_protocol.h"
#include "data_path.h"
#include "delay.h"
#include "fpga_link.h"
#include "interrupts.h"
#include "little_endian.h"
#include "usb.h"
#include "blackbox.h"

#define RX_SEQUENCE_MASK 0x0Fu
#define REG_REWIND_LOW 0xC7u
#define REG_REWIND_HIGH 0xC8u
#define REG_STREAM_STATE 0xF5u
#define STREAM_STATE_NO_ACKNOWLEDGE 0x02u
#define BLACKBOX_REWIND 0x68u
#define BLACKBOX_TWO_BLOCKS 0x69u

enum { kResumeNone = 0, kResumeAsked = 1, kResumeRewound = 2, kResumeAnswered = 3 };
enum { kReceiveAtOnce = 0, kReceiveWaits = 1, kReceiveIsDue = 2 };

static alignas(16) uint8_t ring[DATA_RING_STORAGE_BYTES] __attribute__((section(".dmadata")));

static struct DataPath path;
static uint8_t running;
static uint8_t last_sequence;
static uint32_t started_ms;
static uint32_t blocks;
static uint32_t status_errors;
static uint32_t sequence_mismatches;
static uint8_t first_bad_status;
static uint16_t last_length0;
static uint16_t last_length1;
static uint32_t transfers;
static uint32_t partial_takes;
static uint8_t fast_ready;
static uint32_t fast_address;
static uint8_t receive_turn;
static uint8_t fault_logged;
static uint32_t last_data_ms;
static uint32_t transfers_seen;
static uint32_t last_take_ticks;
static uint8_t resume_phase;
static uint32_t resume_since_ms;
static struct DataBlocks resume_answer;
static uint32_t quiet_since_ms;
static uint32_t blocks_when_quiet;

uint8_t* data_link_ring(void) { return ring; }

static uint32_t blocks_outstanding(void) { return path.blocks_granted - path.blocks_received; }

static void grant_block(void) {
  ++path.blocks_granted;
  fpga_link_toggle_pb23();
}

static void grant_blocks(void) {
  if (!running || path.stopped || path.fault != DATA_FAULT_NONE || path.held) return;
  while (data_path_may_grant(&path)) grant_block();
}

static uint32_t address_of(uint32_t offset) { return (uint32_t)(uintptr_t)ring + offset; }

static void plan_fast(void) {
  uint32_t offset;
  fast_ready = (uint8_t)data_path_after(&path, &offset);
  if (fast_ready) fast_address = address_of(offset);
}

static void offer_next(void) {
  struct DataTransfer transfer;
  if (data_path_next(&path, &transfer)) {
    ++transfers;
    usb_sample_send(ring + transfer.offset, transfer.packets, DATA_PACKET_BYTES);
    fast_ready = 0;
  }
}

static void let_receive(void) {
  if (receive_turn != kReceiveWaits) return;
  receive_turn = kReceiveIsDue;
  interrupts_enable_hspi();
}

static void sample_done(uint8_t packets_left);

static void hold(void) {
  data_path_hold(&path);
  fast_ready = 0;
  usb_sample_reset(sample_done);
  let_receive();
}

static void burst_over(uint8_t packets_left) {
  last_take_ticks = R32_STK_CNTL;
  data_path_taken(&path, packets_left);
  let_receive();
}

static void hold_while_usb_unconfigured(void) {
  if (!usb_configured() && !path.held) hold();
}

int data_link_fast(uint32_t* address) {
  if (!fast_ready || path.stopped || path.fault != DATA_FAULT_NONE) return 0;
  *address = fast_address;
  return 1;
}

void data_link_fast_taken(void) {
  struct DataTransfer transfer;
  fast_ready = 0;
  burst_over(0);
  if (data_path_next(&path, &transfer)) {
    ++transfers;
    plan_fast();
  }
  if (path.fault != DATA_FAULT_NONE || !running) return;
  hold_while_usb_unconfigured();
  grant_blocks();
}

static void advance(void) {
  if (path.fault != DATA_FAULT_NONE && !fault_logged) {
    fault_logged = 1;
    blackbox_log(0x50, path.fault);
    blackbox_log(0x51, (uint32_t)data_path_fault_at(&path));
    blackbox_log(0x52, first_bad_status);
    blackbox_log(0x53, R32_STK_CNTL);
    blackbox_log(0x54, last_take_ticks);
    blackbox_log(0x55, path.packets_taken * DATA_PACKET_BYTES);
  }
  hold_while_usb_unconfigured();
  offer_next();
  if (!fast_ready) plan_fast();
  grant_blocks();
}

static void send_end_marker_if_due(void) {
  if (data_path_end_marker_now(&path)) usb_sample_send(ring, 1, 0);
}

static void sample_done(uint8_t packets_left) {
  if (data_path_end_marker_in_flight(&path)) {
    if (packets_left != 0) {
      usb_sample_send(ring, 1, 0);
    } else {
      data_path_end_marker_done(&path);
      offer_next();
      advance();
    }
    return;
  }
  if (packets_left != 0) ++partial_takes;
  burst_over(packets_left);
  offer_next();
  advance();
}

void data_link_start(uint16_t kept_blocks) {
  fast_ready = 0;
  data_path_start(&path);
  path.kept_blocks = kept_blocks;
  R32_HSPI_RX_ADDR0 = address_of(data_path_slot(&path, 0));
  R32_HSPI_RX_ADDR1 = address_of(data_path_slot(&path, 1));
  fpga_link_clear_receive_sequence();
  R8_HSPI_INT_FLAG = kHspiFlagReceiveDone | kHspiFlagFifoOverflow;
  last_sequence = (uint8_t)(R8_HSPI_RX_SC & RX_SEQUENCE_MASK);
  started_ms = clock_ms();
  last_data_ms = started_ms;
  quiet_since_ms = started_ms;
  blocks_when_quiet = 0;
  transfers_seen = 0;
  blocks = 0;
  status_errors = 0;
  sequence_mismatches = 0;
  first_bad_status = 0;
  transfers = 0;
  partial_takes = 0;
  fault_logged = 0;
  resume_phase = kResumeNone;
  usb_sample_reset(sample_done);
  running = 1;
  interrupts_enable_hspi();
}

static uint32_t block_number_at(uint32_t landing) {
  return *(const volatile uint32_t*)(const void*)(ring + landing + DATA_BLOCK_NUMBER_AT);
}

static int take_block(void) {
  const int in_first_buffer = path.landing_slot % 2u == 0;
  ++blocks;
  const uint8_t marked_fault = data_block_fault(in_first_buffer ? R32_HSPI_UDF0 : R32_HSPI_UDF1);
  if (marked_fault != DATA_FAULT_NONE) {
    data_path_fault(&path, marked_fault);
    return 0;
  }
  data_path_number(&path, block_number_at(data_path_slot(&path, 0)));
  if (!data_path_block(&path)) return 0;
  const uint32_t after_next = address_of(data_path_slot(&path, 1));
  if (in_first_buffer) {
    R32_HSPI_RX_ADDR0 = after_next;
  } else {
    R32_HSPI_RX_ADDR1 = after_next;
  }
  return 1;
}

static void receive(void) {
  R8_HSPI_INT_FLAG = kHspiFlagReceiveDone;
  const uint8_t sequence = (uint8_t)(R8_HSPI_RX_SC & RX_SEQUENCE_MASK);
  const uint8_t status = R8_HSPI_RTX_STATUS;
  last_length0 = R16_HSPI_RX_LEN0;
  last_length1 = R16_HSPI_RX_LEN1;
  const uint8_t arrived = (uint8_t)((sequence - last_sequence) & RX_SEQUENCE_MASK);
  last_sequence = sequence;
  if (arrived > 1u) ++sequence_mismatches;
  if (arrived > DATA_BLOCKS_IN_FLIGHT) {
    ++blocks;
    data_path_fault(&path, DATA_FAULT_LOST_BLOCK);
    return;
  }
  if (arrived == DATA_BLOCKS_IN_FLIGHT) blackbox_repeat(BLACKBOX_TWO_BLOCKS);
  uint8_t taken = 0;
  while (taken < arrived && take_block()) ++taken;
  if ((status & kHspiStatusErrors) == 0) return;
  ++status_errors;
  if (first_bad_status == 0) first_bad_status = status;
  ++blocks;
  data_path_fault(&path, DATA_FAULT_RECEIVE);
}

void data_link_serve_receive(void) {
  if (!running) {
    R8_HSPI_INT_FLAG = kHspiFlagReceiveDone | kHspiFlagFifoOverflow;
    return;
  }
  if ((R8_HSPI_INT_FLAG & kHspiFlagFifoOverflow) != 0) {
    R8_HSPI_INT_FLAG = kHspiFlagFifoOverflow;
    data_path_fault(&path, DATA_FAULT_FIFO_OVERFLOW);
  }
  if ((R8_HSPI_INT_FLAG & kHspiFlagReceiveDone) != 0) receive();
  advance();
}

void data_link_interrupt(void) {
  if (fast_ready && receive_turn != kReceiveIsDue) {
    receive_turn = kReceiveWaits;
    interrupts_disable_hspi();
    return;
  }
  receive_turn = kReceiveAtOnce;
  data_link_serve_receive();
}

void data_link_status(uint8_t* bytes) {
  const uint64_t received = data_path_received_bytes(&path);
  put_little_endian32(bytes, (uint32_t)received);
  put_little_endian32(bytes + 4, (uint32_t)(received >> 32));
  put_little_endian32(bytes + 8, path.packets_taken * DATA_PACKET_BYTES);
  put_little_endian32(bytes + 12, blocks);
  put_little_endian32(bytes + 16, status_errors);
  put_little_endian32(bytes + 20, sequence_mismatches);
  put_little_endian32(bytes + 24, partial_takes);
  put_little_endian32(bytes + 36, started_ms);
  put_little_endian32(bytes + 40, transfers);
  put_little_endian32(bytes + 44, (uint32_t)data_path_fault_at(&path));
  bytes[48] = path.fault;
  bytes[49] = first_bad_status;
  bytes[50] = (uint8_t)(running | path.stopped << 1);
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
  data_path_start(&path);
  data_path_fault(&path, fault);
  blackbox_log(0x50, path.fault);
  last_data_ms = clock_ms();
  transfers_seen = transfers;
  running = 1;
}

void data_link_stop(void) {
  if (running && !path.stopped) {
    data_path_stop(&path);
    hold();
    return;
  }
  if (!running) data_path_stop(&path);
  send_end_marker_if_due();
}

void data_link_hold(void) { hold(); }

int data_link_quiet(void) {
  return !running || path.stopped || path.fault != DATA_FAULT_NONE || blocks_outstanding() == 0u;
}

static int capture_running(void) { return running && !path.stopped && path.fault == DATA_FAULT_NONE; }

uint8_t data_link_ask_resume(uint32_t block) {
  if (resume_phase != kResumeNone) return DATA_REFUSED_BUSY;
  resume_phase = kResumeAsked;
  resume_since_ms = clock_ms();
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
  usb_sample_reset(sample_done);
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
    if (now_ms - resume_since_ms >= DATA_RESUME_WAIT_MS) answer_resume(DATA_REFUSED_NO_BLOCKS);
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
  } else if (now_ms - resume_since_ms >= DATA_RESUME_WAIT_MS) {
    answer_resume(DATA_REFUSED_NO_BLOCKS);
  }
}

void data_link_stream_state(struct AppStreamState* state) {
  state->fault = path.fault;
  state->fault_at = data_path_fault_at(&path);
}

uint32_t data_link_transfers(void) { return transfers; }

static uint8_t reason_fpga_is_quiet(void) {
  struct FpgaLinkReply reply;
  if (fpga_link_read(REG_STREAM_STATE, &reply) != kFpgaLinkOk) return DATA_FAULT_FPGA_SILENT;
  return (reply.word & STREAM_STATE_NO_ACKNOWLEDGE) != 0 ? DATA_FAULT_ACKNOWLEDGE_LOST : DATA_FAULT_FPGA_SILENT;
}

static void end_capture_of_quiet_fpga(uint32_t now_ms) {
  const int block_due = capture_running() && !path.held && resume_phase == kResumeNone && blocks_outstanding() != 0u;
  if (!block_due || blocks != blocks_when_quiet) {
    blocks_when_quiet = blocks;
    quiet_since_ms = now_ms;
    return;
  }
  if (now_ms - quiet_since_ms < DATA_FPGA_QUIET_MS) return;
  data_path_fault(&path, reason_fpga_is_quiet());
  advance();
}

void data_link_poll(uint32_t now_ms) {
  let_receive();
  if (resume_phase == kResumeAsked) {
    begin_resume(now_ms);
  } else if (resume_phase == kResumeRewound) {
    answer_with_first_block(now_ms);
  }
  if (!running) return;
  end_capture_of_quiet_fpga(now_ms);
  if (transfers != transfers_seen) {
    transfers_seen = transfers;
    last_data_ms = now_ms;
  } else if (now_ms - last_data_ms >= DATA_IDLE_MARKER_MS && data_path_idle_marker_now(&path)) {
    usb_sample_send(ring, 1, 0);
  }
}

int data_link_abandoned(uint32_t now_ms) {
  return running && !path.stopped && now_ms - last_data_ms >= DATA_ABANDONED_MS;
}

int data_link_streaming(void) { return capture_running(); }
