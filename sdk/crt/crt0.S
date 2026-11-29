/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * crt0.S -- Standardized freestanding startup for Changeling-alpha (avrtiny ABI).
 *
 * Options:
 *   -DCORE1         Core 1 layout: SP = CORE1_STACK_TOP (0x043F), PM = CODE1_BASE (0x4800)
 *                   (default is Core 0: SP = CORE0_STACK_TOP 0x083F, PM = CODE0_BASE 0x4000)
 *   -DCRT0_VECTORS  Include the 16-entry Changeling interrupt vector table (words 1..16)
 *   -DCRT0_NO_DATA  Omit initialized .data copy loop when firmware has no .data variables
 *   -DCRT0_NO_BSS   Omit .bss zeroing loop when firmware has no zero-initialized globals
 */

#include <changeling.h>

#ifndef CRT_STACK_TOP
#ifdef CORE1
#define CRT_STACK_TOP   CORE1_STACK_TOP
#else
#define CRT_STACK_TOP   CORE0_STACK_TOP
#endif
#endif

#ifdef CORE1
#define CRT_PM_BASE     CODE1_BASE
#else
#define CRT_PM_BASE     CODE0_BASE
#endif

    .section .vectors, "ax", @progbits
    .global __vectors
__vectors:
    rjmp    __init
#ifdef CRT0_VECTORS
    .macro  VEC name
    .weak   \name
    .set    \name, __bad_interrupt
    rjmp    \name
    .endm
    VEC __vector_1      ; VEC_PC   (word 1)
    VEC __vector_2      ; VEC_CAPT (word 2)
    VEC __vector_3      ; VEC_OCA  (word 3)
    VEC __vector_4      ; VEC_OCB  (word 4)
    VEC __vector_5      ; VEC_OVF  (word 5)
    VEC __vector_6      ; VEC_MBX  (word 6)
    VEC __vector_7      ; VEC_TRIM (word 7)
    VEC __vector_8      ; VEC_DLY  (word 8)
    VEC __vector_9      ; VEC_LR0  (word 9)
    VEC __vector_10     ; VEC_LT0  (word 10)
    VEC __vector_11     ; VEC_LR1  (word 11)
    VEC __vector_12     ; VEC_LT1  (word 12)
    VEC __vector_13     ; VEC_SW0  (word 13)
    VEC __vector_14     ; VEC_SW1  (word 14)
    VEC __vector_15     ; VEC_SW2  (word 15)
    VEC __vector_16     ; VEC_SW3  (word 16)
#endif

    .section .init2, "ax", @progbits
    .global __init
__init:
    ldi     r17, 0              ; __zero_reg__ = 0 (avoids EOR X^X=X in 4-state RTL/GL sim)
    out     SREG, r17

    ldi     r16, lo8(CRT_STACK_TOP)
    out     SPL, r16
    ldi     r16, hi8(CRT_STACK_TOP)
    out     SPH, r16

#ifndef CRT0_NO_DATA
    ldi     r30, lo8(__data_load_start + CRT_PM_BASE)
    ldi     r31, hi8(__data_load_start + CRT_PM_BASE)
    ldi     r26, lo8(__data_start)
    ldi     r27, hi8(__data_start)
    ldi     r18, lo8(__data_end)
    ldi     r19, hi8(__data_end)
    rjmp    .Ldata_cmp
.Ldata_loop:
    ld      r16, Z+
    st      X+, r16
.Ldata_cmp:
    cp      r26, r18
    cpc     r27, r19
    brne    .Ldata_loop
#endif

#ifndef CRT0_NO_BSS
    ldi     r26, lo8(__bss_start)
    ldi     r27, hi8(__bss_start)
    ldi     r18, lo8(__bss_end)
    ldi     r19, hi8(__bss_end)
    rjmp    .Lbss_cmp
.Lbss_loop:
    st      X+, r17
.Lbss_cmp:
    cp      r26, r18
    cpc     r27, r19
    brne    .Lbss_loop
#endif

    rcall   main
.Lhalt:
    rjmp    .Lhalt

#ifdef CRT0_VECTORS
    .section .text.__bad_interrupt, "ax", @progbits
    .global __bad_interrupt
__bad_interrupt:
    reti
#endif
