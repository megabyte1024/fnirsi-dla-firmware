/*
 * SPDX-License-Identifier: MIT
 */

#ifndef FNIRSI_DLA_INTERRUPTS_H
#define FNIRSI_DLA_INTERRUPTS_H

void interrupts_init(void);
void interrupts_on(void);
void interrupts_off(void);
void interrupts_enable_hspi(void);
void interrupts_disable_hspi(void);

#endif
