/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * usb_ls.S -- Shared compact USB Low-Speed device engine for Changeling-alpha.
 * Configured by USB_CPB, USB_ENABLE_EP1, and USB_RET_ON_NAK (via usb_ls.h).
 */

#include <usb_ls.h>

#ifndef USB_MASK_IERH
#define USB_MASK_IERH 0
#endif

    .section .bss
    .global usb_addr, ep0_chunks, ep0_ptr, usb_dlen, usb_data
usb_addr:    .space 1
ep0_chunks:  .space 1
ep0_ptr:     .space 2
#if USB_ENABLE_EP1
    .global ep1_in_len, ep1_in_ptr, ep1_out_ok, ep1_out_crc
ep1_in_len:  .space 1
ep1_in_ptr:  .space 2
ep1_out_ok:  .space 1
ep1_out_crc: .space 1
#endif
usb_dlen:    .space 1
usb_data:    .space 12
#if USB_MASK_IERH
    .global usb_saved_ierh
usb_saved_ierh: .space 1
#endif

    .text
    .global usb_poll, usb_ls_crc_tok_init

; Switch CRC unit to USB token CRC5 mode (poly 0x0014, init 0x001F). Clobbers r16, Z.
usb_ls_crc_tok_init:
.Lcrc_tok_init:
    ldi     r30, lo8(REG_CRCCTL)
    ldi     r31, hi8(REG_CRCCTL)
    ldi     r16, CRC_EN | CRC_RIGHT | CRC_SRC_R0
    st      Z+, r16
    ldi     r16, 4
    st      Z+, r16
    ldi     r16, 0x14
    st      Z+, r16
    st      Z+, r17
    ldi     r30, lo8(REG_CRCVAL0)
    ldi     r16, 0x1F
    st      Z+, r16
    st      Z+, r17
    ldi     r30, lo8(REG_CRCREF1)
    st      Z, r17
    ret

; Switch CRC unit to USB data CRC16 mode (start 0xFE00 + r22, ref 0xB001). Clobbers r16, Z.
; Configure CRC unit for USB data CRC16 (start 0xFE00 + r22, ref 0xB001). Clobbers r16, Z.
.macro CRC_DAT_INIT
    ldi     r30, lo8(REG_CRCLEN)
    ldi     r31, hi8(REG_CRCLEN)
    ldi     r16, 15
    st      Z+, r16
    ldi     r16, 0x01
    st      Z+, r16
    ldi     r16, 0xA0
    st      Z+, r16
    ldi     r30, lo8(REG_CRCVAL0)
    st      Z+, r22
    ldi     r16, 0xFE
    st      Z+, r16
    ldi     r30, lo8(REG_CRCREF0)
    ldi     r16, 0x01
    st      Z+, r16
    ldi     r16, 0xB0
    st      Z, r16
.endm

#ifndef CHANGELING_ALPHA_LITE
.Lcrc_dat_init:
    CRC_DAT_INIT
    ret
#endif

; Wait captured EOP + USB_T_ANS cycles, trigger TX0 SYNC, turn RX0 off, wait LT0 TXE.
; Preserves r18..r25 and Z. Clobbers X and r16.
.Ltx_tans:
    ldi     r26, lo8(REG_LC_T0)
    ldi     r27, hi8(REG_LC_T0)
1:  in      r16, TCNTL
    sub     r16, r23
    cpi     r16, USB_T_ANS
    brcs    1b
    ldi     r16, LCC_EN | LCC_TXEN
    st      X, r16
    ldi     r26, lo8(REG_LC_R0)
    st      X, r17
    ldi     r16, (EV_LT0 >> 8)
2:  out     WAITH, r16
    out     WAITL, r17
#ifdef CHANGELING_ALPHA_LITE
    sbis    LT0STAT, LCS_TXE_BIT
    rjmp    2b
#endif
    ret

