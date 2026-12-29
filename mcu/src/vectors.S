/*
 * SPDX-License-Identifier: MIT
 */

    .section .text.vectors, "ax"
    .balign 64
    .globl interrupt_vectors
interrupt_vectors:
    .option push
    .option norvc
    .rept 20
    j unexpected_interrupt
    .endr
    j usb3_stub
    j usb3_link_stub
    .rept 3
    j unexpected_interrupt
    .endr
    j usb2_stub
    .rept 2
    j unexpected_interrupt
    .endr
    j hspi_stub
    .rept 8
    j unexpected_interrupt
    .endr
    .option pop

    .balign 4
usb3_stub:
    jal usb3_interrupt
    mret

usb3_link_stub:
    jal usb3_link_interrupt
    mret

usb2_stub:
    jal usb2_device_interrupt
    mret

hspi_stub:
    jal data_link_interrupt
    mret

unexpected_interrupt:
    la sp, stack_top
    csrr a0, mcause
    csrr a1, mepc
    csrr a2, mtval
    jal blackbox_note_crash
wait_for_watchdog:
    j wait_for_watchdog
