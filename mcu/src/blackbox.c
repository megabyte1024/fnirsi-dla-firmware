/*
 * SPDX-License-Identifier: MIT
 */

#include "blackbox.h"

#define BLACKBOX_MAGIC 0xB1ACB0C5u
#define CRASH_MAGIC 0xDEADC0DEu

struct Blackbox {
  uint32_t magic;
  uint32_t count;
  uint32_t codes[BLACKBOX_ENTRIES];
  uint32_t values[BLACKBOX_ENTRIES];
};

static struct Blackbox storage __attribute__((section(".dmadata")));
static uint32_t crash_magic __attribute__((section(".dmadata")));
static struct BlackboxCrash last_crash __attribute__((section(".dmadata")));

static struct Blackbox* box(void) { return &storage; }

static void start_log(void) {
  box()->magic = BLACKBOX_MAGIC;
  box()->count = 0;
}

void blackbox_clear(void) {
  start_log();
  crash_magic = 0;
}

void blackbox_log(uint32_t code, uint32_t value) {
  struct Blackbox* b = box();
  if (b->magic != BLACKBOX_MAGIC) start_log();
  b->codes[b->count % BLACKBOX_ENTRIES] = code;
  b->values[b->count % BLACKBOX_ENTRIES] = value;
  ++b->count;
}

void blackbox_repeat(uint32_t code) {
  struct Blackbox* b = box();
  if (b->magic == BLACKBOX_MAGIC && b->count > 0 && b->codes[(b->count - 1u) % BLACKBOX_ENTRIES] == code) {
    ++b->values[(b->count - 1u) % BLACKBOX_ENTRIES];
    return;
  }
  blackbox_log(code, 1);
}

uint32_t blackbox_count(void) { return box()->magic == BLACKBOX_MAGIC ? box()->count : 0; }

void blackbox_entry(uint32_t index, uint32_t* code, uint32_t* value) {
  *code = box()->codes[index % BLACKBOX_ENTRIES];
  *value = box()->values[index % BLACKBOX_ENTRIES];
}

void blackbox_note_crash(uint32_t cause, uint32_t address, uint32_t value) {
  last_crash.cause = cause;
  last_crash.address = address;
  last_crash.value = value;
  crash_magic = CRASH_MAGIC;
}

int blackbox_crash(struct BlackboxCrash* crash) {
  if (crash_magic != CRASH_MAGIC) return 0;
  *crash = last_crash;
  return 1;
}
