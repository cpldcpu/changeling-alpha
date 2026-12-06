/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- Core 0 firmware for 03_eth_ws2812 (Data Plane + 10BASE-T MAC):
 * Owns Pair 0 (LC_R0/LC_T0 + CRC-32 + NLP) at 60 MHz peripherals, 30 MHz core (CLKCDIV=1).
 * Receives Ethernet frames straight into one of three 608-byte slots in shared 4 KB SRAM
 * (zero-copy ArtDmx bank swap, delegating ARP/ICMP Ping/ArtPoll to Core 1).
 */

#include <changeling.h>
#include <eth_10baset.h>
#include "ipc.h"

static const uint16_t slot_buf[3] = {
    RX_SLOT0_ADDR + 8u, RX_SLOT1_ADDR + 8u, RX_SLOT2_ADDR + 8u
};

/* Returns new cur bank (0..2) if valid-FCS frame is ArtDmx, or 0xFF to delegate to Core 1. */
static uint8_t __attribute__((noinline)) try_fast_artdmx(const uint8_t *p, uint16_t m, uint8_t cur) {
    if (m < 60u)
        return 0xFFu;

    /* Bytes 0..5: Destination MAC (unicast ETH_MAC0..5 or broadcast FF:FF:FF:FF:FF:FF) */
    uint8_t mac_ok = 3u;
    uint8_t b;
    b = *p++; if (b != ETH_MAC0) mac_ok &= 2u; if (b != 0xFFu) mac_ok &= 1u;
    b = *p++; if (b != ETH_MAC1) mac_ok &= 2u; if (b != 0xFFu) mac_ok &= 1u;
    b = *p++; if (b != ETH_MAC2) mac_ok &= 2u; if (b != 0xFFu) mac_ok &= 1u;
    b = *p++; if (b != ETH_MAC3) mac_ok &= 2u; if (b != 0xFFu) mac_ok &= 1u;
    b = *p++; if (b != ETH_MAC4) mac_ok &= 2u; if (b != 0xFFu) mac_ok &= 1u;
    b = *p++; if (b != ETH_MAC5) mac_ok &= 2u; if (b != 0xFFu) mac_ok &= 1u;
    if (!mac_ok)
        return 0xFFu;

    /* Skip Source MAC (6..11), check EtherType 0x0800 & IPv4 IHL=5 (12..14), skip DSCP/ECN (15) */
    p += 6;
    if (*p++ != 0x08u || *p++ != 0x00u || *p++ != 0x45u)
        return 0xFFu;
    p++;

    /* Bytes 16..17: IPv4 Total Length */
    uint8_t hi = *p++;
    uint8_t lo = *p++;
    uint16_t tot = ((uint16_t)hi << 8) | lo;
    if (tot < 46u || (uint16_t)(tot + 14u) > m)
        return 0xFFu;

    /* Skip ID (18..19), check non-fragmented (20..21), skip TTL (22), check UDP proto=17 (23) */
    p += 2;
    if ((*p++ & 0x3Fu) || *p++)
        return 0xFFu;
    p++;
    if (*p++ != 17u)
        return 0xFFu;

    /* Skip Checksum + Src IP (24..29), check Dst IP (30..33: unicast / global bcast / subnet bcast) */
    p += 6;
    uint8_t ip_ok = 7u;
    b = *p++; if (b != ETH_IP0) ip_ok &= 2u; if (b != 0xFFu) ip_ok &= 5u;
    b = *p++; if (b != ETH_IP1) ip_ok &= 2u; if (b != 0xFFu) ip_ok &= 5u;
    b = *p++; if (b != ETH_IP2) ip_ok &= 2u; if (b != 0xFFu) ip_ok &= 5u;
    b = *p++; if (b != ETH_IP3) ip_ok &= 6u; if (b != 0xFFu) ip_ok &= 1u;
    if (!(((mac_ok & 1u) && (ip_ok & 1u)) || ((mac_ok & 2u) && (ip_ok & 6u))))
        return 0xFFu;

    /* Skip UDP Src Port (34..35), check UDP Dst Port == ARTNET_PORT (36..37) */
    p += 2;
    if (*p++ != (uint8_t)(ARTNET_PORT >> 8) || *p++ != (uint8_t)ARTNET_PORT)
        return 0xFFu;

    /* Bytes 38..39: UDP Length */
    hi = *p++;
    lo = *p++;
    uint16_t ulen = ((uint16_t)hi << 8) | lo;
    if (ulen < 26u || (uint16_t)(34u + ulen) > (uint16_t)(14u + tot))
        return 0xFFu;

    /* Skip UDP Checksum (40..41), check "Art-Net\0" + OpDmx 0x5000 LE (42..51) */
    p += 2;
    if (*p++ != 'A' || *p++ != 'r' || *p++ != 't' || *p++ != '-' ||
        *p++ != 'N' || *p++ != 'e' || *p++ != 't' || *p++ != 0u ||
        *p++ != 0x00u || *p++ != 0x50u)
        return 0xFFu;

    /* Skip ProtVer/Sequence/Physical (52..55), check Universe (56..57) */
    p += 4;
    uint8_t uni_lo = *p++;
    uint8_t uni_hi = *p++;
    if (uni_lo != (uint8_t)(ARTNET_UNIVERSE & 0xFFu) ||
        uni_hi != (uint8_t)((ARTNET_UNIVERSE >> 8) & 0x7Fu))
        return cur;

    /* Bytes 58..59: DMX Length BE */
    hi = *p++;
    lo = *p++;
    uint16_t dmx_len = ((uint16_t)hi << 8) | lo;
    uint16_t avail   = (uint16_t)(ulen - 26u);
    if (dmx_len > avail)
        dmx_len = avail;
    if (dmx_len > WS_MAX_BYTES)
        dmx_len = WS_MAX_BYTES;

    lock_take(0);
    IPC->len[cur]    = dmx_len;
    IPC->latest_bank = cur;
    IPC->frame_seq++;
    uint8_t next = 0u;
    if (next == cur || next == IPC->busy_bank)
        next = 1u;
    if (next == cur || next == IPC->busy_bank)
        next = 2u;
    lock_release(0);

    PORT ^= (uint8_t)(1u << 3);             /* Toggle uio[3] activity LED */
    return next;
}

