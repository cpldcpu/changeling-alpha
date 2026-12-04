/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- Core 0 firmware for 04_eth_webserver (60 MHz 10BASE-T + ARP/ICMP/TCP:80).
 * Owns Line Cell Pair 0 (TD+=uio[0], RD+=uio[1]), hardware CRC-32, and 16 ms NLP.
 * Implements a zero-stack-buffer stateless TCP responder on port 80 and delegates
 * HTTP request parsing/rendering to Core 1 via shared SRAM.
 */

#include <changeling.h>
#include <eth_10baset.h>
#include "ipc.h"

#ifdef CHANGELING_ALPHA_LITE
extern void web_init(void);
extern uint16_t web_handle_http(uint16_t req_off, uint16_t req_len);
static uint16_t t_idle;
#define TX_IDLE_TIME t_idle
#else
#define TX_IDLE_TIME IPC_T_IDLE
#endif

static const uint8_t mymac[6] = {
    ETH_MAC0, ETH_MAC1, ETH_MAC2, ETH_MAC3, ETH_MAC4, ETH_MAC5
};
static const uint8_t bcmac[6] = { 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu };
static const uint8_t myip[4]  = { ETH_IP0, ETH_IP1, ETH_IP2, ETH_IP3 };

static void __attribute__((noinline)) cp(uint8_t *d, const uint8_t *s, uint8_t n) {
    while (n--)
        *d++ = *s++;
}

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

static uint16_t __attribute__((noinline)) tcp_csum(uint16_t tcp_len) {
    uint16_t s = (uint16_t)(6u + tcp_len);
    if (s < tcp_len)
        s++;
    return eth_csum_add(s, ETH_BUF + 26, (uint16_t)(8u + tcp_len));
}

static void __attribute__((noinline)) add_be32(uint8_t *dst, const uint8_t *src, uint16_t inc) {
    uint16_t c = inc;
    uint8_t *d = dst + 4;
    const uint8_t *s = src + 4;
    uint8_t i = 4u;
    do {
        uint16_t v = (uint16_t)*--s + (c & 0xFFu);
        *--d = (uint8_t)v;
        c = (c >> 8) + (v >> 8);
    } while (--i);
}

static void __attribute__((noinline)) swap_macs(void) {
    cp(ETH_BUF, ETH_BUF + 6, 6u);
    cp(ETH_BUF + 6, mymac, 6u);
}

static void __attribute__((noinline)) reply_ipv4(uint16_t tot, uint8_t proto) {
    static const uint8_t ip_tpl[12] = { 0x45u, 0, 0, 0, 0, 0, 0x40u, 0, 64u, 0, 0, 0 };
    swap_macs();
    cp(ETH_BUF + 30, ETH_BUF + 26, 4u);
    cp(ETH_BUF + 26, myip, 4u);
    cp(ETH_BUF + 14, ip_tpl, 12u);
    ETH_BUF[16] = (uint8_t)(tot >> 8);
    ETH_BUF[17] = (uint8_t)tot;
    ETH_BUF[23] = proto;
    uint16_t c = (uint16_t)~eth_csum_add(0u, ETH_BUF + 14, 20u);
    ETH_BUF[24] = (uint8_t)(c >> 8);
    ETH_BUF[25] = (uint8_t)c;
}

static void __attribute__((noinline)) pad_tx(uint16_t flen) {
    if (flen < 60u) {
        zero(ETH_BUF + flen, (uint8_t)(60u - flen));
        flen = 60u;
    }
    eth_tx_frame(flen, TX_IDLE_TIME);
}

static void __attribute__((noinline)) handle_arp(void) {
    static const uint8_t arph[8] = { 0, 1, 8, 0, 6, 4, 0, 1 };
    if (!eq(ETH_BUF + 14, arph, 8u) || !eq(ETH_BUF + 38, myip, 4u))
        return;
    swap_macs();
    ETH_BUF[21] = 2u;                       /* ARP Reply */
    cp(ETH_BUF + 32, ETH_BUF + 22, 10u);
    cp(ETH_BUF + 22, mymac, 6u);
    cp(ETH_BUF + 28, myip, 4u);
    zero(ETH_BUF + 42, 18u);
    pad_tx(60u);
}

static void __attribute__((noinline)) handle_icmp(uint16_t tot) {
    uint16_t ilen = (uint16_t)(tot - 20u);
    if (ETH_BUF[34] != 8u || ETH_BUF[35] != 0u || eth_csum_add(0u, ETH_BUF + 34, ilen) != 0xFFFFu)
        return;
    reply_ipv4(tot, 1u);
    zero(ETH_BUF + 34, 4u);                 /* Echo Reply type=0, code=0, csum=0 */
    uint16_t c = (uint16_t)~eth_csum_add(0u, ETH_BUF + 34, ilen);
    ETH_BUF[36] = (uint8_t)(c >> 8);
    ETH_BUF[37] = (uint8_t)c;
    pad_tx((uint16_t)(tot + 14u));
}

