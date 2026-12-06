/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared-SRAM IPC between Core 0 (10BASE-T MAC + ArtDmx data plane)
 * and Core 1 (ARP/ICMP/ArtPoll control plane + hardware WS2812 streamer).
 *
 * Shared 4 KiB SRAM map (0x0040..0x103F, alpha only):
 *   0x0040..0x004B : Core 0 eth_frm (.noinit, ETH_BUF_SZ = 0, unused)
 *   0x0050..0x0063 : struct ws_ipc (in 0x0040..0x00BF for single-word LDS/STS: -mabsdata)
 *   0x0070..0x01FF : Core 0 stack (grows down from 0x01FF)
 *   0x0200..0x03BF : Core 1 stack (grows down from 0x03BF; zero .data/.bss)
 *   0x03C0..0x061F : RX_SLOT0 (8 B preamble/SFD + 592 B Ethernet body + 4 B FCS + 4 B pad = 608 B)
 *   0x0620..0x087F : RX_SLOT1 (608 B)
 *   0x0880..0x0ADF : RX_SLOT2 (608 B)
 *   0x0AE0..0x0D3F : CTRL_FRM (dedicated control-plane ARP/ICMP/ArtPoll frame buffer, 608 B)
 */

#ifndef ETH_WS2812_IPC_H
#define ETH_WS2812_IPC_H

#include <stdint.h>

#define WS_MAX_LEDS     170u
#define WS_MAX_BYTES    (WS_MAX_LEDS * 3u)  /* 510 bytes (1 full DMX RGB universe) */

#define IPC_ADDR        0x0050u
#define IPC_BANK_NONE   0xFFu

#define RX_SLOT_STRIDE  608u
#define RX_SLOT0_ADDR   0x03C0u
#define RX_SLOT1_ADDR   (RX_SLOT0_ADDR + RX_SLOT_STRIDE)    /* 0x0620 */
#define RX_SLOT2_ADDR   (RX_SLOT1_ADDR + RX_SLOT_STRIDE)    /* 0x0880 */
#define CTRL_FRM_ADDR   0x0AE0u
#define ETH_BUF_ADDR    (CTRL_FRM_ADDR + 8u)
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
    volatile uint8_t  latest_bank;          /* +2:  0..2 or 0xFF: most recently received ArtDmx slot */
    volatile uint8_t  busy_bank;            /* +3:  0..2 or 0xFF: slot currently shifted by Core 1 */
    volatile uint8_t  rx_ready;             /* +4:  1 = Core 0 handed ctrl_buf to Core 1; 0 = done */
    volatile uint8_t  pad0;                 /* +5:  Alignment */
    volatile uint16_t len[3];               /* +6:  DMX byte length in each slot (<= 510) */
    volatile uint16_t rx_len;               /* +12: Body length (n - 4, excl. FCS) for Core 1 */
    volatile uint16_t tx_len;               /* +14: Reply length (0 = no reply) set by Core 1 */
};

#define IPC ((struct ws_ipc *)(uint16_t)IPC_ADDR)

#endif /* ETH_WS2812_IPC_H */