; Wait LT0 BUSY == 0, settle bus J (~1 bit time), re-arm TX0 SYNC and enable RX0.
.Ltx_rearm:
1:  in      r16, LT0STAT
    sbrc    r16, LCS_BUSY_BIT
    rjmp    1b
    rjmp    .+0
    rjmp    .+0
    rjmp    .+0
    rjmp    .+0
    ldi     r30, lo8(REG_LC_T0)
    ldi     r31, hi8(REG_LC_T0)
    ldi     r16, LCC_EN
    st      Z, r16
    out     LT0DATA, r16
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
#ifdef CHANGELING_ALPHA_LITE
    rcall   .Lcrc_tok_init
    ldi     r31, hi8(REG_LC_R0)
#endif
    ldi     r30, lo8(REG_LC_R0)
    ldi     r16, LCC_EN | LCC_RXEN
    st      Z, r16
    ret

; Receive bytes into X up to X_lo == r24 until EOP, capture ICRL in r23.
.Lrx_to_eop:
    ldi     r16, (EV_LR0 >> 8)
1:  out     WAITH, r16
    out     WAITL, r17
    in      r23, LR0STAT
    sbrs    r23, LCS_RXF_BIT
    rjmp    2f
    in      r22, LR0DATA
    cp      r26, r24
    brcc    1b
    st      X+, r22
    rjmp    1b
2:  sbrs    r23, LCS_EOP_BIT
    rjmp    1b
    in      r23, ICRL
    ret

#if USB_MASK_IERH
; Atomically restore any IERH bits temporarily masked during a token/packet (preserves r24).
.Lierh_restore:
    in      r26, SREG
    cli
    lds     r27, usb_saved_ierh
    in      r16, IERH
    or      r16, r27
    out     IERH, r16
    sts     usb_saved_ierh, r17
    out     SREG, r26
    ret

; Atomically and idempotently mask USB_MASK_IERH bits (clobbers r16, r24, r26, r27).
.Lierh_mask:
    in      r24, SREG
    cli
    in      r16, IERH
    mov     r26, r16
    andi    r26, USB_MASK_IERH
    lds     r27, usb_saved_ierh
    or      r26, r27
    sts     usb_saved_ierh, r26
    andi    r16, ~USB_MASK_IERH
    out     IERH, r16
    out     SREG, r24
    ret
#endif

usb_poll:
    push    r18
    push    r19
#ifdef CHANGELING_ALPHA_LITE
    lds     r18, usb_addr
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    rjmp    .Lgot_b0
    sbrs    r23, 3              ; LCS_MATCH: SYNC already seen
    rjmp    .Lwait_b0_idle
#if USB_MASK_IERH
    rcall   .Lierh_mask
#endif
    rjmp    .Lwait_b0_pre
.Ltok_poll_sei:
    out     SREG, r24
#else
.Ltok_poll_sei:
#endif
.Lpoll_loop:
    rcall   .Lcrc_tok_init
.Lwait_b0_idle:
#if USB_MASK_IERH
    rcall   .Lierh_restore
#endif

.Lwait_b0_pre:
    lds     r18, usb_addr
    ldi     r16, (EV_LR0 >> 8)
.Lwait_b0:
    out     WAITH, r16
    out     WAITL, r17
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    rjmp    .Lgot_b0
    ldi     r24, LCS_EOP
    out     LR0STAT, r24
    rjmp    .Lwait_b0

.Lgot_b0:
#ifdef CHANGELING_ALPHA_LITE
    in      r16, SREG
    cli
#endif
#if USB_MASK_IERH
    in      r24, IERH
    mov     r26, r24
    andi    r26, USB_MASK_IERH
    lds     r27, usb_saved_ierh
    or      r26, r27
    sts     usb_saved_ierh, r26
    andi    r24, ~USB_MASK_IERH
    out     IERH, r24
