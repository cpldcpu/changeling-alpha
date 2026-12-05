/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- Basic CAN 2.0A (250 kbit/s) Node for Changeling-alpha and Changeling-alpha-lite.
 *
 * Pinout (wired-AND open-drain CAN bus via an external transceiver):
 *   uio[0] : CAN_TX (open-drain REG_ODE = 0x01, recessive=1)
 *   uio[1] : CAN_RX (bus sense input)
 *
 * Hardware offloads on Pair 0 + Timer/CRC (60 MHz periph -> PRE=1 -> 30 MHz cell clock):
 *   - Bit timing: B = 120 (4.000 us/bit = 250 kbit/s), sample A = 90 (RX) / 120-90=30 (TX monitor)
 *   - Edge resynchronization on LC_R0 (LCT_EDGE_BOTH)
 *   - ISO 11898 5-bit bit-stuffing/destuffing in hardware (LCR_LIM(5) | LCR_RMODE)
 *   - Double-buffered TX frame LEN & LCX_NOSTUFF for glitch-free multi-bit streaming + EOF
 *   - TX sample-point bus monitor (LCP_MON | LCP_MSEL) latching ACK_SLOT via LT0STAT.LCS_ARB
 *   - Hardware CRC-15 (poly 0x4599, CRCLEN=14) fed directly by RX/TX line-cell strobes
 */

#include <changeling.h>

#define CAN_TX_PIN      0u
#define CAN_RX_PIN      1u
#define CAN_TX_MASK     (1u << CAN_TX_PIN)
#define CAN_RX_MASK     (1u << CAN_RX_PIN)

static void put_hex4(uint8_t v) {
    v &= 0x0Fu;
    mbx_putc((char)(v < 10u ? (uint8_t)('0' + v) : (uint8_t)('A' + v - 10u)));
}

static void put_hex8(uint8_t v) {
    put_hex4(v >> 4);
    put_hex4(v);
}

static void put_hex12(uint16_t v) {
    put_hex4((uint8_t)(v >> 8));
    put_hex8((uint8_t)v);
}

static void can_crc_init(uint8_t ctl) {
    CRCCTL   = 0u;
    CRCLEN   = 14u;
    CRCPOLY0 = 0x99u;
    CRCPOLY1 = 0x45u;
    CRCPOLY2 = 0u;
    CRCPOLY3 = 0u;
    CRCVAL0  = 0u;
    CRCVAL1  = 0u;
    CRCREF0  = 0u;
    CRCREF1  = 0u;
    CRCCTL   = ctl;
}

static uint8_t can_rx_bit(void) {
    while (!(LR0STAT & LCS_RXF)) {}
    return LR0DATA & 1u;
}

static uint16_t can_rx_bits(uint8_t n) {
    uint16_t v = 0u;
    while (n--)
        v = (uint16_t)((v << 1) | can_rx_bit());
    return v;
}

static void can_tx_chunk(uint8_t val, uint8_t len, uint8_t x) {
    while (!(LT0STAT & LCS_TXE)) {}
    LC_REG(LC_T0, LC_SH) = (uint8_t)LCH_LEN(len);
    LC_REG(LC_T0, LC_X)  = x;
    LT0DATA = val;
}

static uint8_t can_tx_frame(uint16_t id, uint8_t dlc, const uint8_t *data) {
    can_crc_init(CRC_EN | CRC_SRC_T0);
    LC_REG(LC_T0, LC_CTRL) = LCC_EN | LCC_TXEN | LCC_PRE(1);

    /* SOF(0) + ID[10:8] (4b) + ID[7:0] (8b), split at final payload bit so CRC latches right on TXE. */
    can_tx_chunk((uint8_t)((id >> 8) & 0x07u), 4u, 0u);
    can_tx_chunk((uint8_t)id, 8u, 0u);

    if (dlc == 0u) {
        can_tx_chunk(0u, 6u, 0u);
        can_tx_chunk(0u, 1u, 0u);
    } else {
        can_tx_chunk((uint8_t)(dlc & 0x0Fu), 7u, 0u);
        for (uint8_t i = 0u; i < (uint8_t)(dlc - 1u); i++)
            can_tx_chunk(data[i], 8u, 0u);
        can_tx_chunk((uint8_t)(data[dlc - 1u] >> 1), 7u, 0u);
        can_tx_chunk((uint8_t)(data[dlc - 1u] & 1u), 1u, 0u);
    }

    /* Wait for final payload bit to load into TX shifter so its CRC update latches. */
    while (!(LT0STAT & LCS_TXE)) {}
    __asm__ __volatile__("nop");
    uint16_t crc = (uint16_t)CRCVAL0 | ((uint16_t)(CRCVAL1 & 0x7Fu) << 8);
    CRCCTL = 0u;

    can_tx_chunk((uint8_t)(crc >> 8), 7u, 0u);
    can_tx_chunk((uint8_t)crc, 8u, 0u);

    /* Double-buffered LCX_NOSTUFF preserves any trailing CRC stuff bit before switching off stuffing. */
    while (!(LT0STAT & LCS_TXE)) {}
    LT0STAT = LCS_ARB;
    can_tx_chunk(0x07u, 3u, LCX_NOSTUFF);   /* CRC_DEL(1), ACK_SLOT(1), ACK_DEL(1) */
    can_tx_chunk(0x7Fu, 7u, LCX_NOSTUFF);   /* 7x EOF(1) */

    while (LT0STAT & LCS_BUSY) {}
    uint8_t ack = (LT0STAT & LCS_ARB) ? 1u : 0u;
    LC_REG(LC_T0, LC_CTRL) = 0u;
    return ack;
}

