/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- Core 0 firmware for 03_eth_ws2812 (Data Plane + 10BASE-T MAC):
 * Owns Pair 0 (LC_R0/LC_T0 + CRC-32 + NLP) at 60 MHz. Processes ArtDmx directly
 * into the inactive WS2812 pixel bank (RGB -> GRB) and delegates control frames
 * (ARP, ICMP Ping, ArtPoll) to Core 1 via shared SRAM.
 */

#include <changeling.h>
#include <eth_10baset.h>
#include "ipc.h"

static const uint8_t mymac[6] = {
    ETH_MAC0, ETH_MAC1, ETH_MAC2, ETH_MAC3, ETH_MAC4, ETH_MAC5
};
static const uint8_t bcmac[6] = { 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu };
static const uint8_t myip[4]  = { ETH_IP0, ETH_IP1, ETH_IP2, ETH_IP3 };
static const uint8_t art_id[8]= { 'A', 'r', 't', '-', 'N', 'e', 't', 0 };

static void __attribute__((noinline)) zero(uint8_t *d, uint8_t n) {
    while (n--)
        *d++ = 0u;
}

static uint8_t __attribute__((noinline)) eq(const uint8_t *a, const uint8_t *b, uint8_t n) {
    while (n--) {
        if (*a++ != *b++)
            return 0u;
    }
    return 1u;
}

/* Returns 1 if the valid FCS frame is ArtDmx (handled directly, even wrong universe), 0 to delegate. */
static uint8_t try_fast_artdmx(uint16_t m) {
    if (m < 60u || eth_buf[12] != 0x08u || eth_buf[13] != 0x00u)
        return 0u;
    if (eth_buf[14] != 0x45u || (eth_buf[20] & 0x3Fu) || eth_buf[21] || eth_buf[23] != 17u)
        return 0u;

    uint16_t tot = ((uint16_t)eth_buf[16] << 8) | eth_buf[17];
    if (tot < 46u || (uint16_t)(tot + 14u) > m)
        return 0u;

    if (eth_buf[36] != (uint8_t)(ARTNET_PORT >> 8) || eth_buf[37] != (uint8_t)ARTNET_PORT)
        return 0u;

    uint16_t ulen = ((uint16_t)eth_buf[38] << 8) | eth_buf[39];
    if (ulen < 26u || (uint16_t)(34u + ulen) > (uint16_t)(14u + tot))
        return 0u;

    if (eth_buf[50] != 0x00u || eth_buf[51] != 0x50u || !eq(eth_buf + 42, art_id, 8u))
        return 0u;

    if (!((eq(eth_buf, mymac, 6u) && eq(eth_buf + 30, myip, 4u)) ||
          (eq(eth_buf, bcmac, 6u) &&
           (eq(eth_buf + 30, bcmac, 4u) ||
            (eq(eth_buf + 30, myip, 3u) && eth_buf[33] == 0xFFu)))))
        return 0u;

    /* Confirmed ArtDmx frame: consume directly (ignore mismatched universe without bothering Core 1) */
    if (eth_buf[56] == (uint8_t)(ARTNET_UNIVERSE & 0xFFu) &&
        eth_buf[57] == (uint8_t)((ARTNET_UNIVERSE >> 8) & 0x7Fu)) {
        uint16_t dmx_len = ((uint16_t)eth_buf[58] << 8) | eth_buf[59];
        uint16_t avail   = (uint16_t)(ulen - 26u);
        if (dmx_len > avail)
            dmx_len = avail;
        if (dmx_len > WS_MAX_BYTES)
            dmx_len = WS_MAX_BYTES;

        struct ws_ipc *ipc = IPC;
        lock_take(0);
        uint8_t dst = (ipc->busy_bank == 0u) ? 1u : 0u;
        ipc->write_bank = dst;
        lock_release(0);

        const uint8_t *src = eth_buf + 60;
        uint8_t *base = (uint8_t *)(dst ? ipc->bank[1] : ipc->bank[0]);
        uint8_t *out  = base;
        uint16_t rem  = dmx_len;
        uint8_t r0, g0;
        __asm__ __volatile__(
            "1:\tcpi  %A2, 3\n\t"
            "cpc  %B2, r17\n\t"
            "brlo 2f\n\t"
            "ld   %3, %a0+\n\t"
            "ld   %4, %a0+\n\t"
            "st   %a1+, %4\n\t"
            "st   %a1+, %3\n\t"
            "ld   %3, %a0+\n\t"
            "st   %a1+, %3\n\t"
            "subi %A2, 3\n\t"
            "sbci %B2, 0\n\t"
            "rjmp 1b\n\t"
            "2:"
            : "+x"(src), "+z"(out), "+d"(rem), "=&r"(r0), "=&r"(g0)
            :
            : "memory"
        );

        uint16_t wr = (uint16_t)(out - base);
        lock_take(0);
        ipc->len[dst]    = wr;
        ipc->latest_bank = dst;
        ipc->write_bank  = IPC_BANK_NONE;
        ipc->frame_seq++;
        lock_release(0);

        PORT ^= (uint8_t)(1u << 3);         /* Toggle uio[3] activity LED */
    }
    return 1u;
}

int main(void) {
    clk_use_ext(0, 0);                      /* 60.000 MHz core and peripheral clock */
    arb_set(ARB_CORE0);                     /* Guarantee deterministic SRAM cycles during 10BASE-T RX */
    lc_set_owner(LCOWN_PAIR(1, 1));         /* Pair 0 -> Core 0 (ETH), Pair 1 -> Core 1 (WS2812) */

    DDR  |= (uint8_t)(1u << 3);             /* uio[3] = Activity LED output */
    PORT &= (uint8_t)~(1u << 3);

    zero((uint8_t *)IPC, 16u);
    IPC->busy_bank    = IPC_BANK_NONE;
    IPC->write_bank   = IPC_BANK_NONE;

    core_start_all();
    while (IPC->c1_ready != 0xA5u) {}

    eth_init();

    for (;;) {
        uint16_t rx_idle;
        uint16_t n = eth_rx_poll(&rx_idle);
        if (!n)
            continue;
        uint16_t m = (uint16_t)(n - 4u);
        if (try_fast_artdmx(m))
            continue;

        /* Delegate ARP, ICMP Ping, and ArtPoll to Core 1 control plane */
        IPC->rx_len   = m;
        IPC->tx_len   = 0u;
        IPC->rx_ready = 1u;
        while (IPC->rx_ready) {}
        if (IPC->tx_len)
            eth_tx_frame(IPC->tx_len, rx_idle);
    }
}
