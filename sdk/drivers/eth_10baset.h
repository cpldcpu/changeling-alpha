/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * eth_10baset.h -- Shared 10BASE-T half-duplex Ethernet driver for Changeling-alpha.
 * Requires 60.000 MHz peripheral clock and 30.000 MHz core clock (CLKCDIV=1; one line cell pair + one CRC unit + Timer 0 for NLPs).
 *
 * Configuration macros (may be passed via -D or changeling.mk):
 *   ETH_PAIR          line cell pair: 0 = LC_R0/LC_T0 (default), 1 = LC_R1/LC_T1 (alpha)
 *   ETH_CRC_UNIT      CRC unit: 0 = CRCCTL.. / CRCIN (default), 1 = CRC1CTL.. / CRC1IN (alpha)
 *   ETH_TX_PIN        TD+ uio pin index (default 0)
 *   ETH_RX_PIN        RD+ uio pin index (default 1)
 *   ETH_BUF_SZ        size of eth_frm's frame body (default 592)
 *   ETH_NLP_OCR       Timer 0 period of the Normal Link Pulses in 128-cycle steps (0 = no NLPs)
 *   ETH_RX_ABORT_SW   -1 (default) or 0..3: eth_rx_into() returns 0 while no frame has started and
 *                     software event SWn (IFRH bit 4+n, set by the other core with sbi) is set
 */

#ifndef CHANGELING_ETH_10BASET_H
#define CHANGELING_ETH_10BASET_H

#include <changeling.h>

#ifndef ETH_BUF_SZ
#define ETH_BUF_SZ      592
#endif

#ifndef ETH_IFG_CYC
#define ETH_IFG_CYC     640
#endif

#ifndef ETH_IDLE_HOLD
#define ETH_IDLE_HOLD   8
#endif

#ifndef ETH_NLP_OCR
#define ETH_NLP_OCR     7500
#endif

#ifndef ETH_TX_PIN
#define ETH_TX_PIN      0
#endif

#ifndef ETH_RX_PIN
#define ETH_RX_PIN      1
#endif

#ifndef ETH_PAIR
#define ETH_PAIR        0
#endif

#ifndef ETH_CRC_UNIT
#define ETH_CRC_UNIT    0
#endif

#ifndef ETH_RX_ABORT_SW
#define ETH_RX_ABORT_SW (-1)
#endif

#if ETH_PAIR == 0
#define ETH_LC_R        LC_R0
#define ETH_LC_T        LC_T0
#define ETH_IO_LRSTAT   REG_LR0STAT
#define ETH_IO_LRDATA   REG_LR0DATA
#define ETH_IO_LTSTAT   REG_LT0STAT
#define ETH_IO_LTDATA   REG_LT0DATA
#define ETH_CRC_SRC     CRC_SRC_R0
#else
#define ETH_LC_R        LC_R1
#define ETH_LC_T        LC_T1
#define ETH_IO_LRSTAT   REG_LR1STAT
#define ETH_IO_LRDATA   REG_LR1DATA
#define ETH_IO_LTSTAT   REG_LT1STAT
#define ETH_IO_LTDATA   REG_LT1DATA
#define ETH_CRC_SRC     CRC_SRC_R1
#endif

#if ETH_CRC_UNIT == 0
#define ETH_OFF_CRC     OFF_CRCCTL          /* CTL +0, LEN +1, VAL0..3 +6..+9 */
#define ETH_IO_CRCIN    REG_CRCIN
#define ETH_IO_CRCST    REG_CRCST
#else
#define ETH_OFF_CRC     OFF_CRC1CTL
#define ETH_IO_CRCIN    REG_CRC1IN
#define ETH_IO_CRCST    REG_CRC1ST
#endif
#define ETH_REG_CRCCTL  (CFG_BASE + ETH_OFF_CRC)
#define ETH_REG_CRCVAL0 (CFG_BASE + ETH_OFF_CRC + 6)
#define ETH_REG_LC_T    (CFG_BASE + ETH_LC_T)

#ifndef __ASSEMBLER__
#include <stdint.h>

#define ETH_LRSTAT      _IO8(ETH_IO_LRSTAT)
#define ETH_LRDATA      _IO8(ETH_IO_LRDATA)
#define ETH_CRCST       _IO8(ETH_IO_CRCST)

extern uint8_t eth_frm[8 + ETH_BUF_SZ + 4];
#define eth_buf (eth_frm + 8)

uint16_t eth_rx_frame(void);
uint16_t eth_rx_into(uint8_t *buf, uint16_t max);
void eth_tx_bytes(const uint8_t *p, uint16_t n);
void eth_crc_feed(const uint8_t *p, uint16_t n);
uint16_t eth_csum_add(uint16_t s, const uint8_t *p, uint16_t n);
void eth_tx_frame(uint16_t m, uint16_t t_idle);
void eth_tx_from(uint8_t *frm, uint16_t m, uint16_t t_idle);

static inline void eth_crc_reset(uint8_t ctl) {
    _CF8(ETH_OFF_CRC) = ctl;
    volatile uint8_t *p = &_CF8(ETH_OFF_CRC + 6);
    *p++ = 0xFFu;
    *p++ = 0xFFu;
    *p++ = 0xFFu;
    *p   = 0xFFu;
}

