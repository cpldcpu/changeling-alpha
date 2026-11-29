/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared-SRAM IPC between Core 0 (10BASE-T MAC + ArtDmx data plane)
 * and Core 1 (ARP/ICMP/ArtPoll control plane + hardware WS2812 streamer).
 *
 * Shared 2 KiB SRAM map (0x0040..0x083F):
 *   0x0040..0x029B : eth_frm[604] (.noinit on Core 0)
 *   0x0340..0x03BF : Core 1 stack (grows down from 0x03BF; zero .data/.bss)
 *   0x03C0..0x07CB : struct ws_ipc (16 B header + 2 * 510 B GRB pixel banks = 1036 B)
 *   0x07CC..0x083F : Core 0 stack (grows down from 0x083F, 116 B headroom)
 */

#ifndef ETH_WS2812_IPC_H
#define ETH_WS2812_IPC_H

#include <stdint.h>

#define WS_MAX_LEDS     170u
#define WS_MAX_BYTES    (WS_MAX_LEDS * 3u)  /* 510 bytes (1 full DMX RGB universe) */

#define IPC_ADDR        0x03C0u
#define IPC_BANK_NONE   0xFFu

#define ETH_FRM_ADDR    0x0040u
#define ETH_BUF_ADDR    (ETH_FRM_ADDR + 8u)
#define ETH_BUF         ((uint8_t *)(uint16_t)ETH_BUF_ADDR)

#ifndef ETH_MAC0
#define ETH_MAC0        0x02u
#define ETH_MAC1        0xC0u
#define ETH_MAC2        0xFFu
#define ETH_MAC3        0xEEu
#define ETH_MAC4        0x00u
#define ETH_MAC5        0x03u
#endif

#ifndef ETH_IP0
#define ETH_IP0         192u
#define ETH_IP1         168u
#define ETH_IP2         4u
#define ETH_IP3         2u
#endif

#ifndef ARTNET_PORT
#define ARTNET_PORT     6454u               /* 0x1936 */
#endif

#ifndef ARTNET_UNIVERSE
#define ARTNET_UNIVERSE 0u                  /* 15-bit Port-Address (Net[14:8]:SubUni[7:0]) */
#endif

struct ws_ipc {
    volatile uint8_t  c1_ready;             /* +0:  0xA5 once Core 1 initializes LC_T1 */
    volatile uint8_t  frame_seq;            /* +1:  Incremented by Core 0 per ArtDmx frame */
    volatile uint8_t  latest_bank;          /* +2:  0 or 1: most recently completed bank */
    volatile uint8_t  busy_bank;            /* +3:  0, 1, or 0xFF: bank currently shifted by Core 1 */
    volatile uint8_t  write_bank;           /* +4:  0, 1, or 0xFF: bank currently written by Core 0 */
    volatile uint8_t  rx_ready;             /* +5:  1 = Core 0 handed eth_buf to Core 1; 0 = done */
    volatile uint16_t len[2];               /* +6:  Byte length in each pixel bank (<= 510) */
    volatile uint16_t rx_len;               /* +10: Body length (n - 4, excl. FCS) for Core 1 */
    volatile uint16_t tx_len;               /* +12: Reply length (0 = no reply) set by Core 1 */
    volatile uint16_t reserved;             /* +14: Padding to 16-byte header */
    volatile uint8_t  bank[2][WS_MAX_BYTES];/* +16: GRB wire-order pixel buffers */
};

#define IPC ((struct ws_ipc *)(uint16_t)IPC_ADDR)

#endif /* ETH_WS2812_IPC_H */
