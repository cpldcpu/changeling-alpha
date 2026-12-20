/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * changeling_lc.h -- Line Cell setup helper and protocol preset configurations.
 */

#ifndef CHANGELING_LC_H
#define CHANGELING_LC_H

#ifndef __ASSEMBLER__
#include <stdint.h>

#define LC_REG(cell, reg)   (*(volatile uint8_t *)(uint16_t)(CFG_BASE + (cell) + (reg)))
#define LC_BASE(cell)       ((volatile uint8_t *)(uint16_t)(CFG_BASE + (cell)))

/* Write registers 1..14 first, then LCCTRL (offset 0) last so EN activates complete config. */
static inline void lc_setup(uint8_t cell, const uint8_t *cfg) {
    uint8_t ctrl = cfg[0];
    uint8_t n = LC_NREG - 1;
    const uint8_t *src = cfg + 1;
    volatile uint8_t *dst = &LC_REG(cell, 1);
    uint8_t tmp;
    __asm__ __volatile__(
        "1:\tld   %0, %a1+\n\t"
        "st    %a2+, %0\n\t"
        "dec   %3\n\t"
        "brne  1b\n\t"
        "subi  %A2, 15\n\t"
        "st    %a2, %4"
        : "=&r"(tmp), "+z"(src), "+x"(dst), "+r"(n)
        : "r"(ctrl)
        : "memory"
    );
}

/* Reassign Line Cell pair ownership (bits [1:0]: bit 0 = pair 0, bit 1 = pair 1). */
static inline void lc_set_owner(uint8_t mask) {
    prot_write(REG_LCOWN, mask & 0x03u);
}

static inline uint8_t lc_get_owner(void) {
    return (*(const volatile uint8_t *)(uint16_t)REG_LCOWN) & 0x03u;
}

/* USB Low-Speed (1.5 Mbit/s) Receive Cell preset. cpb = peripheral clock cycles per bit (even >= 8). */
#define LC_USB_RX(dp, dm, cpb) { \
    LCC_EN | LCC_RXEN | LCC_HDX, \
    LCP_INSEL(dp), \
    0, \
    LCK_CSEL(dm) | LCK_BLEN, \
    LCT_EDGE_BOTH, \
    (uint8_t)((cpb) / 2), \
    (uint8_t)(cpb), \
    0, \
    LUT_DEC_NRZI, \
    0, \
    LCH_LEN(8) | LCH_LSBF | LCH_CSKIP | LCH_MEN, \
    0x80, \
    LCR_LIM(6) | LCR_REF_BOTHL, \
    LCS_RXF | LCS_EOP, \
    0 \
}

/* USB Low-Speed (1.5 Mbit/s) Transmit Cell preset (starts disabled until ANSWER triggers SYNC). */
#define LC_USB_TX(dp, dm, cpb) { \
    LCC_EN, \
    LCP_OEM_BUSY, \
    LCO_OUTSEL(dp) | LCO_OUTEN | LCO_NSEL(dm) | LCO_NEN, \
    0, \
    0, \
    1, \
    (uint8_t)(cpb), \
    1, \
    0, \
    LUT_ENC_NRZI, \
    LCH_LEN(8) | LCH_LSBF, \
    0, \
    LCR_LIM(6) | LCR_EOP | LCR_EOPJ, \
    LCS_TXE, \
    0 \
}

/* USB Full-Speed (12 Mbit/s) Receive Cell preset at 60 MHz (cpb=5, UNIT=1).
 * D+/D- are swapped relative to LS so idle (D-=0) matches LUT_DEC_NRZI and BLEN. */
#define LC_USB_FS_RX(dp, dm) { \
    LCC_EN | LCC_RXEN | LCC_UNIT | LCC_HDX, \
    LCP_INSEL(dm), \
    0, \
    LCK_CSEL(dp) | LCK_BLEN, \
    LCT_EDGE_BOTH, \
    5u, \
    10u, \
    0, \
    LUT_DEC_NRZI, \
    0, \
    LCH_LEN(8) | LCH_LSBF | LCH_CSKIP | LCH_MEN, \
    0x80u, \
    LCR_LIM(6) | LCR_REF_BOTHL, \
    LCS_RXF | LCS_EOP, \
    0 \
}

/* USB Full-Speed (12 Mbit/s) Transmit Cell preset at 60 MHz (cpb=5, starts IDLE with EOP+Active-J). */
#define LC_USB_FS_TX(dp, dm) { \
    LCC_EN, \
    LCP_OEM_BUSY, \
    LCO_OUTSEL(dm) | LCO_OUTEN | LCO_NSEL(dp) | LCO_NEN, \
    0, \
    0, \
    1u, \
    5u, \
    1u, \
    0, \
    LUT_ENC_NRZI, \
    LCH_LEN(8) | LCH_LSBF, \
    0, \
    LCR_LIM(6) | LCR_EOP | LCR_EOPJ, \
    LCS_TXE, \
    0 \
}

/* WS2812 800 kHz NRZ Compare-Mode Transmit Cell preset. */
#define LC_WS2812_TX(pin, t1h, tbit, t0h) { \
    LCC_EN | LCC_TXEN, \
    LCP_OEM_ON, \
    LCO_OUTSEL(pin) | LCO_OUTEN, \
    0, \
    0, \
    (uint8_t)(t1h), \
    (uint8_t)(tbit), \
    (uint8_t)(t0h), \
    0, \
    LUT_ENC_NRZ, \
    LCH_LEN(8) | LCH_CMP, \
    0, \
    0, \
    LCS_TXE, \
    0 \
}

