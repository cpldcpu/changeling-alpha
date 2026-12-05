/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * usb_fs.S -- Shared USB Full-Speed (12.000 Mbit/s) device engine for Changeling-alpha
 * at 60.000 MHz peripheral clock (CDIV=1 / 30 MHz core or CDIV=0 / 60 MHz core).
 * Zero SLEEP instructions in hot loops; pipelined token decode overlaps wire bytes.
 */

#include "usb_fs.h"

    .section .bss
    .global usb_addr, ep0_in_len, ep0_in_ptr, ep1_in_len, ep1_in_ptr
    .global ep1_out_ok, ep1_out_pid, usb_dlen, usb_data
usb_addr:     .space 1
ep0_in_len:   .space 1
ep0_in_ptr:   .space 2
ep1_in_len:   .space 1
ep1_in_ptr:   .space 2
ep1_out_ok:   .space 1
ep1_out_pid:  .space 1
usb_dlen:     .space 1
usb_data:     .space 68
#if USB_FS_EP1_OUT_PTR
    .global ep1_out_ptr
ep1_out_ptr:  .space 2
#endif
#if USB_FS_IN_CRC
    .global ep0_in_pid, ep1_in_pid
ep0_in_pid:   .space 1
ep1_in_pid:   .space 1
#endif

    .text
    .global usb_fs_poll

; Switch CRC unit to USB token CRC5 mode (poly 0x0014, init 0x001F). Clobbers r16, Z.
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
    ldi     r30, lo8(REG_CRCREF0)
    ldi     r16, 0x06
    st      Z+, r16
    st      Z, r17
    ret

; Wait LT0 BUSY == 0 (LCR_EOPJ drives 2b SE0 + 1b Active-J), clear TXEN, preload SYNC (LCC_HDX re-arms RX0).
.Ltx_rearm_fast:
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
    ldi     r30, lo8(REG_LC_T0)
    ldi     r31, hi8(REG_LC_T0)
    ldi     r24, LCC_EN
1:  sbic    LT0STAT, LCS_BUSY_BIT
    rjmp    1b
    st      Z, r24                  ; LC_T0.TXEN = 0 (keep EN=1, OEM_BUSY Hi-Z)
    ldi     r16, 0x80
    out     LT0DATA, r16            ; Preload 0x80 SYNC byte
    ret

; Wait EOP on an ignored packet (SOF, wrong addr, bad CRC, runt), drain FIFO, clear LCS_EOP, restart poll.
.Ldrop_to_eop:
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    in      r16, LR0DATA
    sbrs    r23, LCS_EOP_BIT
    rjmp    .Ldrop_to_eop
.Ldrop_eop_done:
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    in      r16, LR0DATA
    sbrc    r23, LCS_RXF_BIT
    rjmp    .Ldrop_eop_done
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
    rjmp    .Lpoll_loop

usb_fs_poll:
    push    r18
    push    r19
    lds     r18, usb_addr

.Lpoll_loop:
    rcall   .Lcrc_tok_init

.Lwait_b0:
    in      r23, LR0STAT
    sbrs    r23, LCS_RXF_BIT
    rjmp    .Lwait_b0_eop
    in      r21, LR0DATA            ; Byte 0 = PID
    cpi     r21, USB_PID_IN
    brne    1f
    rjmp    .Ltok_in
1:  cpi     r21, USB_PID_SETUP
    breq    .Ltok_setup
    cpi     r21, USB_PID_OUT
    breq    .Ltok_out
    rjmp    .Ldrop_to_eop
.Lwait_b0_eop:
    sbrs    r23, LCS_EOP_BIT
    rjmp    .Lwait_b0
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
    rjmp    .Lpoll_loop

; ---------------- SETUP / OUT token pipelined path ----------------
.Ltok_setup:
.Ltok_out:
    ; Wait Byte 1 (ADDR | EP0)
2:  in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    rjmp    3f
    sbrc    r23, LCS_EOP_BIT
    rjmp    .Ldrop_eop_done
    rjmp    2b
3:  in      r20, LR0DATA
    mov     r16, r20
    andi    r16, 0x7F
    cp      r16, r18
    breq    4f
    rjmp    .Ldrop_to_eop
