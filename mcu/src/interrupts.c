/*
 * SPDX-License-Identifier: MIT
 */

#include "interrupts.h"

#include <stdint.h>

#include "ch569_regs.h"

enum : uint32_t {
  kVectoredMode = 1u,
  kMachineInterruptEnable = 8u,
  kHspiInterrupt = 28u,
  kPficKey1 = 0xFA05u << 16,
  kPficNestingOff = 1u << 1,
};

extern const uint32_t interrupt_vectors[];

void interrupts_init(void) {
  R32_PFIC_CFGR = kPficKey1 | kPficNestingOff;
  const uint32_t vectors = (uint32_t)(uintptr_t)interrupt_vectors | kVectoredMode;
  __asm__ volatile("csrw mtvec, %0" : : "r"(vectors));
}

void interrupts_on(void) { __asm__ volatile("csrs mstatus, %0" : : "r"(kMachineInterruptEnable) : "memory"); }

void interrupts_off(void) { __asm__ volatile("csrc mstatus, %0" : : "r"(kMachineInterruptEnable) : "memory"); }

void interrupts_enable_hspi(void) { R32_PFIC_IENR1 = 1u << kHspiInterrupt; }

void interrupts_disable_hspi(void) { R32_PFIC_IRER1 = 1u << kHspiInterrupt; }
