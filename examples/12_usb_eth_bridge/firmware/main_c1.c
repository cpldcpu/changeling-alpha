/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c1.c -- Core 1 firmware for 12_usb_eth_bridge: 10BASE-T MAC.
 * Owns Line Cell Pair 1 (TD+ on uio[2], RD+ on uio[3]), CRC unit 1 and Timer 0 (Normal Link Pulses).
 * Frames for the host (packet filter of the CDC-ECM interface) are received into RXB and handed to Core 0
 * without their FCS. Frames from the host in TXB are padded to 60 bytes and sent with the FCS.
 */

#include <changeling.h>
#include <eth_10baset.h>
#include "ipc.h"

static const uint8_t host_mac[6] = {
    BRIDGE_MAC0, BRIDGE_MAC1, BRIDGE_MAC2, BRIDGE_MAC3, BRIDGE_MAC4, BRIDGE_MAC5
};

/* 1 if the host wants the frame starting at f (destination address and packet filter). */
static uint8_t wanted(const uint8_t *f) {
    uint8_t pf = IPC->filter;
    if (pf & PF_PROMISCUOUS)
        return 1u;
    if (f[0] & 1u) {
        uint8_t i = 0u;
        while (i < 6u && f[i] == 0xFFu)
            i++;
        if (i == 6u)
            return pf & PF_BROADCAST;
        return pf & (PF_ALL_MULTI | PF_MULTICAST);
    }
    return (pf & PF_DIRECTED) && !memcmp(f, host_mac, 6u);
}

static void wake_clear(void) {
    __asm__ __volatile__("cbi %0, %1" :: "I"(REG_IFRH), "I"(IFRH_SW0 + SW_WAKE));
}

int main(void) {
    uint16_t t_idle;

    eth_preamble(TXB);
    eth_init();
    IPC->c1_ready = 0xA5u;

    t_idle = time_now();
    for (;;) {
        wake_clear();                   /* clear first, then look at the flags: no wake-up gets lost */

        if (IPC->tx_ready) {
            uint16_t m = IPC->tx_len;
            if (m < 60u) {
                memset(TXB + 8u + m, 0, (uint8_t)(60u - m));
                m = 60u;
            }
            eth_tx_from(TXB, m, t_idle);
            IPC->tx_frames++;
            IPC->tx_ready = 0u;
        }

        if (!IPC->rx_ready) {
            uint16_t n = eth_rx_poll_into(RXB, FRAME_MAX + 4u, &t_idle);
            if (n && wanted(RXB)) {
                IPC->rx_len = n - 4u;   /* without the FCS */
                IPC->rx_frames++;
                IPC->rx_ready = 1u;
            }
        } else {
            /* RXB still being read by the host: receive nothing, but keep sending link pulses */
            eth_rx_start();
            uint16_t n = eth_rx_into(RXB, 0u);
            t_idle = time_now();
            ETH_LRSTAT = LCS_IDLE;
            if (n)
                IPC->rx_lost++;
        }
    }
}