4:

    ; Decode endpoint and select expected DATA PID / response PID / event code (r21) while Byte 2 shifts in
    cpi     r21, USB_PID_SETUP
    brne    .Lout_ep_chk
    sbrc    r20, 7
    rjmp    .Ldrop_to_eop
    ldi     r22, USB_PID_DATA0
    ldi     r21, USB_EVT_EP0_SETUP
    ldi     r19, USB_PID_ACK
    rjmp    .Ldat_wait_b2

.Lout_ep_chk:
    sbrc    r20, 7
    rjmp    .Lout_ep1
    ldi     r22, USB_PID_DATA1      ; EP0 OUT status stage = DATA1
    ldi     r21, USB_EVT_EP0_OUT
    ldi     r19, USB_PID_ACK
    rjmp    .Ldat_wait_b2

.Lout_ep1:
    lds     r16, ep1_out_ok
    cpi     r16, 0
    breq    .Lout_ep1_nak
    lds     r22, ep1_out_pid
    ldi     r21, USB_EVT_EP1_OUT
    ldi     r19, USB_PID_ACK
    rjmp    .Ldat_wait_b2
.Lout_ep1_nak:
    ldi     r19, USB_PID_NAK

.Ldat_wait_b2:
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    rjmp    1f
    sbrc    r23, LCS_EOP_BIT
    rjmp    .Ldrop_eop_done
    rjmp    .Ldat_wait_b2
1:  in      r16, LR0DATA            ; Byte 2 = EP[3:1] | CRC5
    andi    r16, 0x07
    breq    2f
    rjmp    .Ldrop_to_eop
2:  in      r16, CRCST
    sbrs    r16, 7
    rjmp    .Ldrop_eop_done

    ; Switch CRC unit to Data CRC-16 mode immediately during token SE0 (no rcall overhead)
    ldi     r30, lo8(REG_CRCLEN)
    ldi     r31, hi8(REG_CRCLEN)
    ldi     r16, 15
    st      Z+, r16
    ldi     r16, 0x01
    st      Z+, r16
    ldi     r16, 0xA0
    st      Z+, r16
    ldi     r30, lo8(REG_CRCVAL0)
    ldi     r16, 0xFF
    st      Z+, r16
    st      Z+, r16
    ldi     r30, lo8(REG_CRCREF0)
    ldi     r16, 0x01
    st      Z+, r16
    ldi     r16, 0xB0
    st      Z, r16

1:  sbis    LR0STAT, LCS_EOP_BIT
    rjmp    1b
    ldi     r16, LCS_EOP
    out     LR0STAT, r16

    ; Preload Z = REG_LC_T0, r25 = LCC_EN|LCC_TXEN, X = usb_data before DATA loop
    ldi     r30, lo8(REG_LC_T0)
    ldi     r31, hi8(REG_LC_T0)
    ldi     r25, LCC_EN | LCC_TXEN
    cpi     r19, USB_PID_NAK
    breq    .Lrx_dat_nak
    ldi     r26, lo8(usb_data)
    ldi     r27, hi8(usb_data)
#if USB_FS_EP1_OUT_PTR
    cpi     r21, USB_EVT_EP1_OUT    ; EP1 OUT: store [PID, data, CRC16] at ep1_out_ptr instead
    brne    1f
    lds     r26, ep1_out_ptr
    lds     r27, ep1_out_ptr + 1
1:  ldi     r24, 68                 ; bytes that may still be stored
#else
    ldi     r24, lo8(usb_data + 68)
#endif
.Lrx_dat_loop:
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    rjmp    .Lrx_dat_byte
    sbrs    r23, LCS_EOP_BIT
    rjmp    .Lrx_dat_loop
    in      r16, CRCST
    sbrs    r16, 7
    rjmp    .Ldrop_eop_done
#if USB_FS_EP1_OUT_PTR
    ldi     r16, 68
    sub     r16, r24
    sts     usb_dlen, r16
    sub     r26, r16                ; X = first byte stored (PID)
    sbc     r27, r17
    ld      r16, X
#else
    lds     r16, usb_data           ; Verify expected DATA0/DATA1 PID (LCH_CSKIP skipped PID in CRC)
#endif
    cp      r16, r22
    breq    .Ldat_send_hs
    rjmp    .Ldrop_eop_done

.Ldat_send_hs:
    st      Z, r25                  ; Start SYNC TX immediately (LCC_HDX blanks LC_R0)

1:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    1b
    out     LT0DATA, r19            ; Send ACK or NAK

#if !USB_FS_EP1_OUT_PTR
    subi    r26, lo8(usb_data)
    sts     usb_dlen, r26
