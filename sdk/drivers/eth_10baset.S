/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * eth_10baset.S -- Cycle-exact 10BASE-T byte loops + idle NLP generator for Changeling-alpha (60 MHz).
 * Uses only caller-saved registers (r20..r27, r30..r31) and assumes r17 == 0 (crt0 __zero_reg__).
 */

#include <eth_10baset.h>

#ifndef ETH_NLP_NOPS
#ifdef CHANGELING_ALPHA_LITE
#define ETH_NLP_NOPS    1
#else
#define ETH_NLP_NOPS    4
#endif
#endif

        .section .noinit, "aw", @nobits
        .global eth_frm
eth_frm:
        .space  (8 + ETH_BUF_SZ + 4)

        .text

/* void eth_tx_bytes(const uint8_t *p, uint16_t n) -- n >= 2 (preamble+SFD+frame+FCS) */
        .global eth_tx_bytes
eth_tx_bytes:
        mov     r30, r24
        mov     r31, r25
1:      sbis    LT0STAT, LCS_TXE_BIT
        rjmp    1b
        ld      r20, Z+
        out     LT0DATA, r20
        subi    r22, 1
        sbci    r23, 0
2:      sbis    LT0STAT, LCS_TXE_BIT
        rjmp    2b
        ldi     r26, lo8(REG_LC_T0 + LC_RUN)
        ldi     r27, hi8(REG_LC_T0 + LC_RUN)
        ldi     r21, LCR_IDLE
        st      X, r21
        rjmp    4f
3:      sbis    LT0STAT, LCS_TXE_BIT
        rjmp    3b
4:      ld      r20, Z+
        out     LT0DATA, r20
        subi    r22, 1
        sbci    r23, 0
        brne    3b
        ret

/* void eth_crc_feed(const uint8_t *p, uint16_t n) -- n >= 1 */
        .global eth_crc_feed
eth_crc_feed:
        mov     r30, r24
        mov     r31, r25
1:      ld      r20, Z+
#ifdef CHANGELING_ALPHA_LITE
2:      in      r21, CRCST
        sbrc    r21, 5
        rjmp    2b
#endif
        out     CRCIN, r20
        subi    r22, 1
        sbci    r23, 0
        brne    1b
        ret

/* uint16_t eth_csum_add(uint16_t s, const uint8_t *p, uint16_t n) */
        .global eth_csum_add
eth_csum_add:
        mov     r30, r22
        mov     r31, r23
1:      cpi     r20, 2
        cpc     r21, r17
        brlo    2f
        ld      r23, Z+
        ld      r22, Z+
        add     r24, r22
        adc     r25, r23
        adc     r24, r17
        adc     r25, r17
        subi    r20, 2
        sbci    r21, 0
        rjmp    1b
2:      sbrs    r20, 0
        ret
        ld      r23, Z
        add     r25, r23
        adc     r24, r17
        adc     r25, r17
        ret

/* uint16_t eth_rx_frame(void) -- polls LR0STAT, stores up to ETH_BUF_SZ bytes at eth_frm+8,
 * emits a ~100 ns NLP on LC_T0 when EV_OCA fires while completely idle (0 bytes received). */
        .global eth_rx_frame
eth_rx_frame:
        ldi     r26, lo8(eth_frm + 8)
        ldi     r27, hi8(eth_frm + 8)
        ldi     r24, 0
        ldi     r25, 0
.Lrx_poll:
        in      r20, LR0STAT
        sbrc    r20, LCS_RXF_BIT
        rjmp    .Lrx_byte
        sbrs    r20, 4                  /* LCS_IDLE */
        rjmp    .Lrx_check_nlp
        mov     r21, r24
        or      r21, r25
        brne    .Lrx_done
        ldi     r20, LCS_IDLE
        out     LR0STAT, r20
