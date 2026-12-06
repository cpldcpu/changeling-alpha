/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c1.c -- Core 1 firmware for 03_eth_ws2812 (Control Plane + WS2812 TX):
 * Owns Pair 1 (LC_T1 WS2812 on uio[2] at 60.000 MHz) and cooperatively handles
 * control-plane frames (ARP, ICMP Ping, ArtPoll/ArtPollReply) in ETH_BUF
 * while streaming zero-copy ArtDmx slots (RGB -> GRB) on the fly.
 */

#include <changeling.h>
#include "ipc.h"

/* 60 MHz: T1H = 48 cyc (800 ns), TBIT = 75 cyc (1250 ns), T0H = 24 cyc (400 ns) */
static const uint8_t cfg_ws_t1[LC_NREG] = LC_WS2812_TX(2, 48, 75, 24);

static const uint8_t mymac[6] = {
    ETH_MAC0, ETH_MAC1, ETH_MAC2, ETH_MAC3, ETH_MAC4, ETH_MAC5
};
static const uint8_t bcmac[6] = { 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu };
static const uint8_t myip[4]  = { ETH_IP0, ETH_IP1, ETH_IP2, ETH_IP3 };
static const uint8_t art_id[8]= { 'A', 'r', 't', '-', 'N', 'e', 't', 0 };

static const uint16_t slot_frm[3] = {
    RX_SLOT0_ADDR, RX_SLOT1_ADDR, RX_SLOT2_ADDR
};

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

static uint16_t __attribute__((noinline)) ip_csum(const uint8_t *p, uint16_t n) {
    uint16_t s = 0u;
    for (uint16_t k = n >> 1; k; k--) {
        uint16_t w = ((uint16_t)p[0] << 8) | p[1];
        p += 2;
        s += w;
        if (s < w)
            s++;
    }
    if (n & 1u) {
        uint16_t w = (uint16_t)p[0] << 8;
        s += w;
        if (s < w)
            s++;
    }
    return s;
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
    uint16_t c = (uint16_t)~ip_csum(ETH_BUF + 14, 20u);
    ETH_BUF[24] = (uint8_t)(c >> 8);
    ETH_BUF[25] = (uint8_t)c;
}