/* Fill the 7 preamble bytes and the SFD in front of a frame buffer (frm[0..7]). */
static inline void eth_preamble(uint8_t *f) {
    for (uint8_t i = 0; i < 7u; i++) {
        *f++ = 0x55u;
        __asm__ __volatile__("" : "+e"(f));
    }
    *f = 0xD5u;
}

static inline void eth_init(void) {
    static const uint8_t cfg[] = {
        /* IEEE 802.3 CRC-32 (CRCLEN >= 16 selects the fixed Ethernet CRC-32) */
        ETH_OFF_CRC,        0x00u,
        ETH_OFF_CRC + 1,    31u,
        /* TX cell: single-ended TD+ on ETH_TX_PIN (B=3, TWOPH, Manchester) */
        ETH_LC_T + LC_PIN,   LCP_OEM_ON,
        ETH_LC_T + LC_OUT,   (uint8_t)(LCO_OUTSEL(ETH_TX_PIN) | LCO_OUTEN),
        ETH_LC_T + LC_TIM,   LCT_TWOPH,
        ETH_LC_T + LC_B_REG, 3u,
        ETH_LC_T + LC_ENC,   LUT_ENC_MANCH,
        ETH_LC_T + LC_SH,    (uint8_t)(LCH_LEN(8) | LCH_LSBF),
        ETH_LC_T + LC_RUN,   LCR_EOPJ,
        ETH_LC_T + LC_CTRL,  (uint8_t)(LCC_EN | LCC_TXEN),
        /* RX cell: RD+ on ETH_RX_PIN (UNIT=1, A=9, B=24, SFD=0xD5) */
        ETH_LC_R + LC_PIN,   (uint8_t)LCP_INSEL(ETH_RX_PIN),
        ETH_LC_R + LC_TIM,   (uint8_t)(LCT_EDGE_BOTH | LCT_ACC_WAIT | LCT_STOP_SAMPLE),
        ETH_LC_R + LC_A_REG, 9u,
        ETH_LC_R + LC_B_REG, 24u,
        ETH_LC_R + LC_DEC,   LUT_DEC_INVERT,
        ETH_LC_R + LC_SH,    (uint8_t)(LCH_LEN(8) | LCH_LSBF | LCH_MEN),
        ETH_LC_R + LC_MATCH, 0xD5u,
        ETH_LC_R + LC_RUN,   0u,
        ETH_LC_R + LC_EVM,   (uint8_t)(LCS_RXF | LCS_IDLE),
        ETH_LC_R + LC_CTRL,  (uint8_t)(LCC_EN | LCC_RXEN | LCC_UNIT),
#if ETH_NLP_OCR > 0
        OFF_OCRAL,        (uint8_t)(ETH_NLP_OCR),
        OFF_OCRAH,        (uint8_t)((ETH_NLP_OCR) >> 8),
        OFF_TCR,          (uint8_t)(TCR_RUN | TCR_CTC | TCR_PS(7)),
#endif
        0xFFu
    };

    eth_preamble(eth_frm);

    for (const uint8_t *q = cfg; q[0] != 0xFFu; q += 2)
        _CF8(q[0]) = q[1];

#if ETH_NLP_OCR > 0
    timer_set(0u);
    IFRL = (uint8_t)EV_OCA;
#endif
}

/* Drain the RX cell, clear its flags and restart the CRC on the received bytes. */
static inline void eth_rx_start(void) {
    while (ETH_LRSTAT & LCS_RXF)
        (void)ETH_LRDATA;
    ETH_LRSTAT = (uint8_t)(LCS_IDLE | LCS_OVR | LCS_MATCH | LCS_STUFF | LCS_EOP);
    eth_crc_reset((uint8_t)(CRC_EN | CRC_RIGHT | ETH_CRC_SRC));
}

/* n bytes received (frame + FCS): n if the FCS is good, nothing overflowed and 18 <= n <= max, else 0. */
static inline uint16_t eth_rx_check(uint16_t n, uint16_t max) {
    uint8_t ovr = (uint8_t)(ETH_LRSTAT & LCS_OVR);
    uint8_t st  = ETH_CRCST;
    ETH_LRSTAT = LCS_IDLE;

    if (!ovr && (st & CRCST_EQF) && n >= 18u && n <= max)
        return n;
    return 0u;
}

static inline uint16_t eth_rx_poll(uint16_t *t_idle_out) {
    eth_rx_start();
    uint16_t n = eth_rx_frame();
    *t_idle_out = time_now();
    return eth_rx_check(n, (uint16_t)ETH_BUF_SZ);
}

/* The same into buf (frame body, without preamble) with at most max bytes stored; max = 0 discards. */
static inline uint16_t eth_rx_poll_into(uint8_t *buf, uint16_t max, uint16_t *t_idle_out) {
    eth_rx_start();
    uint16_t n = eth_rx_into(buf, max);
    *t_idle_out = time_now();
    return eth_rx_check(n, max);
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_ETH_10BASET_H */