#endif
    in      r21, LR0DATA
    ldi     r26, lo8(usb_data)
    ldi     r27, hi8(usb_data)
    st      X+, r21

    ldi     r30, lo8(REG_CRCREF0)
    ldi     r31, hi8(REG_CRCREF0)
    ldi     r24, 0x15
    cpi     r21, USB_PID_IN
    breq    1f
    ldi     r24, 0x1D
    cpi     r21, USB_PID_SETUP
    breq    1f
    ldi     r24, 0x05
1:  st      Z, r24
#ifdef CHANGELING_ALPHA_LITE
    out     SREG, r16
    in      r24, SREG
    ldi     r16, (EV_LR0 >> 8)
3:  out     WAITH, r16
    out     WAITL, r17
    in      r23, LR0STAT
    sbrs    r23, LCS_RXF_BIT
    rjmp    4f
    in      r22, LR0DATA
    cpi     r26, lo8(usb_data + 4)
    brcc    3b
    st      X+, r22
    cpi     r26, lo8(usb_data + 3)
    brne    3b
    cli
    rjmp    3b
4:  sbrs    r23, LCS_EOP_BIT
    rjmp    3b
    in      r23, ICRL
#else
    ldi     r24, lo8(usb_data + 4)
    rcall   .Lrx_to_eop
#endif

    in      r16, CRCST
    sbrs    r16, 7
    rjmp    .Ltok_drop
    cpi     r26, lo8(usb_data + 3)
    brne    .Ltok_drop_j

#ifndef CHANGELING_ALPHA_LITE
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
#endif

#if USB_ENABLE_EP1
    lds     r20, usb_data + 1   ; bit 7 = endp[0] (0 = EP0, 1 = EP1)
    mov     r19, r20
    andi    r19, 0x7F
    cp      r19, r18
    brne    .Ltok_drop_j
    lds     r19, usb_data + 2
    andi    r19, 0x07
    brne    .Ltok_drop_j

    cpi     r21, USB_PID_IN
    brne    1f
    rjmp    .Ldo_in
1:  cpi     r21, USB_PID_SETUP
    brne    .Lchk_out
    sbrc    r20, 7
    rjmp    .Ltok_drop
    ldi     r22, 0x97
    ldi     r25, USB_EVT_EP0_SETUP
    rjmp    .Ldo_rx_data

.Lchk_out:
    cpi     r21, USB_PID_OUT
    brne    .Ltok_drop_j
    sbrc    r20, 7
    rjmp    .Lep1_out
    ldi     r22, 0x1F
    ldi     r25, USB_EVT_EP0_OUT
    rjmp    .Ldo_rx_data
.Ltok_drop_j:
    rjmp    .Ltok_drop
#else
    lds     r19, usb_data + 1
    cp      r19, r18
    brne    .Ltok_drop_j
    lds     r19, usb_data + 2
    andi    r19, 0x07
    brne    .Ltok_drop_j

    cpi     r21, USB_PID_IN
    breq    .Ldo_in
    ldi     r22, 0x97
    ldi     r25, USB_EVT_EP0_SETUP
    cpi     r21, USB_PID_SETUP
    breq    .Ldo_rx_data
    cpi     r21, USB_PID_OUT
    brne    .Ltok_drop_j
    ldi     r22, 0x1F
    ldi     r25, USB_EVT_EP0_OUT
    rjmp    .Ldo_rx_data
.Ltok_drop_j:
    rjmp    .Ltok_drop
#endif

.Ldo_rx_data:
#ifdef CHANGELING_ALPHA_LITE
    CRC_DAT_INIT
    out     SREG, r24
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
#else
    rcall   .Lcrc_dat_init
#endif
    ldi     r26, lo8(usb_data)
    ldi     r27, hi8(usb_data)
    ldi     r24, lo8(usb_data + 12)
    rcall   .Lrx_to_eop

    in      r16, CRCST
    sbrs    r16, 7
    rjmp    .Ldat_drop

    subi    r26, lo8(usb_data)
    sts     usb_dlen, r26

    rcall   .Ltx_tans
    ldi     r16, USB_PID_ACK
    out     LT0DATA, r16
    rcall   .Ltx_rearm
    mov     r24, r25
    rjmp    .Lret