static void __attribute__((noinline)) handle_ctrl(void) {
    uint16_t m  = IPC->rx_len;
    uint16_t tx = 0u;

    uint8_t mine = eq(ETH_BUF, mymac, 6u);
    uint8_t bc   = eq(ETH_BUF, bcmac, 6u);

    if (ETH_BUF[12] == 0x08u && ETH_BUF[13] == 0x06u) {
        static const uint8_t arph[8] = { 0, 1, 8, 0, 6, 4, 0, 1 };
        if ((mine || bc) && m >= 42u && eq(ETH_BUF + 14, arph, 8u) && eq(ETH_BUF + 38, myip, 4u)) {
            swap_macs();
            ETH_BUF[21] = 2u;               /* ARP Reply */
            cp(ETH_BUF + 32, ETH_BUF + 22, 10u);
            cp(ETH_BUF + 22, mymac, 6u);
            cp(ETH_BUF + 28, myip, 4u);
            zero(ETH_BUF + 42, 18u);
            tx = 60u;
        }
    } else if (ETH_BUF[12] == 0x08u && ETH_BUF[13] == 0x00u && m >= 34u &&
               ETH_BUF[14] == 0x45u && !(ETH_BUF[20] & 0x3Fu) && !ETH_BUF[21]) {
        uint16_t tot = ((uint16_t)ETH_BUF[16] << 8) | ETH_BUF[17];
        if (tot >= 28u && (uint16_t)(tot + 14u) <= m && ip_csum(ETH_BUF + 14, 20u) == 0xFFFFu) {
            uint8_t ip_mine = eq(ETH_BUF + 30, myip, 4u);
            uint8_t proto   = ETH_BUF[23];

            if (proto == 1u && mine && ip_mine) {
                uint16_t ilen = (uint16_t)(tot - 20u);
                if (ETH_BUF[34] == 8u && ETH_BUF[35] == 0u && ip_csum(ETH_BUF + 34, ilen) == 0xFFFFu) {
                    reply_ipv4(tot, 1u);
                    ETH_BUF[34] = 0u;
                    ETH_BUF[36] = 0u;
                    ETH_BUF[37] = 0u;
                    uint16_t c = (uint16_t)~ip_csum(ETH_BUF + 34, ilen);
                    ETH_BUF[36] = (uint8_t)(c >> 8);
                    ETH_BUF[37] = (uint8_t)c;
                    tx = (uint16_t)(tot + 14u);
                    if (tx < 60u) {
                        zero(ETH_BUF + tx, (uint8_t)(60u - tx));
                        tx = 60u;
                    }
                }
            } else if (proto == 17u) {
                uint8_t ip_bcast = eq(ETH_BUF + 30, bcmac, 4u) ||
                                   (eq(ETH_BUF + 30, myip, 3u) && ETH_BUF[33] == 0xFFu);
                if (((mine && ip_mine) || (bc && ip_bcast)) &&
                    ETH_BUF[36] == (uint8_t)(ARTNET_PORT >> 8) &&
                    ETH_BUF[37] == (uint8_t)ARTNET_PORT) {
                    uint16_t ulen = ((uint16_t)ETH_BUF[38] << 8) | ETH_BUF[39];
                    if (ulen >= 18u && (uint16_t)(34u + ulen) <= (uint16_t)(14u + tot) &&
                        eq(ETH_BUF + 42, art_id, 8u) && ETH_BUF[50] == 0x00u && ETH_BUF[51] == 0x20u) {
                        static const uint8_t sname[] = "Changeling-WS2812";
                        static const uint8_t lname[] = "Changeling-alpha 10BASE-T Art-Net WS2812";
                        static const uint8_t udp_art_hdr[8] = {
                            (uint8_t)(ARTNET_PORT >> 8), (uint8_t)ARTNET_PORT,
                            (uint8_t)(ARTNET_PORT >> 8), (uint8_t)ARTNET_PORT,
                            0u, 247u, 0u, 0u
                        };
                        static const uint8_t poll_patch[] = {
                            51u, 0x21u,                                     /* OpPollReply LE */
                            56u, (uint8_t)ARTNET_PORT,                      /* Port Lo */
                            57u, (uint8_t)(ARTNET_PORT >> 8),               /* Port Hi */
                            58u, 1u,                                        /* VersInfoH */
                            60u, (uint8_t)((ARTNET_UNIVERSE >> 8) & 0x7Fu), /* NetSwitch */
                            61u, (uint8_t)((ARTNET_UNIVERSE >> 4) & 0x0Fu), /* SubSwitch */
                            63u, 0xFFu,                                     /* OemLo */
                            65u, 0xD0u,                                     /* Status1 */
                            215u, 1u,                                       /* NumPortsLo */
                            216u, 0x80u,                                    /* PortTypes[0] */
                            224u, 0x80u,                                    /* GoodOutput[0] */
                            232u, (uint8_t)(ARTNET_UNIVERSE & 0x0Fu),       /* SwOut[0] */
                            253u, 1u,                                       /* BindIndex */
                            254u, 0x08u,                                    /* Status2 */
                            0u
                        };

                        reply_ipv4(267u, 17u);
                        cp(ETH_BUF + 34,  udp_art_hdr, 8u);
                        zero(ETH_BUF + 42, 239u);
                        cp(ETH_BUF + 42,  art_id, 8u);
                        cp(ETH_BUF + 52,  myip, 4u);
                        cp(ETH_BUF + 68,  sname, sizeof(sname) - 1u);
                        cp(ETH_BUF + 86,  lname, sizeof(lname) - 1u);
                        cp(ETH_BUF + 243, mymac, 6u);
                        cp(ETH_BUF + 249, myip, 4u);

                        const uint8_t *t = poll_patch;
                        while (*t) {
                            uint8_t off = *t++;
                            ETH_BUF[off] = *t++;
                        }
                        tx = 281u;
                    }
                }
            }
        }
    }

    IPC->tx_len   = tx;
    IPC->rx_ready = 0u;
}

static void __attribute__((noinline)) poll_ctrl(void) {
    if (IPC->rx_ready)
        handle_ctrl();
}

static void __attribute__((noinline)) ws_put(uint8_t v) {
    while (!(LT1STAT & LCS_TXE))
        poll_ctrl();
    LT1DATA = v;
}

int main(void) {
    lc_setup(LC_T1, cfg_ws_t1);

    uint8_t cur_seq = 0u;
    IPC->busy_bank  = IPC_BANK_NONE;
    IPC->c1_ready   = 0xA5u;

    for (;;) {
        poll_ctrl();
        if (IPC->frame_seq == cur_seq)
            continue;

        lock_take(0);
        uint8_t  b   = IPC->latest_bank;
        uint8_t  got = 0u;
        uint16_t len = 0u;
        if (b < 3u) {
            IPC->busy_bank = b;
            cur_seq = IPC->frame_seq;
            len = IPC->len[b];
            got = 1u;
        }
        lock_release(0);

        if (!got)
            continue;

        if (len >= 3u) {
            const volatile uint8_t *p = (const volatile uint8_t *)(slot_frm[b] + 8u + 60u);
            while (len >= 3u) {
                uint8_t r = p[0], g = p[1], bl = p[2];
                p += 3;
                len -= 3u;
                ws_put(g);
                ws_put(r);
                ws_put(bl);
            }

            while (LT1STAT & LCS_BUSY)
                poll_ctrl();

            /* 60.0 us WS2812 reset/latch (>= 50 us = 3000 cyc @ 60 MHz) */
            uint16_t t0 = time_now();
            while ((uint16_t)(time_now() - t0) < 3600u)
                poll_ctrl();
        }

        lock_take(0);
        IPC->busy_bank = IPC_BANK_NONE;
        lock_release(0);
    }
}