/* UART 8N1 Transmit Cell preset (idle high, start+8 data LSB-first+stop). */
#define LC_UART_TX(pin, pre, b) { \
    (uint8_t)(LCC_EN | LCC_TXEN | LCC_PRE(pre)), \
    LCP_OEM_ON, \
    LCO_OUTSEL(pin) | LCO_OUTEN, \
    0, \
    0, \
    0, \
    (uint8_t)(b), \
    0, \
    0, \
    LUT_ENC_NRZ, \
    LCH_LEN(8) | LCH_LSBF | LCH_SS, \
    0, \
    LCR_IDLE, \
    LCS_TXE, \
    0 \
}

/* UART 8N1 Receive Cell preset (falling start edge, first sample A=1.5*B, bit B). */
#define LC_UART_RX(pin, pre, a, b) { \
    (uint8_t)(LCC_EN | LCC_RXEN | LCC_PRE(pre)), \
    LCP_INSEL(pin) | LCP_FILT_3, \
    0, \
    0, \
    LCT_EDGE_FALL | LCT_ACC_WAIT | LCT_STOP_FRAME, \
    (uint8_t)(a), \
    (uint8_t)(b), \
    0, \
    LUT_DEC_LEVEL, \
    0, \
    LCH_LEN(8) | LCH_LSBF, \
    0, \
    0, \
    LCS_RXF, \
    0 \
}

/* 10BASE-T Ethernet (10 Mbit/s Manchester @ 60 MHz, UNIT=1 dual-edge RX: A=9, B=24, SFD=0xD5). */
#define LC_ETH_RX(pin) { \
    LCC_EN | LCC_RXEN | LCC_UNIT, \
    LCP_INSEL(pin), \
    0, \
    0, \
    LCT_EDGE_BOTH | LCT_ACC_WAIT | LCT_STOP_SAMPLE, \
    9, \
    24, \
    0, \
    LUT_DEC_INVERT, \
    0, \
    LCH_LEN(8) | LCH_LSBF | LCH_MEN, \
    0xD5, \
    0, \
    LCS_RXF | LCS_IDLE, \
    0 \
}

/* 10BASE-T Ethernet (10 Mbit/s Manchester @ 60 MHz, single-ended TD+: B=3, TWOPH, 300 ns TP_IDL). */
#define LC_ETH_TX(pin) { \
    LCC_EN | LCC_TXEN, \
    LCP_OEM_ON, \
    LCO_OUTSEL(pin) | LCO_OUTEN, \
    0, \
    LCT_TWOPH, \
    0, \
    3, \
    0, \
    0, \
    LUT_ENC_MANCH, \
    LCH_LEN(8) | LCH_LSBF, \
    0, \
    LCR_EOPJ, \
    0, \
    0 \
}

/* Configure merged rlc_lite for full-duplex 8N1 UART (Pair 1 at 0x3F60..0x3F65). */
static inline void lc_lite_uart_init(uint8_t rx_pin, uint8_t tx_pin, uint8_t pre, uint8_t b) {
    LC_REG(LC_LITE, LL_SPI)  = 0u;
    LC_REG(LC_LITE, LL_LEN)  = 0u;
    LC_REG(LC_LITE, LL_PIN)  = (uint8_t)(LLP_OUTSEL(tx_pin) | LLP_INSEL(rx_pin));
    LC_REG(LC_LITE, LL_B)    = b;
    LC_REG(LC_LITE, LL_EVM)  = (uint8_t)(LLE_TXE | LLE_RXF);
    LC_REG(LC_LITE, LL_CTRL) = (uint8_t)(LLC_TXEN | LLC_RXEN | LLC_LSBF | LLC_IDLE | LLC_PRE(pre));
}

/* Configure merged rlc_lite for WS2812 compare-mode TX (Pair 1 at 0x3F60..0x3F65). */
static inline void lc_lite_ws2812_init(uint8_t pin, uint8_t t1h, uint8_t tbit, uint8_t t0h) {
    LC_REG(LC_LITE, LL_SPI)  = 0u;
    LC_REG(LC_LITE, LL_PIN)  = (uint8_t)LLP_OUTSEL(pin);
    LC_REG(LC_LITE, LL_B)    = tbit;
    LC_REG(LC_LITE, LL_A)    = t1h;
    LC_REG(LC_LITE, LL_C)    = t0h;
    LC_REG(LC_LITE, LL_EVM)  = LLE_TXE;
    LC_REG(LC_LITE, LL_CTRL) = (uint8_t)(LLC_TXEN | LLC_CMP);
}

/* Configure merged rlc_lite for synchronous SPI/SWD/JTAG master mode (Pair 1 at 0x3F60..0x3F67). */
static inline void lc_lite_spi_init(uint8_t clk_pin, uint8_t tx_pin, uint8_t rx_pin,
                                    uint8_t half_b, uint8_t ctrl_flags, uint8_t spi_flags) {
    LC_REG(LC_LITE, LL_PIN)  = (uint8_t)(LLP_OUTSEL(tx_pin) | LLP_INSEL(rx_pin));
    LC_REG(LC_LITE, LL_B)    = half_b;
    LC_REG(LC_LITE, LL_SPI)  = (uint8_t)(LLS_CLKSEL(clk_pin) | LLS_SPIEN | spi_flags);
    LC_REG(LC_LITE, LL_LEN)  = 0u;
    LC_REG(LC_LITE, LL_EVM)  = (uint8_t)(LLE_TXE | LLE_RXF);
    LC_REG(LC_LITE, LL_CTRL) = (uint8_t)(LLC_TXEN | LLC_RXEN | ctrl_flags);
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_LC_H */