.Lrx_check_nlp:
#if ETH_NLP_OCR > 0
        mov     r21, r24
        or      r21, r25
        brne    .Lrx_poll               /* Never inject NLP while receiving a frame */
        sbis    IFRL, 2                 /* EV_OCA */
        rjmp    .Lrx_poll
        sbi     IFRL, 2                 /* W1C EV_OCA */
        ldi     r26, lo8(REG_LC_T0 + LC_RUN)
        ldi     r27, hi8(REG_LC_T0 + LC_RUN)
        ldi     r20, LCR_IDLE
        st      X, r20
        .rept   ETH_NLP_NOPS
        nop
        .endr
        st      X, r17                  /* Clear LCR_IDLE (~6 sys cyc = 100 ns) */
        ldi     r26, lo8(eth_frm + 8)
        ldi     r27, hi8(eth_frm + 8)
#endif
        rjmp    .Lrx_poll
.Lrx_done:
        ret
.Lrx_byte:
        in      r21, LR0DATA
        cpi     r24, lo8(ETH_BUF_SZ)
        ldi     r23, hi8(ETH_BUF_SZ)
        cpc     r25, r23
        brsh    .Lrx_skip_store
        st      X+, r21
.Lrx_skip_store:
        subi    r24, -1
        sbci    r25, -1
        rjmp    .Lrx_poll

/* void eth_tx_frame(uint16_t m, uint16_t t_idle) -- append FCS, wait IFG, TX, hold idle, reset NLP */
        .global eth_tx_frame
eth_tx_frame:
        push    r18
        push    r19
        push    r28
        push    r29
        mov     r18, r24
        mov     r19, r25
        mov     r28, r22
        mov     r29, r23

        ldi     r30, lo8(REG_CRCCTL)
        ldi     r31, hi8(REG_CRCCTL)
        ldi     r20, (CRC_EN | CRC_RIGHT | CRC_SRC_SW)
        st      Z, r20
        ldi     r30, lo8(REG_CRCVAL0)
        ldi     r31, hi8(REG_CRCVAL0)
        ldi     r20, 0xFF
        st      Z+, r20
        st      Z+, r20
        st      Z+, r20
        st      Z, r20

        ldi     r24, lo8(eth_frm + 8)
        ldi     r25, hi8(eth_frm + 8)
        mov     r22, r18
        mov     r23, r19
        rcall   eth_crc_feed

        ldi     r30, lo8(REG_CRCCTL)
        ldi     r31, hi8(REG_CRCCTL)
1:      ld      r20, Z
        andi    r20, CRC_BUSY
        brne    1b

        ldi     r26, lo8(eth_frm + 8)
        ldi     r27, hi8(eth_frm + 8)
        add     r26, r18
        adc     r27, r19
        ldi     r30, lo8(REG_CRCVAL0)
        ldi     r31, hi8(REG_CRCVAL0)
        ldi     r21, 4
2:      ld      r20, Z+
        com     r20
        st      X+, r20
        dec     r21
        brne    2b

3:      in      r20, DLYL
        in      r21, DLYH
        sub     r20, r28
        sbc     r21, r29
        cpi     r20, lo8(ETH_IFG_CYC)
        ldi     r22, hi8(ETH_IFG_CYC)
        cpc     r21, r22
        brlo    3b

        ldi     r24, lo8(eth_frm)
        ldi     r25, hi8(eth_frm)
        mov     r22, r18
        mov     r23, r19
        subi    r22, lo8(-12)
        sbci    r23, hi8(-12)
        rcall   eth_tx_bytes

4:      sbic    LT0STAT, LCS_BUSY_BIT
        rjmp    4b

        in      r22, DLYL
5:      in      r20, DLYL
        sub     r20, r22
        cpi     r20, ETH_IDLE_HOLD
        brlo    5b
        ldi     r30, lo8(REG_LC_T0 + LC_RUN)
        ldi     r31, hi8(REG_LC_T0 + LC_RUN)
        st      Z, r17

#if ETH_NLP_OCR > 0
        out     TCNTH, r17
        out     TCNTL, r17
        sbi     IFRL, 2
#endif
        pop     r29
        pop     r28
        pop     r19
        pop     r18
        ret