#if USB_ENABLE_EP1
.Lep1_out:
    lds     r16, ep1_out_ok
    cpi     r16, 0
    brne    .Lep1_out_accept

#ifdef CHANGELING_ALPHA_LITE
    out     SREG, r24
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
#else
    ldi     r22, 0x97
    rcall   .Lcrc_dat_init
#endif
    ldi     r26, lo8(usb_data)
    ldi     r27, hi8(usb_data)
    ldi     r24, lo8(usb_data + 12)
    rcall   .Lrx_to_eop
.Lsend_nak:
    rcall   .Ltx_tans
    ldi     r16, USB_PID_NAK
    out     LT0DATA, r16
    rcall   .Ltx_rearm
#if USB_RET_ON_NAK
    ldi     r24, USB_EVT_NAK
    rjmp    .Lret
#else
    rjmp    .Lpoll_loop
#endif

.Lep1_out_accept:
    lds     r22, ep1_out_crc
    ldi     r25, USB_EVT_EP1_OUT
    rjmp    .Ldo_rx_data
#endif

.Ltok_drop:
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
    rjmp    .Ltok_poll_sei

.Ldat_drop:
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
    rjmp    .Lpoll_loop

#if !USB_ENABLE_EP1
.Lsend_nak:
    rcall   .Ltx_tans
    ldi     r16, USB_PID_NAK
    out     LT0DATA, r16
    rcall   .Ltx_rearm
#if USB_RET_ON_NAK
    ldi     r24, USB_EVT_NAK
    rjmp    .Lret
#else
    rjmp    .Lpoll_loop
#endif
#endif

.Ldo_in:
#ifdef CHANGELING_ALPHA_LITE
    out     SREG, r24
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
#endif
#if USB_ENABLE_EP1
    sbrc    r20, 7
    rjmp    .Lep1_in
#endif

    lds     r20, ep0_chunks
    cpi     r20, 0
    breq    .Lsend_nak

    lds     r30, ep0_ptr
    lds     r31, ep0_ptr + 1
    ld      r18, Z+
    ld      r19, Z+

    rcall   .Ltx_tans
    out     LT0DATA, r19
    dec     r18
1:  out     WAITH, r16
    out     WAITL, r17
#ifdef CHANGELING_ALPHA_LITE
    sbis    LT0STAT, LCS_TXE_BIT
    rjmp    1b
#endif
    ld      r19, Z+
    out     LT0DATA, r19
    dec     r18
    brne    1b

    dec     r20
    sts     ep0_chunks, r20
    sts     ep0_ptr, r30
    sts     ep0_ptr + 1, r31
    rcall   .Ltx_rearm

    ldi     r24, USB_EVT_EP0_IN_MORE
    cpi     r20, 0
    brne    .Lret
    ldi     r24, USB_EVT_EP0_IN_DONE
#if USB_ENABLE_EP1
    rjmp    .Lret

.Lep1_in:
    lds     r18, ep1_in_len
    cpi     r18, 0
    breq    .Lsend_nak

    lds     r30, ep1_in_ptr
    lds     r31, ep1_in_ptr + 1
    ld      r19, Z+

    rcall   .Ltx_tans
    out     LT0DATA, r19
    dec     r18
1:  out     WAITH, r16
    out     WAITL, r17
#ifdef CHANGELING_ALPHA_LITE
    sbis    LT0STAT, LCS_TXE_BIT
    rjmp    1b
#endif
    ld      r19, Z+
    out     LT0DATA, r19
    dec     r18
    brne    1b

    sts     ep1_in_len, r17
    rcall   .Ltx_rearm
    ldi     r24, USB_EVT_EP1_IN_DONE
#endif

.Lret:
    pop     r19
    pop     r18
    ret
