/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * Changeling-alpha 01_microwire -- Compact single-core USB-to-WS2812 bridge
 * Compatible with cpldcpu/u-wire (Little-Wire v1.2, VID 1781:0C9F) using
 * Changeling-alpha Line Cells at 12.000 MHz (Core 0 only, Core 1 halted).
 */

#include <changeling.h>
#include <usb_ls.h>
#include "uwire_desc.h"

#define LW_REQ_VERSION  34
#define LW_REQ_WS2812   54
#define WS_FLAG_WRITE   0x20
#define WS_FLAG_FLUSH   0x10
#define WS_MAX_PIXELS   16

static uint8_t ws_buf[WS_MAX_PIXELS * 3];

static const uint8_t cfg_usb_r0[LC_NREG] = LC_USB_RX(0, 1, USB_CPB);
static const uint8_t cfg_usb_t0[LC_NREG] = LC_USB_TX(0, 1, USB_CPB);
#ifndef CHANGELING_ALPHA_LITE
static const uint8_t cfg_ws_t1[LC_NREG]  = LC_WS2812_TX(2, 9, 15, 5);
#endif

static __attribute__((noinline)) void init_lc(uint8_t cell, const uint8_t *cfg) {
    lc_setup(cell, cfg);
}

static inline void ws2812_flush(uint8_t pin, uint8_t cnt) {
    if (!cnt)
        return;

    if ((uint8_t)(pin - 2u) > 5u)
        pin = 2u;
#ifdef CHANGELING_ALPHA_LITE
    LC_REG(LC_LITE, LL_PIN) = (uint8_t)LLP_OUTSEL(pin);
#else
    LC_REG(LC_T1, LC_OUT) = (uint8_t)(LCO_OUTSEL(pin) | LCO_OUTEN);
#endif

    const uint8_t *p = ws_buf;
    const uint8_t *end = p + cnt;
    do {
        wait_for(EV_LT1);
        LT1DATA = *p++;
    } while (p != end);

    while (LT1STAT & LCS_BUSY) {}
    /* >50 us WS2812 reset latch at 12 MHz (220 * 3 cycles = 55 us) */
    uint8_t d = 220;
    __asm__ __volatile__(
        "1:\tdec %0\n\t"
        "brne 1b"
        : "+r"(d)
    );
}

int main(void) {
#if defined(CLK_EXT60)
    clk_use_ext(4, 4);                  /* 60 MHz / 5 = 12 MHz */
#elif defined(CLK_INT36)
    clk_use_int_ring(88, 2, 2);         /* 36 MHz / 3 = 12 MHz */
#else
    clk_use_ext(0, 0);                  /* 12 MHz / 1 = 12 MHz */
#endif

#ifndef CHANGELING_ALPHA_LITE
    lc_set_owner(0);                    /* Core 0 owns Pair 0 (USB) and Pair 1 (WS2812) */
    init_lc(LC_T1, cfg_ws_t1);
#else
    lc_lite_ws2812_init(2u, 9u, 15u, 5u);
#endif
    init_lc(LC_R0, cfg_usb_r0);
    init_lc(LC_T0, cfg_usb_t0);
    usb_ls_init_timer();

#if defined(CLK_INT36)
    clk_trim_usb_keepalive(36000u, 80, 300u, 8);
#endif

    uint8_t ws_idx       = 0;
    uint8_t pending_addr = 0xFFu;
    uint8_t flush_pin    = 0xFFu;

    for (;;) {
        uint8_t evt = usb_poll();
        if (evt == USB_EVT_EP0_SETUP) {
            const uint8_t *d = usb_data + 1;
            uint8_t bmReqType = *d++;
            uint8_t bReq      = *d++;
            uint8_t wValLo    = *d++;
            uint8_t wValHi    = *d++;
            uint8_t wIdxLo    = *d++;
            uint8_t wIdxHi    = *d++;
            uint8_t wLenLo    = *d++;
            uint8_t wLenHi    = *d;

            const uint8_t *pkt = pkt_zlp;
            uint8_t chunks = PKT_ZLP_CHUNKS;

            if ((bmReqType & 0x60u) == 0x40u) {
                if (bReq == LW_REQ_VERSION) {
                    pkt = pkt_ver;
                } else if (bReq == LW_REQ_WS2812) {
                    if (wValLo & WS_FLAG_WRITE) {
                        if (ws_idx <= (uint8_t)((WS_MAX_PIXELS - 1) * 3)) {
                            uint8_t *w = ws_buf + ws_idx;
                            *w++ = wValHi;  /* Green */
                            *w++ = wIdxLo;  /* Red   */
                            *w   = wIdxHi;  /* Blue  */
                            ws_idx = (uint8_t)(ws_idx + 3u);
                        }
                    }
                    if (wValLo & WS_FLAG_FLUSH)
                        flush_pin = (uint8_t)(wValLo & 0x07u);
                }
            } else if (bReq == 6u) {        /* GET_DESCRIPTOR */
                if (wValHi == 1u) {         /* DEVICE */
                    pkt = pkt_dev;
                    if (wLenHi || wLenLo > 8u)
                        chunks = PKT_DEV_CHUNKS;
                } else if (wValHi == 2u) {  /* CONFIGURATION */
                    if (!wLenHi && wLenLo <= 9u) {
                        pkt = pkt_cfg9;
                        chunks = PKT_CFG9_CHUNKS;
                    } else {
                        pkt = pkt_cfg;
                        chunks = PKT_CFG_CHUNKS;
                    }
                }
            } else if (bReq == 5u) {        /* SET_ADDRESS */
                pending_addr = (uint8_t)(wValLo & 0x7Fu);
            }

            ep0_ptr    = pkt;
            ep0_chunks = chunks;
        } else if (evt == USB_EVT_EP0_IN_DONE) {
            if (pending_addr != 0xFFu) {
                usb_addr     = pending_addr;
                pending_addr = 0xFFu;
            }
            if (flush_pin != 0xFFu) {
                ws2812_flush(flush_pin, ws_idx);
                ws_idx    = 0;
                flush_pin = 0xFFu;
            }
        }
    }
}
