/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * eth_10baset.S -- Cycle-exact 10BASE-T byte loops + idle NLP generator for Changeling-alpha (60 MHz).
 * Uses only caller-saved registers (r20..r27, r30..r31) and assumes r17 == 0 (crt0 __zero_reg__).
 * Line cell pair and CRC unit: ETH_PAIR, ETH_CRC_UNIT (eth_10baset.h).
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
1:      sbis    ETH_IO_LTSTAT, LCS_TXE_BIT
        rjmp    1b
        ld      r20, Z+
        out     ETH_IO_LTDATA, r20
        subi    r22, 1
        sbci    r23, 0
        brne    1b
        ret

/* void eth_crc_feed(const uint8_t *p, uint16_t n) -- n >= 1 */
        .global eth_crc_feed
eth_crc_feed:
        mov     r30, r24
        mov     r31, r25
1:      ld      r20, Z+
        out     ETH_IO_CRCIN, r20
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

/* uint16_t eth_rx_frame(void) -- eth_rx_into(eth_frm + 8, ETH_BUF_SZ).
 * uint16_t eth_rx_into(uint8_t *buf, uint16_t max) -- polls the RX cell and returns the number of bytes of
 * the next frame (FCS included), of which the first max are stored at buf. Emits a ~100 ns NLP on the TX
 * cell when EV_OCA fires while completely idle (0 bytes received). With ETH_RX_ABORT_SW >= 0 it returns 0
 * while idle and software event SWn is set. */
        .global eth_rx_frame
eth_rx_frame:
        ldi     r24, lo8(eth_frm + 8)
        ldi     r25, hi8(eth_frm + 8)
        ldi     r22, lo8(ETH_BUF_SZ)
        ldi     r23, hi8(ETH_BUF_SZ)
        .global eth_rx_into
eth_rx_into:
        mov     r26, r24
        mov     r27, r25
        ldi     r24, 0
        ldi     r25, 0
.Lrx_poll:
        in      r20, ETH_IO_LRSTAT
        sbrc    r20, LCS_RXF_BIT
        rjmp    .Lrx_byte
        sbrs    r20, 4                  /* LCS_IDLE */
        rjmp    .Lrx_check_nlp
        mov     r21, r24
        or      r21, r25
        brne    .Lrx_done
        ldi     r20, LCS_IDLE
        out     ETH_IO_LRSTAT, r20
.Lrx_check_nlp:
        mov     r21, r24
        or      r21, r25
        brne    .Lrx_poll               /* Never inject NLP while receiving a frame */
#if ETH_RX_ABORT_SW >= 0
        sbic    IFRH, 4 + ETH_RX_ABORT_SW
        ret                             /* idle and SWn set: return 0 */
#endif
#if ETH_NLP_OCR > 0
        sbis    IFRL, 2                 /* EV_OCA */
        rjmp    .Lrx_poll
        sbi     IFRL, 2                 /* W1C EV_OCA */
        ldi     r30, lo8(ETH_REG_LC_T + LC_RUN)
        ldi     r31, hi8(ETH_REG_LC_T + LC_RUN)
        ldi     r20, (LCR_IDLE | LCR_EOPJ)
        ldi     r21, LCR_EOPJ
        st      Z, r20
        .rept   ETH_NLP_NOPS
        nop
        .endr
        st      Z, r21                  /* Clear LCR_IDLE, keep LCR_EOPJ (~6 sys cyc = 100 ns) */
#endif
        rjmp    .Lrx_poll
.Lrx_done:
        ret
.Lrx_byte:
        in      r21, ETH_IO_LRDATA
        cp      r24, r22
        cpc     r25, r23
        brsh    .Lrx_skip_store
        st      X+, r21
.Lrx_skip_store:
        subi    r24, -1
        sbci    r25, -1
        rjmp    .Lrx_poll

/* void eth_tx_frame(uint16_t m, uint16_t t_idle) -- eth_tx_from(eth_frm, m, t_idle).
 * void eth_tx_from(uint8_t *frm, uint16_t m, uint16_t t_idle) -- frm[0..7] = preamble + SFD, frame body
 * (m bytes) at frm + 8: append FCS, wait IFG after t_idle, TX, wait until sent, reset NLP timer. */
        .global eth_tx_frame
eth_tx_frame:
        mov     r20, r22
        mov     r21, r23
        mov     r22, r24
        mov     r23, r25
        ldi     r24, lo8(eth_frm)
        ldi     r25, hi8(eth_frm)
        .global eth_tx_from
eth_tx_from:
        push    r18
        push    r19
        push    r28
        push    r29
        mov     r18, r22
        mov     r19, r23
        mov     r28, r20
        mov     r29, r21
        subi    r24, lo8(-8)            /* r24:r25 = frame body (kept by eth_crc_feed) */
        sbci    r25, hi8(-8)

        ldi     r30, lo8(ETH_REG_CRCCTL)
        ldi     r31, hi8(ETH_REG_CRCCTL)
        ldi     r20, (CRC_EN | CRC_RIGHT | CRC_SRC_SW)
        st      Z, r20
        ldi     r30, lo8(ETH_REG_CRCVAL0)
        ldi     r31, hi8(ETH_REG_CRCVAL0)
        ldi     r20, 0xFF
        st      Z+, r20
        st      Z+, r20
        st      Z+, r20
        st      Z, r20

        mov     r22, r18
        mov     r23, r19
        rcall   eth_crc_feed

        ldi     r30, lo8(ETH_REG_CRCCTL)
        ldi     r31, hi8(ETH_REG_CRCCTL)
1:      ld      r20, Z
        andi    r20, CRC_BUSY
        brne    1b

        mov     r26, r24
        mov     r27, r25
        add     r26, r18
        adc     r27, r19
        ldi     r30, lo8(ETH_REG_CRCVAL0)
        ldi     r31, hi8(ETH_REG_CRCVAL0)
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

        subi    r24, 8
        sbci    r25, 0
        mov     r22, r18
        mov     r23, r19
        subi    r22, lo8(-12)
        sbci    r23, hi8(-12)
        rcall   eth_tx_bytes

4:      sbic    ETH_IO_LTSTAT, LCS_BUSY_BIT
        rjmp    4b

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
