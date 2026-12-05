/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * eth_10baset.h -- Shared 10BASE-T half-duplex Ethernet driver for Changeling-alpha.
 * Requires 60.000 MHz peripheral clock on Core 0 (Line Cell Pair 0 + hardware CRC-32).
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

#ifndef __ASSEMBLER__
#include <stdint.h>

extern uint8_t eth_frm[8 + ETH_BUF_SZ + 4];
#define eth_buf (eth_frm + 8)

uint16_t eth_rx_frame(void);
void eth_tx_bytes(const uint8_t *p, uint16_t n);
void eth_crc_feed(const uint8_t *p, uint16_t n);
uint16_t eth_csum_add(uint16_t s, const uint8_t *p, uint16_t n);
void eth_tx_frame(uint16_t m, uint16_t t_idle);

static inline void eth_crc_reset(uint8_t ctl) {
    CRCCTL = ctl;
    volatile uint8_t *p = &CRCVAL0;
    *p++ = 0xFFu;
    *p++ = 0xFFu;
    *p++ = 0xFFu;
    *p   = 0xFFu;
}

static inline void eth_init(void) {
    static const uint8_t cfg[] = {
        /* IEEE 802.3 CRC-32 (CRCLEN=31 enables fixed Ethernet CRC-32 on alpha-lite) */
        0x40u, 0x00u, 0x41u, 31u,
#ifndef CHANGELING_ALPHA_LITE
        0x42u, 0x20u, 0x43u, 0x83u, 0x44u, 0xB8u, 0x45u, 0xEDu,
        0x4Au, 0xE3u, 0x4Bu, 0x20u, 0x4Cu, 0xBBu, 0x4Du, 0xDEu,
#endif
        /* LC_T0: single-ended TD+ on ETH_TX_PIN (B=3, TWOPH, Manchester) */
        LC_T0 + LC_PIN,   LCP_OEM_ON,
        LC_T0 + LC_OUT,   (uint8_t)(LCO_OUTSEL(ETH_TX_PIN) | LCO_OUTEN),
        LC_T0 + LC_TIM,   LCT_TWOPH,
        LC_T0 + LC_B_REG, 3u,
        LC_T0 + LC_ENC,   LUT_ENC_MANCH,
        LC_T0 + LC_SH,    (uint8_t)(LCH_LEN(8) | LCH_LSBF),
        LC_T0 + LC_RUN,   LCR_EOPJ,
        LC_T0 + LC_CTRL,  (uint8_t)(LCC_EN | LCC_TXEN),
        /* LC_R0: RD+ on ETH_RX_PIN (UNIT=1, A=9, B=24, SFD=0xD5) */
        LC_R0 + LC_PIN,   (uint8_t)LCP_INSEL(ETH_RX_PIN),
        LC_R0 + LC_TIM,   (uint8_t)(LCT_EDGE_BOTH | LCT_ACC_WAIT | LCT_STOP_SAMPLE),
        LC_R0 + LC_A_REG, 9u,
        LC_R0 + LC_B_REG, 24u,
        LC_R0 + LC_DEC,   LUT_DEC_INVERT,
        LC_R0 + LC_SH,    (uint8_t)(LCH_LEN(8) | LCH_LSBF | LCH_MEN),
        LC_R0 + LC_MATCH, 0xD5u,
        LC_R0 + LC_RUN,   0u,
        LC_R0 + LC_EVM,   (uint8_t)(LCS_RXF | LCS_IDLE),
        LC_R0 + LC_CTRL,  (uint8_t)(LCC_EN | LCC_RXEN | LCC_UNIT),
#if ETH_NLP_OCR > 0
        OFF_OCRAL,        (uint8_t)(ETH_NLP_OCR),
        OFF_OCRAH,        (uint8_t)((ETH_NLP_OCR) >> 8),
        OFF_TCR,          (uint8_t)(TCR_RUN | TCR_CTC | TCR_PS(7)),
#endif
        0xFFu
    };

    uint8_t *f = eth_frm;
    for (uint8_t i = 0; i < 7u; i++) {
        *f++ = 0x55u;
        __asm__ __volatile__("" : "+e"(f));
    }
    *f = 0xD5u;

    for (const uint8_t *q = cfg; q[0] != 0xFFu; q += 2)
        _CF8(q[0]) = q[1];

#if ETH_NLP_OCR > 0
    timer_set(0u);
    IFRL = (uint8_t)EV_OCA;
#endif
}

static inline uint16_t eth_rx_poll(uint16_t *t_idle_out) {
    while (LR0STAT & LCS_RXF)
        (void)LR0DATA;
    LR0STAT = (uint8_t)(LCS_IDLE | LCS_OVR | LCS_MATCH | LCS_STUFF | LCS_EOP);
    eth_crc_reset((uint8_t)(CRC_EN | CRC_RIGHT | CRC_SRC_R0));

    uint16_t n = eth_rx_frame();
    *t_idle_out = time_now();

    uint8_t ovr = (uint8_t)(LR0STAT & LCS_OVR);
    uint8_t st  = CRCST;
    LR0STAT = LCS_IDLE;

    if (!ovr && (st & CRCST_EQF) && n >= 18u && n <= (uint16_t)ETH_BUF_SZ)
        return n;
    return 0u;
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_ETH_10BASET_H */
