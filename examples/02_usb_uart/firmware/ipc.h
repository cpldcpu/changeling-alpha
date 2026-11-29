/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared-SRAM lock-free IPC region between Core 0 (USB) and Core 1 (UART).
 *
 * Memory layout in shared 2 KiB SRAM (0x0040..0x083F):
 *   0x0040..0x02FF : Core 0 globals (.bss) & stack (grows down from 0x083F)
 *   0x0300..0x035F : struct uart_ipc (placed well below Core 1 stack top 0x043F)
 *   0x0440..0x04FF : Core 1 globals (.bss)
 */

#ifndef USB_UART_IPC_H
#define USB_UART_IPC_H

#include <stdint.h>

#define USB_UART_VID    0x1209u
#define USB_UART_PID    0xC002u

#define UART_TX_RING_SZ 64u
#define UART_TX_MASK    (UART_TX_RING_SZ - 1u)

#define IPC_ADDR        0x0300u

enum {
    BAUD_9600    = 0,
    BAUD_19200   = 1,
    BAUD_38400   = 2,
    BAUD_57600   = 3,
    BAUD_115200  = 4,
    BAUD_250000  = 5,
    BAUD_500000  = 6,
    BAUD_1000000 = 7,
    BAUD_COUNT   = 8
};

struct uart_ipc {
    volatile uint8_t c1_ready;      /* +0: Core 1 sets 0xA5 after initializing UART */
    volatile uint8_t baud_id;       /* +1: Requested baud index (0..7) */
    volatile uint8_t baud_seq;      /* +2: Incremented by Core 0 on line-coding change */
    volatile uint8_t baud_ack;      /* +3: Written by Core 1 once UART reconfigured */
    volatile uint8_t tx_head;       /* +4: Core 0 write index (USB EP1 OUT -> UART TX) */
    volatile uint8_t tx_tail;       /* +5: Core 1 read index */
    volatile uint8_t rx_ready;      /* +6: Non-zero = wire length (4..11) of rx_pkt[] */
    volatile uint8_t rx_ovr;        /* +7: Sticky Core 1 UART RX overrun counter */
    volatile uint8_t rx_pkt[11];    /* +8..18: [PID, 1..8 payload bytes, crc_lo, crc_hi] */
    volatile uint8_t tx_buf[UART_TX_RING_SZ]; /* +19..82: Core 0 -> Core 1 ring buffer */
};

#define IPC ((struct uart_ipc *)(uint16_t)IPC_ADDR)

#endif /* USB_UART_IPC_H */