int main(void) {
    clk_use_ext(1, 0);                      /* 60.000 MHz periph, 30.000 MHz core (CLKCDIV=1) */
    arb_set(ARB_CORE0);                     /* Guarantee deterministic SRAM cycles during 10BASE-T RX */
    lc_set_owner(LCOWN_PAIR(1, 1));         /* Pair 0 -> Core 0 (ETH), Pair 1 -> Core 1 (WS2812) */

    DDR  |= (uint8_t)(1u << 3);             /* uio[3] = Activity LED output */
    PORT &= (uint8_t)~(1u << 3);

    memset((void *)IPC, 0, sizeof(*IPC));
    IPC->latest_bank = IPC_BANK_NONE;
    IPC->busy_bank   = IPC_BANK_NONE;

    core_start_all();
    while (IPC->c1_ready != 0xA5u) {}

    eth_init();
    eth_preamble((uint8_t *)(uint16_t)CTRL_FRM_ADDR);

    uint8_t cur = 0u;
    for (;;) {
        uint8_t *buf = (uint8_t *)slot_buf[cur];
        uint16_t rx_idle;
        uint16_t n = eth_rx_poll_into(buf, 592u, &rx_idle);
        if (!n)
            continue;
        uint16_t m = (uint16_t)(n - 4u);
        uint8_t next = try_fast_artdmx(buf, m, cur);
        if (next != 0xFFu) {
            cur = next;
            continue;
        }

        /* Delegate ARP, ICMP Ping, and ArtPoll to Core 1 control plane */
        memcpy(ETH_BUF, buf, m);
        IPC->rx_len   = m;
        IPC->tx_len   = 0u;
        IPC->rx_ready = 1u;
        while (IPC->rx_ready) {}
        if (IPC->tx_len)
            eth_tx_from((uint8_t *)(uint16_t)CTRL_FRM_ADDR, IPC->tx_len, rx_idle);
    }
}