static void __attribute__((noinline)) handle_tcp(uint16_t tot) {
    uint16_t tcp_tot = (uint16_t)(tot - 20u);
    if (tcp_tot < 20u || ETH_BUF[36] || ETH_BUF[37] != HTTP_PORT)
        return;
    uint8_t tcp_hlen = (uint8_t)((ETH_BUF[46] >> 2) & 0x3Cu);
    if (tcp_hlen < 20u || tcp_hlen > tcp_tot || tcp_csum(tcp_tot) != 0xFFFFu)
        return;

    uint8_t flags = ETH_BUF[47];
    uint16_t plen = (uint16_t)(tcp_tot - tcp_hlen);
    uint16_t rlen = 0u;
    uint8_t rflags;

    cp(ETH_BUF + 36, ETH_BUF + 34, 2u);     /* dport = incoming sport */
    if ((flags & 0x02u) && !(flags & 0x10u)) { /* SYN -> SYN|ACK */
        add_be32(ETH_BUF + 42, ETH_BUF + 38, 1u);
        ETH_BUF[38] = 0x00u; ETH_BUF[39] = 0x01u;
        ETH_BUF[40] = ETH_BUF[36]; ETH_BUF[41] = ETH_BUF[37];
        rflags = 0x12u;
    } else if (plen || (flags & 0x01u)) {
        uint16_t inc = 1u;
        rflags = 0x10u;                     /* ACK */
        if (plen) {
#ifdef CHANGELING_ALPHA_LITE
            rlen = web_handle_http((uint16_t)(34u + tcp_hlen), plen);
#else
            IPC_REQ_OFF   = (uint16_t)(34u + tcp_hlen);
            IPC_REQ_LEN   = plen;
            IPC_RESP_LEN  = 0u;
            IPC_REQ_READY = 1u;
            while (IPC_REQ_READY) {}
            rlen   = IPC_RESP_LEN;
#endif
            rflags = 0x19u;                 /* FIN|PSH|ACK */
            inc    = plen;
        }
        uint8_t *s = ETH_BUF + 38;
        uint8_t *a = ETH_BUF + 42;
        uint8_t i = 4u;
        do {
            uint8_t tmp = *s;
            *s++ = *a;
            *a++ = tmp;
        } while (--i);
        add_be32(ETH_BUF + 42, ETH_BUF + 42, inc);
    } else {
        return;
    }

    ETH_BUF[34] = 0u;
    ETH_BUF[35] = HTTP_PORT;
    zero(ETH_BUF + 46, 8u);
    ETH_BUF[46] = 0x50u;                    /* Data offset = 5 (20 B) */
    ETH_BUF[47] = rflags;
    ETH_BUF[48] = 0x02u;                    /* Window = 512 B */

    reply_ipv4((uint16_t)(40u + rlen), 6u);
    uint16_t c = (uint16_t)~tcp_csum((uint16_t)(20u + rlen));
    ETH_BUF[50] = (uint8_t)(c >> 8);
    ETH_BUF[51] = (uint8_t)c;
    pad_tx((uint16_t)(54u + rlen));
}

static void __attribute__((noinline)) handle_frame(uint16_t n) {
    uint16_t m = (uint16_t)(n - 4u);
    uint8_t mine = eq(ETH_BUF, mymac, 6u);
    uint8_t bc   = eq(ETH_BUF, bcmac, 6u);

    if (ETH_BUF[12] == 0x08u && ETH_BUF[13] == 0x06u) {
        if ((mine || bc) && m >= 42u)
            handle_arp();
        return;
    }

    if (!mine || ETH_BUF[12] != 0x08u || ETH_BUF[13] != 0x00u || m < 34u)
        return;
    if (ETH_BUF[14] != 0x45u || (ETH_BUF[20] & 0x3Fu) || ETH_BUF[21])
        return;

    uint16_t tot = ((uint16_t)ETH_BUF[16] << 8) | ETH_BUF[17];
    if (tot < 28u || (uint16_t)(tot + 14u) > m || !eq(ETH_BUF + 30, myip, 4u) ||
        eth_csum_add(0u, ETH_BUF + 14, 20u) != 0xFFFFu)
        return;

    uint8_t proto = ETH_BUF[23];
    if (proto == 1u)
        handle_icmp(tot);
    else if (proto == 6u)
        handle_tcp(tot);
}

int main(void) {
#ifdef CHANGELING_ALPHA_LITE
    clk_use_ext(1, 0);                      /* 60.000 MHz periph, 30.000 MHz core (CLKCDIV=1) */
    web_init();
#else
    clk_use_ext(0, 0);                      /* 60.000 MHz core and peripheral clock */
    arb_set(ARB_CORE0);                     /* Deterministic bus priority for 10BASE-T RX */
    lc_set_owner(0);                        /* Core 0 owns Pair 0 (Pair 1 unused) */

    zero((uint8_t *)(uint16_t)IPC_ADDR, IPC_SIZE);

    core_start_all();
    while (IPC_C1_READY != 0xA5u) {}
#endif

    eth_init();

    for (;;) {
        uint16_t t;
        uint16_t n = eth_rx_poll(&t);
        if (n) {
            TX_IDLE_TIME = t;
            handle_frame(n);
        }
    }
}
