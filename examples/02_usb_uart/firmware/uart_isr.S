/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * uart_isr.S -- Minimal-register assembly ISRs and ring storage for single-core
 * 02_usb_uart on alpha-lite (linked before main_c0.c so head/tail indices sit in
 * avrtiny LDS/STS range 0x0040..0x00BF).
 */

#include <changeling_regs.h>

#define UART_RING_SZ    64
#define UART_RING_MASK  (UART_RING_SZ - 1)

    .section .bss
    .global rx_head
    .global rx_tail
    .global tx_head
    .global tx_tail
    .global rx_ring
    .global tx_buf
    .global rx_pkt

rx_head:
    .space 1
rx_tail:
    .space 1
tx_head:
    .space 1
tx_tail:
    .space 1
rx_pkt:
    .space 11
rx_ring:
    .space UART_RING_SZ
tx_buf:
    .space UART_RING_SZ

    .section .text

/* ISR(VEC_LR1) -> __vector_11 */
    .global __vector_11
__vector_11:
    push    r16
    in      r16, REG_SREG
    push    r16
    push    r26
    push    r27

    in      r16, REG_LR1DATA
    lds     r26, rx_head
    mov     r27, r26
    inc     r27
    sts     rx_head, r27

    andi    r26, UART_RING_MASK
    ldi     r27, 0
    subi    r26, lo8(-(rx_ring))
    sbci    r27, hi8(-(rx_ring))
    st      X, r16

    pop     r27
    pop     r26
    pop     r16
    out     REG_SREG, r16
    pop     r16
    reti

/* ISR(VEC_LT1) -> __vector_12 */
    .global __vector_12
__vector_12:
    push    r16
    in      r16, REG_SREG
    push    r16
    push    r26
    push    r27

0:  lds     r26, tx_tail
    lds     r16, tx_head
    cp      r26, r16
    brne    1f

    in      r16, REG_IERH
    andi    r16, ~(1 << IFRH_LT1)
    out     REG_IERH, r16
    rjmp    2f

1:  mov     r27, r26
    inc     r27
    sts     tx_tail, r27

    andi    r26, UART_RING_MASK
    ldi     r27, 0
    subi    r26, lo8(-(tx_buf))
    sbci    r27, hi8(-(tx_buf))
    ld      r16, X
    out     REG_LT1DATA, r16
    in      r16, REG_LT1STAT
    sbrc    r16, LCS_TXE_BIT
    rjmp    0b

2:  pop     r27
    pop     r26
    pop     r16
    out     REG_SREG, r16
    pop     r16
    reti

/* void uart_tx_enqueue(uint8_t n) -- r24 = n (0..8), streams directly to LT1DATA
 * if queue is empty, then copies any remaining bytes into tx_buf and enables VEC_LT1.
 * Clobbers r20, r21, r22, r24, r26, r27, r30, r31 (all avrtiny call-clobbered). */
    .global uart_tx_enqueue
uart_tx_enqueue:
    cpi     r24, 0
    breq    9f
    ldi     r30, lo8(usb_data + 1)
    ldi     r31, hi8(usb_data + 1)
    cli
    lds     r20, tx_head
    lds     r21, tx_tail
    cp      r20, r21
    brne    2f
1:  in      r22, REG_LT1STAT
    sbrs    r22, LCS_TXE_BIT
    rjmp    2f
    ld      r22, Z+
    out     REG_LT1DATA, r22
    dec     r24
    brne    1b
    sei
    ret
2:  sei
    mov     r26, r20
    andi    r26, UART_RING_MASK
    ldi     r27, 0
    subi    r26, lo8(-(tx_buf))
    sbci    r27, hi8(-(tx_buf))
    add     r20, r24
3:  ld      r22, Z+
    st      X+, r22
    cpi     r26, lo8(tx_buf + UART_RING_SZ)
    brne    4f
    cpi     r27, hi8(tx_buf + UART_RING_SZ)
    brne    4f
    ldi     r26, lo8(tx_buf)
    ldi     r27, hi8(tx_buf)
4:  dec     r24
    brne    3b
    cli
    sts     tx_head, r20
    lds     r22, usb_saved_ierh
    ori     r22, (1 << IFRH_LT1)
    sts     usb_saved_ierh, r22
    sei
9:  ret

/* void uart_rx_build_pkt(uint8_t toggle) -- r24 = DATA0/DATA1 PID.
 * Frames up to 4 bytes from rx_ring into rx_pkt with HW CRC-16, re-arms USB
 * token CRC-5, and sets ep1_in_ptr / ep1_in_len. Clobbers r16, r20..r22, r24, X, Z. */
    .global uart_rx_build_pkt
uart_rx_build_pkt:
    lds     r20, rx_head
    lds     r21, rx_tail
    sub     r20, r21
    breq    9f
    cpi     r20, 5
    brcs    1f
    ldi     r20, 4
1:  ldi     r30, lo8(REG_CRCCTL)
    ldi     r31, hi8(REG_CRCCTL)
    ldi     r22, CRC_EN | CRC_RIGHT | CRC_SRC_SW
    st      Z+, r22
    ldi     r22, 15
    st      Z+, r22
    ldi     r22, 0x01
    st      Z+, r22
    ldi     r22, 0xA0
    st      Z+, r22
    ldi     r30, lo8(REG_CRCVAL0)
    ldi     r22, 0xFF
    st      Z+, r22
    st      Z+, r22
    ldi     r26, lo8(rx_pkt)
    ldi     r27, hi8(rx_pkt)
    st      X+, r24
    mov     r24, r20
2:  mov     r30, r21
    andi    r30, UART_RING_MASK
    ldi     r31, 0
    subi    r30, lo8(-(rx_ring))
    sbci    r31, hi8(-(rx_ring))
    ld      r22, Z
    inc     r21
    st      X+, r22
    out     REG_CRCIN, r22
    dec     r20
    brne    2b
    sts     rx_tail, r21
3:  in      r22, REG_CRCST
    sbrc    r22, 5              ; CRCST_BUSY
    rjmp    3b
    ldi     r30, lo8(REG_CRCVAL0)
    ldi     r31, hi8(REG_CRCVAL0)
    ld      r22, Z+
    com     r22
    st      X+, r22
    ld      r22, Z
    com     r22
    st      X, r22
    rcall   usb_ls_crc_tok_init
    ldi     r22, lo8(rx_pkt)
    sts     ep1_in_ptr, r22
    ldi     r22, hi8(rx_pkt)
    sts     ep1_in_ptr + 1, r22
    subi    r24, -3
    sts     ep1_in_len, r24
9:  ret