static uint8_t can_rx_frame(uint16_t *id_out, uint8_t *dlc_out, uint8_t *data) {
    while (!(PINR & CAN_RX_MASK)) {}
    LC_REG(LC_R0, LC_CTRL) = 0u;
    LR0STAT = LCS_STUFF | LCS_OVR | LCS_IDLE | LCS_EOP;
    can_crc_init(CRC_EN | CRC_SRC_R0);
    LC_REG(LC_R0, LC_CTRL) = LCC_EN | LCC_RXEN | LCC_PRE(1);

    while (can_rx_bit() != 0u) {} /* Wait for SOF (0) */

    uint16_t id = can_rx_bits(11u);
    (void)can_rx_bits(3u);        /* RTR, IDE, r0 */
    uint8_t dlc = (uint8_t)can_rx_bits(4u);
    if (dlc > 8u)
        dlc = 8u;

    for (uint8_t i = 0u; i < dlc; i++)
        data[i] = (uint8_t)can_rx_bits(8u);

    (void)can_rx_bits(15u);
    uint8_t st = LR0STAT;
    uint8_t crc_nz = (uint8_t)(CRCVAL0 | (CRCVAL1 & 0x7Fu));
    CRCCTL = 0u;
    LC_REG(LC_R0, LC_CTRL) = 0u;

    if ((st & LCS_STUFF) || crc_nz != 0u) {
        /* Wait past CRC_DEL + ACK + EOF so next frame wait sees clean bus */
        delay_after(2400u);
        wait_for(EV_DLY);
        return 0u;
    }

    /* LCS_RXF fires at 75% of CRC bit 14; wait ~4.33 us (260 ticks) to reach ACK_SLOT start. */
    delay_after(260u);
    wait_for(EV_DLY);
    PORT &= (uint8_t)~CAN_TX_MASK;
    delay_after(220u);
    wait_for(EV_DLY);
    PORT |= CAN_TX_MASK;

    *id_out  = id;
    *dlc_out = dlc;
    return 1u;
}

int main(void) {
    static const uint8_t cfg_r0[LC_NREG] = {
        0u,
        LCP_INSEL(CAN_RX_PIN) | LCP_FILT_3,
        0u, 0u,
        LCT_EDGE_BOTH,
        90u, 120u, 0u,
        LUT_DEC_LEVEL, 0u,
        LCH_LEN(1),
        0u,
        LCR_LIM(5) | LCR_RMODE,
        0u, 0u
    };
    static const uint8_t cfg_t0[LC_NREG] = {
        0u,
        (uint8_t)(LCP_MSEL(CAN_RX_PIN) | LCP_MON | LCP_OEM_ON),
        LCO_OUTSEL(CAN_TX_PIN) | LCO_OUTEN,
        0u, 0u,
        30u, 120u, 0u,      /* A=30 -> sample at 120-30=90 ticks (75%) */
        0u, LUT_ENC_NRZ,
        LCH_LEN(8),
        0u,
        LCR_LIM(5) | LCR_RMODE | LCR_IDLE,
        0u, 0u
    };

    clk_use_ext(1u, 0u);

    ODE  = CAN_TX_MASK;
    PORT = CAN_TX_MASK;
    DDR  = CAN_TX_MASK;

    lc_setup(LC_R0, cfg_r0);
    lc_setup(LC_T0, cfg_t0);

    mbx_puts("CAN READY\n");

    uint16_t id = 0u;
    uint8_t  dlc = 0u;
    uint8_t  buf[8];

    for (;;) {
        if (!can_rx_frame(&id, &dlc, buf)) {
            mbx_puts("RX ERR\n");
            continue;
        }
        mbx_puts("RX ");
        put_hex12(id);
        mbx_putc(' ');
        put_hex4(dlc);
        for (uint8_t i = 0u; i < dlc; i++) {
            mbx_putc(' ');
            put_hex8(buf[i]);
            buf[i] = (uint8_t)~buf[i];
        }
        mbx_putc('\n');

        /* Wait across ACK_DEL (1) + EOF (7) + IFS (3) = 11 bits (~44 us = 2640 ticks). */
        delay_after(2640u);
        wait_for(EV_DLY);

        uint16_t tx_id = (uint16_t)((id + 1u) & 0x7FFu);
        uint8_t ack = can_tx_frame(tx_id, dlc, buf);
        mbx_puts("TX ");
        put_hex12(tx_id);
        mbx_puts(ack ? " ACK\n" : " NACK\n");
    }
}
