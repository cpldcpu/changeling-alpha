/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- USB-to-UART bridge for 02_usb_uart (USB Low-Speed EP0 + EP1 IN/OUT)
 *   - ARCH=alpha-lite : Single-core using Pair 0 (USB LS) + interrupt-driven rlc_lite (UART)
 *   - ARCH=alpha      : Dual-core (Core 0 USB LS + Core 1 full Pair 1 UART via shared IPC)
 */

#include <changeling.h>
#include <usb_ls.h>
#include "ipc.h"
#include "uart_desc.h"

static const uint8_t cfg_usb_r0[LC_NREG] = LC_USB_RX(0, 1, USB_CPB);
static const uint8_t cfg_usb_t0[LC_NREG] = LC_USB_TX(0, 1, USB_CPB);

static uint8_t baud_match(const uint8_t *le) {
    /* Fast byte match on (rate >> 8, rate >> 16) for 9600..1000000 bps (< 4 us @ 12 MHz) */
    static const uint8_t b1[BAUD_COUNT] = { 0x25, 0x4B, 0x96, 0xE1, 0xC2, 0xD0, 0xA1, 0x42 };
    static const uint8_t b2[BAUD_COUNT] = { 0x00, 0x00, 0x00, 0x00, 0x01, 0x03, 0x07, 0x0F };
    uint8_t v1 = le[1];
    uint8_t v2 = le[2];
    for (uint8_t i = 0; i < BAUD_COUNT; i++) {
        if (v1 == b1[i] && v2 == b2[i])
            return i;
    }
    return BAUD_115200;
}

#ifdef CHANGELING_ALPHA_LITE

struct baud_cfg {
    uint8_t pre;
    uint8_t b;
};

/* Exact <= 0.16% dividers at 12.000 MHz peripheral clock. */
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

extern volatile uint8_t tx_head, tx_tail;
extern void uart_tx_enqueue(uint8_t n);
extern void uart_rx_build_pkt(uint8_t toggle);
static uint8_t cur_baud;

static void uart_lite_apply_baud(uint8_t id) {
    struct baud_cfg c = baud_tbl[id & 7u];
    while (LT1STAT & LCS_BUSY) {}
    LC_REG(LC_LITE, LL_CTRL) = 0u;
    LC_REG(LC_LITE, LL_B)    = c.b;
    LC_REG(LC_LITE, LL_CTRL) = (uint8_t)(LLC_TXEN | LLC_RXEN | LLC_LSBF | LLC_IDLE | LLC_PRE(c.pre));
}

