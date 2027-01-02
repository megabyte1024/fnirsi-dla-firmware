/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_DATA_LINK_H
#define FNIRSI_DLA_DATA_LINK_H

#include <stdint.h>

void data_link_start(uint16_t kept_blocks);
void data_link_fault_start(uint8_t fault);
void data_link_interrupt(void);
void data_link_serve_receive(void);
void data_link_stop(void);
uint32_t data_link_transfers(void);
int data_link_streaming(void);
int data_link_abandoned(uint32_t now_ms);
int data_link_fast(uint32_t* address);
void data_link_fast_taken(void);
void data_link_poll(uint32_t now_ms);
struct AppStreamState;
void data_link_stream_state(struct AppStreamState* state);
void data_link_status(uint8_t* bytes);
uint8_t* data_link_ring(void);
struct DataBlocks;
void data_link_hold(void);
uint8_t data_link_ask_resume(uint32_t block);
int data_link_take_resume(struct DataBlocks* blocks);
int data_link_quiet(void);

#endif
