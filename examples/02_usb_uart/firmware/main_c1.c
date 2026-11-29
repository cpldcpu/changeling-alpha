/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c1.c -- Core 1 firmware for 02_usb_uart (Full-duplex UART + RX USB packetizer)
 * Owns Line Cell Pair 1 (uio[2]=UART_RX, uio[3]=UART_TX) at 12.000 MHz peripheral clock.
 */

#include <changeling.h>
#include "ipc.h"

#define RX_RING_SZ  64u
#define RX_RING_MSK (RX_RING_SZ - 1u)

struct baud_cfg {
    uint8_t pre;
    uint8_t b;
};

/* Exact <= 0.16% dividers at 12.000 MHz peripheral clock; A = B + B/2 (1.5 bit times). */
static const struct baud_cfg baud_tbl[BAUD_COUNT] = {
    { 3, 156 },     /* 0:    9600 bps (1248 cyc) */
    { 2, 156 },     /* 1:   19200 bps ( 624 cyc) */
    { 1, 156 },     /* 2:   38400 bps ( 312 cyc) */
    { 1, 104 },     /* 3:   57600 bps ( 208 cyc) */
    { 0, 104 },     /* 4:  115200 bps ( 104 cyc) */
    { 0,  48 },     /* 5:  250000 bps (  48 cyc) */
    { 0,  24 },     /* 6:  500000 bps (  24 cyc) */
    { 0,  12 },     /* 7: 1000000 bps (  12 cyc) */
};

static const uint8_t cfg_uart_t1[LC_NREG] = LC_UART_TX(3, 0, 104);
static const uint8_t cfg_uart_r1[LC_NREG] = LC_UART_RX(2, 0, 156, 104);

static uint8_t rx_ring[RX_RING_SZ];
static uint8_t rx_head, rx_tail;

static void uart_apply_baud(uint8_t id) {
    struct baud_cfg c = baud_tbl[id & 7u];
    uint8_t a = (uint8_t)(c.b + (c.b >> 1));
    uint8_t pre = LCC_EN | LCC_PRE(c.pre);

    /* Wait for active TX frame to finish, reset cells cleanly, update prescaler & dividers */
    while (LT1STAT & LCS_BUSY) {}
    LC_REG(LC_T1, LC_CTRL)  = pre;
    LC_REG(LC_T1, LC_B_REG) = c.b;
    LC_REG(LC_T1, LC_CTRL)  = (uint8_t)(pre | LCC_TXEN);

    LC_REG(LC_R1, LC_CTRL)  = pre;
    LC_REG(LC_R1, LC_A_REG) = a;
    LC_REG(LC_R1, LC_B_REG) = c.b;
    LC_REG(LC_R1, LC_CTRL)  = (uint8_t)(pre | LCC_RXEN);
}

static uint16_t usb_crc16_buf(const volatile uint8_t *p, uint8_t len) {
    uint16_t crc = 0xFFFFu;
    for (uint8_t i = 0; i < len; i++) {
        crc ^= p[i];
        for (uint8_t b = 0; b < 8; b++)
            crc = (crc & 1u) ? ((crc >> 1) ^ 0xA001u) : (crc >> 1);
    }
    return (uint16_t)~crc;
}

int main(void) {
    lc_setup(LC_T1, cfg_uart_t1);
    lc_setup(LC_R1, cfg_uart_r1);
    uint8_t cur_seq = 0;
    IPC->baud_ack   = 0;
    IPC->rx_ovr     = 0;
    IPC->c1_ready   = 0xA5u;

    for (;;) {
        /* 1. Drain UART RX FIFO into local ring buffer */
        uint8_t st = LR1STAT;
        if (st & LCS_OVR) {
            LR1STAT = LCS_OVR;
            IPC->rx_ovr++;
        }
        if (st & LCS_RXF) {
            uint8_t ch = LR1DATA;
            if ((uint8_t)(rx_head - rx_tail) < RX_RING_SZ) {
                rx_ring[rx_head & RX_RING_MSK] = ch;
                rx_head++;
            } else {
                IPC->rx_ovr++;
            }
        }

        /* 2. Feed UART TX from Core 0 -> Core 1 IPC ring buffer */
        if ((LT1STAT & LCS_TXE) && (IPC->tx_tail != IPC->tx_head)) {
            uint8_t t = IPC->tx_tail;
            LT1DATA = IPC->tx_buf[t & UART_TX_MASK];
            IPC->tx_tail = (uint8_t)(t + 1u);
        }

        /* 3. Packetize buffered UART RX bytes (1..8 B + CRC16) when Core 0 IN slot is free */
        if (!IPC->rx_ready) {
            uint8_t avail = (uint8_t)(rx_head - rx_tail);
            if (avail) {
                uint8_t n = (avail > 8u) ? 8u : avail;
                for (uint8_t i = 0; i < n; i++) {
                    IPC->rx_pkt[1u + i] = rx_ring[rx_tail & RX_RING_MSK];
                    rx_tail++;
                }
                uint16_t crc = usb_crc16_buf(&IPC->rx_pkt[1], n);
                IPC->rx_pkt[1u + n] = (uint8_t)(crc & 0xFFu);
                IPC->rx_pkt[2u + n] = (uint8_t)(crc >> 8);
                IPC->rx_ready = (uint8_t)(n + 3u);
            }
        }

        /* 4. Handle dynamic baud rate changes requested over USB EP0 */
        if (IPC->baud_seq != cur_seq) {
            cur_seq = IPC->baud_seq;
            uart_apply_baud(IPC->baud_id);
            IPC->baud_ack = cur_seq;
        }
    }
}