int main(void) {
#if defined(CLK_EXT60)
    clk_use_ext(4, 4);
#elif defined(CLK_INT36)
    clk_use_int_ring(88, 2, 2);
#else
    clk_use_ext(0, 0);
#endif

    lc_setup(LC_R0, cfg_usb_r0);
    lc_setup(LC_T0, cfg_usb_t0);
    usb_ls_init_timer();

    cur_baud = BAUD_115200;
    lc_lite_uart_init(2u, 3u, 0u, 104u);

#if defined(CLK_INT36)
    clk_trim_usb_keepalive(36000u, 80, 300u, 8);
#endif

    IERH = (uint8_t)(1u << IFRH_LR1);
    sei();

    uint8_t pending_addr   = 0xFFu;
    uint8_t ep1_in_toggle  = 0xC3u;
    ep1_out_pid            = USB_PID_DATA0;
    uint8_t evt            = USB_EVT_NAK;

    for (;;) {
        uint8_t tx_used = (uint8_t)(tx_head - tx_tail);
        ep1_out_ok = (tx_used <= (uint8_t)(UART_TX_RING_SZ - 8u)) ? 1u : 0u;

        if (!ep1_in_len && evt == USB_EVT_NAK)
            uart_rx_build_pkt(ep1_in_toggle);

        evt = usb_poll();

        if (evt == USB_EVT_EP1_OUT) {
            ep1_out_pid ^= 0x88u;
            if (usb_dlen > 3u)
                uart_tx_enqueue((uint8_t)(usb_dlen - 3u));
        } else if (evt == USB_EVT_EP0_SETUP) {
            const uint8_t *d = usb_data + 1;
            uint8_t bmReqType = *d++;
            uint8_t bReq      = *d++;
            uint8_t wValLo    = *d++;
            uint8_t wValHi    = *d++;
            d += 2;
            uint8_t wLenLo    = *d++;
            uint8_t wLenHi    = *d;

            const uint8_t *pkt = pkt_zlp;
            uint8_t chunks = PKT_ZLP_CHUNKS;

            if ((bmReqType & 0x60u) == 0x00u) {
                if (bReq == 6u) {
                    if (wValHi == 1u) {
                        pkt = pkt_dev;
                        if (wLenHi || wLenLo > 8u)
                            chunks = PKT_DEV_CHUNKS;
                    } else if (wValHi == 2u) {
                        if (!wLenHi && wLenLo <= 9u) {
                            pkt = pkt_cfg9;
                            chunks = PKT_CFG9_CHUNKS;
                        } else {
                            pkt = pkt_cfg;
                            chunks = PKT_CFG_CHUNKS;
                        }
                    }
                } else if (bReq == 5u) {
                    pending_addr = (uint8_t)(wValLo & 0x7Fu);
                } else if (bReq == 9u) {
                    ep1_in_toggle = 0xC3u;
                    ep1_out_pid   = USB_PID_DATA0;
                }
            } else if ((bmReqType & 0x60u) == 0x20u) {
                if (bReq == 0x21u)
                    pkt = pkt_lc[cur_baud & 7u];
            } else if ((bmReqType & 0x60u) == 0x40u && bReq == 0x24u) {
                cur_baud = wValLo & 7u;
                uart_lite_apply_baud(cur_baud);
            }

            ep0_ptr    = pkt;
            ep0_chunks = chunks;
        } else if (evt == USB_EVT_EP0_OUT) {
            if (usb_dlen >= 7u) {
                cur_baud = baud_match(usb_data + 1);
                uart_lite_apply_baud(cur_baud);
            }
        } else if (evt == USB_EVT_EP0_IN_DONE) {
            if (pending_addr != 0xFFu) {
                usb_addr     = pending_addr;
                pending_addr = 0xFFu;
            }
        } else if (evt == USB_EVT_EP1_IN_DONE) {
            ep1_in_toggle ^= 0x88u;
        }
    }
}

#else /* CHANGELING_ALPHA (dual-core) */