#endif
    rcall   .Ltx_rearm_fast

    cpi     r19, USB_PID_NAK
    brne    1f
#if USB_RET_ON_NAK
    ldi     r24, USB_EVT_NAK
    rjmp    .Lret
#else
    rjmp    .Lpoll_loop
#endif
1:  mov     r24, r21
    rjmp    .Lret

.Lrx_dat_byte:
    in      r16, LR0DATA
#if USB_FS_EP1_OUT_PTR
    cpi     r24, 0
    breq    .Lrx_dat_loop
    dec     r24
#else
    cp      r26, r24
    brcc    .Lrx_dat_loop
#endif
    st      X+, r16
    rjmp    .Lrx_dat_loop

.Lrx_dat_nak:
    in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    in      r22, LR0DATA
    sbrs    r23, LCS_EOP_BIT
    rjmp    .Lrx_dat_nak
    ldi     r16, 3                  ; wait like the ACK path (CRC + PID checks): at least 2 bit times after
1:  dec     r16                     ; the SE0 of the host's EOP, which the host follows with 1 bit of J
    brne    1b
    rjmp    .Ldat_send_hs

; ---------------- IN token pipelined path ----------------
.Ltok_in:
    ; Wait Byte 1 (ADDR | EP0)
1:  in      r23, LR0STAT
    sbrc    r23, LCS_RXF_BIT
    rjmp    2f
    sbrc    r23, LCS_EOP_BIT
    rjmp    .Ldrop_eop_done
    rjmp    1b
2:  in      r20, LR0DATA
    mov     r16, r20
    andi    r16, 0x7F
    cp      r16, r18
    breq    3f
    rjmp    .Ldrop_to_eop
3:

    ; Pre-fetch EP0 or EP1 TX buffer pointer/length while Byte 2 shifts in
    sbrc    r20, 7
    rjmp    .Lin_prep_ep1
    lds     r22, ep0_in_len
    lds     r30, ep0_in_ptr
    lds     r31, ep0_in_ptr + 1
#if USB_FS_IN_CRC
    lds     r21, ep0_in_pid
#endif
    rjmp    .Lin_wait_b2
.Lin_prep_ep1:
    lds     r22, ep1_in_len
    lds     r30, ep1_in_ptr
    lds     r31, ep1_in_ptr + 1
#if USB_FS_IN_CRC
    lds     r21, ep1_in_pid
#endif

.Lin_wait_b2:
    in      r23, LR0STAT
    sbrs    r23, LCS_RXF_BIT
    rjmp    .Lin_wait_b2
    in      r16, LR0DATA            ; Byte 2 = EP[3:1] | CRC5
    andi    r16, 0x07
    breq    1f
    rjmp    .Ldrop_to_eop
1:  in      r16, CRCST              ; EQF latched 1 sys cyc after Byte 2 RXF
    sbrs    r16, 7
    rjmp    .Ldrop_to_eop
    ldi     r26, lo8(REG_LC_T0)
    ldi     r27, hi8(REG_LC_T0)
    ldi     r25, LCC_EN | LCC_TXEN
2:  sbis    LR0STAT, LCS_EOP_BIT
    rjmp    2b
    st      X, r25                  ; Start SYNC TX immediately (LCC_HDX blanks LC_R0)

    cpi     r22, 0
    breq    .Lin_send_nak
    cpi     r22, USB_EP0_STALL
    brne    .Lin_stream_data

    ; EP0 STALL queued -> auto-clear ep0_in_len and return STALL handshake
    sts     ep0_in_len, r17
    ldi     r19, USB_PID_STALL
    rjmp    .Lin_send_hs

.Lin_send_nak:
    ldi     r19, USB_PID_NAK

.Lin_send_hs:
    ; Send NAK or STALL, reset CRC5 while SYNC+PID shifts out
1:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    1b
    out     LT0DATA, r19
    rcall   .Lcrc_tok_init
    rcall   .Ltx_rearm_fast
#if USB_RET_ON_NAK
    cpi     r19, USB_PID_NAK
    breq    1f
    rjmp    .Lwait_b0
1:  ldi     r24, USB_EVT_NAK
    rjmp    .Lret
#else
    rjmp    .Lwait_b0
#endif

.Lin_stream_data:
#if USB_FS_IN_CRC
    ; Send PID r21, then r22 - 1 data bytes from Z through the CRC unit, then the CRC16 it computed
1:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    1b
    out     LT0DATA, r21
    ldi     r26, lo8(REG_CRCCTL)    ; data CRC16 from software while SYNC + PID shift out
    ldi     r27, hi8(REG_CRCCTL)
    ldi     r16, CRC_EN | CRC_RIGHT | CRC_SRC_SW
    st      X+, r16
    ldi     r16, 15
    st      X+, r16
    ldi     r16, 0x01
    st      X+, r16
    ldi     r16, 0xA0
    st      X, r16
    ldi     r26, lo8(REG_CRCVAL0)
    ldi     r16, 0xFF
    st      X+, r16
    st      X, r16
    dec     r22
    breq    3f
2:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    2b
    ld      r19, Z+
    out     LT0DATA, r19
    out     CRCIN, r19
    dec     r22
    brne    2b
3:  ldi     r26, lo8(REG_CRCCTL)
4:  ld      r16, X
    sbrc    r16, 1                  ; CRC_BUSY
    rjmp    4b
    ldi     r26, lo8(REG_CRCVAL0)
    ld      r19, X+
    com     r19
5:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    5b
    out     LT0DATA, r19
    ld      r19, X
    com     r19
6:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    6b
    out     LT0DATA, r19
#else
    ; Stream r22 bytes (PID + up to 64 B data + 2 B CRC16) at 8 core cyc/byte (wire = 20 cyc/byte)
1:  sbis    LT0STAT, LCS_TXE_BIT
    rjmp    1b
    ld      r19, Z+
    out     LT0DATA, r19
    dec     r22
    brne    1b
#endif

    rcall   .Ltx_rearm_fast

    ; Wait host ACK PID (while keeping epX_in_len valid in case of retry)
1:  in      r23, LR0STAT
    sbrs    r23, LCS_RXF_BIT
    rjmp    .Lin_ack_chk_eop
    in      r21, LR0DATA
    cpi     r21, USB_PID_ACK
    breq    2f
    rjmp    .Ldrop_to_eop
    ; Drain ACK EOP
2:  in      r23, LR0STAT
    sbrs    r23, LCS_EOP_BIT
    rjmp    2b
    ldi     r16, LCS_EOP
    out     LR0STAT, r16

    sbrc    r20, 7
    rjmp    .Lin_done_ep1
    sts     ep0_in_len, r17
    ldi     r24, USB_EVT_EP0_IN_DONE
    rjmp    .Lret
.Lin_done_ep1:
    sts     ep1_in_len, r17
    ldi     r24, USB_EVT_EP1_IN_DONE
    rjmp    .Lret

.Lin_ack_chk_eop:
    sbrs    r23, LCS_EOP_BIT
    rjmp    1b
    ldi     r16, LCS_EOP
    out     LR0STAT, r16
    rjmp    .Lpoll_loop

.Lret:
    pop     r19
    pop     r18
    ret

; void usb_fs_copy_crc16(uint8_t *dst, const uint8_t *src, uint8_t len)
; Copies src[0..len-1] to dst[0..len-1], computes USB CRC-16, writes ~CRC16 to dst[len..len+1].
    .global usb_fs_copy_crc16
usb_fs_copy_crc16:
    ldi     r30, lo8(REG_CRCCTL)
    ldi     r31, hi8(REG_CRCCTL)
    ldi     r16, CRC_EN | CRC_RIGHT | CRC_SRC_SW
    st      Z+, r16
    ldi     r16, 15
    st      Z+, r16
    ldi     r16, 0x01
    st      Z+, r16
    ldi     r16, 0xA0
    st      Z+, r16
    ldi     r30, lo8(REG_CRCVAL0)
    ldi     r16, 0xFF
    st      Z+, r16
    st      Z, r16

    mov     r26, r24
    mov     r27, r25
    mov     r30, r22
    mov     r31, r23
    cpi     r20, 0
    breq    2f
1:  ld      r16, Z+
    st      X+, r16
    out     CRCIN, r16
    dec     r20
    brne    1b

2:  ldi     r30, lo8(REG_CRCCTL)
    ldi     r31, hi8(REG_CRCCTL)
3:  ld      r16, Z
    sbrc    r16, 1
    rjmp    3b
    ldi     r30, lo8(REG_CRCVAL0)
    ld      r16, Z+
    com     r16
    st      X+, r16
    ld      r16, Z
    com     r16
    st      X+, r16
    ret