int main(void) {
#if defined(CLK_EXT60)
    clk_use_ext(4, 4);
#elif defined(CLK_INT36)
    clk_use_int_ring(88, 2, 2);
#else
    clk_use_ext(0, 0);
#endif

    arb_set(ARB_CORE0);                 /* deterministic USB bus access over Core 1 */
    lc_set_owner(LCOWN_PAIR(1, 1));     /* Pair 0 -> Core 0, Pair 1 -> Core 1 */
    lc_setup(LC_R0, cfg_usb_r0);
    lc_setup(LC_T0, cfg_usb_t0);
    usb_ls_init_timer();

    /* Clear IPC shared pointers/flags before starting Core 1 */
    IPC->c1_ready = 0;
    IPC->baud_id  = BAUD_115200;
    IPC->baud_seq = 0;
    IPC->tx_head  = 0;
    IPC->tx_tail  = 0;
    IPC->rx_ready = 0;

    core_start_all();                   /* start Core 1 (disabled at reset) */
    while (IPC->c1_ready != 0xA5u) {}   /* wait until Core 1 enables Pair 1 UART */

#if defined(CLK_INT36)
    clk_trim_usb_keepalive(36000u, 80, 300u, 8);
#endif

    uint8_t pending_addr   = 0xFFu;
    uint8_t ep1_in_toggle  = 0xC3u;     /* start EP1 IN with DATA0 */
    ep1_out_pid            = USB_PID_DATA0;     /* start EP1 OUT with DATA0 */

    for (;;) {
        /* Update EP1 OUT back-pressure and EP1 IN readiness from IPC */
        uint8_t tx_used = (uint8_t)(IPC->tx_head - IPC->tx_tail);
        ep1_out_ok = (tx_used <= (uint8_t)(UART_TX_RING_SZ - 8u)) ? 1u : 0u;

        if (!ep1_in_len && IPC->rx_ready) {
            IPC->rx_pkt[0] = ep1_in_toggle;
            ep1_in_ptr     = (const uint8_t *)IPC->rx_pkt;
            ep1_in_len     = IPC->rx_ready;
        }

        uint8_t evt = usb_poll();

        if (evt == USB_EVT_EP0_SETUP) {
            const uint8_t *d = usb_data + 1;
            uint8_t bmReqType = *d++;
            uint8_t bReq      = *d++;
            uint8_t wValLo    = *d++;
            uint8_t wValHi    = *d++;
            d += 2;                     /* skip wIndex */
            uint8_t wLenLo    = *d++;
            uint8_t wLenHi    = *d;

            const uint8_t *pkt = pkt_zlp;
            uint8_t chunks = PKT_ZLP_CHUNKS;

            if ((bmReqType & 0x60u) == 0x00u) {
                if (bReq == 6u) {       /* GET_DESCRIPTOR */
                    if (wValHi == 1u) {
                        pkt = pkt_dev;
                        if (wLenHi || wLenLo > 8u)
                            chunks = PKT_DEV_CHUNKS;
                    } else if (wValHi == 2u) {
                        if (!wLenHi && wLenLo <= 9u) {
                            pkt = pkt_cfg9;
                            chunks = PKT_CFG9_CHUNKS;
                        } else {
                            pkt = pkt_cfg;
                            chunks = PKT_CFG_CHUNKS;
                        }
                    }
                } else if (bReq == 5u) {
                    pending_addr = (uint8_t)(wValLo & 0x7Fu);
                } else if (bReq == 9u) { /* SET_CONFIGURATION resets data toggles */
                    ep1_in_toggle = 0xC3u;
                    ep1_out_pid   = USB_PID_DATA0;
                }
            } else if ((bmReqType & 0x60u) == 0x20u) {
                if (bReq == 0x21u) {    /* CDC GET_LINE_CODING */
                    pkt = pkt_lc[IPC->baud_id & 7u];
                }
                /* SET_LINE_CODING (0x20) data arrives in USB_EVT_EP0_OUT; status ZLP armed below */
            } else if ((bmReqType & 0x60u) == 0x40u && bReq == 0x24u) {
                /* Vendor direct baud_id shortcut */
                IPC->baud_id = wValLo & 7u;
                IPC->baud_seq++;
            }

            ep0_ptr    = pkt;
            ep0_chunks = chunks;
        } else if (evt == USB_EVT_EP0_OUT) {
            if (usb_dlen >= 7u) {       /* SET_LINE_CODING 7-byte DATA1 payload */
                IPC->baud_id = baud_match(usb_data + 1);
                IPC->baud_seq++;
            }
        } else if (evt == USB_EVT_EP0_IN_DONE) {
            if (pending_addr != 0xFFu) {
                usb_addr     = pending_addr;
                pending_addr = 0xFFu;
            }
        } else if (evt == USB_EVT_EP1_OUT) {
            ep1_out_pid ^= 0x88u;       /* toggle expected PID DATA0 (0xC3) <-> DATA1 (0x4B) */
            uint8_t n = (usb_dlen > 3u) ? (uint8_t)(usb_dlen - 3u) : 0u;
            uint8_t h = IPC->tx_head;
            const uint8_t *s = usb_data + 1;
            volatile uint8_t *base = IPC->tx_buf;
            while (n--) {
                base[h & UART_TX_MASK] = *s++;
                h++;
            }
            IPC->tx_head = h;
        } else if (evt == USB_EVT_EP1_IN_DONE) {
            ep1_in_toggle ^= 0x88u;     /* 0xC3 <-> 0x4B */
            IPC->rx_ready  = 0;
        }
    }
}

#endif /* CHANGELING_ALPHA_LITE */
