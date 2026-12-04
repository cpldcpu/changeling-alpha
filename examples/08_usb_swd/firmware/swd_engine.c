/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * swd_engine.c -- Compact CMSIS-DAP v2 SWD engine (zero-stack-frame avrtiny pattern).
 *
 * - ARCH=alpha-lite: compiled with Core 0 USB-FS; fast GPIO bit-bang on uio[2..4].
 * - ARCH=alpha: standalone Core 1 firmware using Pair 1 (LC_T1/LC_R1) at up to 7.5 MHz.
 *
 * CRITICAL: Never clobber DDR[1:0] / PORT[1:0], which USB-FS active-J rearm uses!
 */

#include <changeling.h>
#include "ipc.h"

#define NOINLINE __attribute__((noinline))

static const uint8_t *rx_p;
static uint8_t rx_rem;
static uint8_t *tx_p;
static uint8_t tx_len;

static uint8_t swd_trn_clks;    /* turnaround clocks (1..4) */
static uint8_t swd_idle_cyc;    /* trailing idle clocks */
static uint8_t swd_wait_retry;  /* automatic WAIT retries (0..255) */
static uint8_t swd_delay_cnt;   /* bit-bang delay (alpha-lite) / LC_B (alpha) */
static uint8_t swd_w[4];        /* shared 32-bit transfer word */
static uint8_t swd_ack;

static NOINLINE uint8_t rx_get(void) {
    if (!rx_rem)
        return 0u;
    rx_rem--;
    return *rx_p++;
}

static NOINLINE void tx_put(uint8_t b) {
    if (tx_len < 64u) {
        *tx_p++ = b;
        tx_len++;
    }
}

static NOINLINE void swd_dly(void) {
    uint8_t n = swd_delay_cnt;
    while (n--)
        __asm__ __volatile__("");
}

static NOINLINE void swd_pulse_clk(void) {
    swd_dly();
    PORT |= SWD_CLK_MASK;
    swd_dly();
    PORT &= (uint8_t)~SWD_CLK_MASK;
}

static NOINLINE void swd_tx_bit(uint8_t b) {
    if (b & 1u) PORT |= SWD_DIO_MASK;
    else        PORT &= (uint8_t)~SWD_DIO_MASK;
    swd_pulse_clk();
}

static NOINLINE uint8_t swd_rx_bit(void) {
    swd_dly();
    uint8_t v = (PINR & SWD_DIO_MASK) ? 1u : 0u;
    PORT |= SWD_CLK_MASK;
    swd_dly();
    PORT &= (uint8_t)~SWD_CLK_MASK;
    return v;
}

static NOINLINE void swd_trn_cycle(uint8_t dir_out) {
    uint8_t n = swd_trn_clks;
    DDR &= (uint8_t)~SWD_DIO_MASK;
    while (n--)
        swd_pulse_clk();
    if (dir_out)
        DDR |= SWD_DIO_MASK;
}

static NOINLINE uint8_t parity4(void) {
    uint8_t p = (uint8_t)(swd_w[0] ^ swd_w[1] ^ swd_w[2] ^ swd_w[3]);
    p ^= (uint8_t)(p >> 4);
    p ^= (uint8_t)(p >> 2);
    p ^= (uint8_t)(p >> 1);
    return p & 1u;
}

static NOINLINE void swd_tx_byte(uint8_t b) {
    DDR |= SWD_DIO_MASK;
#ifdef CHANGELING_ALPHA_LITE
    for (uint8_t i = 0u; i < 8u; i++) {
        swd_tx_bit(b);
        b >>= 1;
    }
#else
    LC_REG(LC_T1, LC_B_REG) = swd_delay_cnt;
    LC_REG(LC_T1, LC_CTRL)  = LCC_EN | LCC_TXEN;
    LT1DATA = b;
    while (LT1STAT & LCS_BUSY) {}
    LC_REG(LC_T1, LC_CTRL)  = 0u;
#endif
}

static NOINLINE uint8_t swd_rx_byte(void) {
#ifdef CHANGELING_ALPHA_LITE
    uint8_t v = 0u;
    for (uint8_t i = 0u; i < 8u; i++) {
        v >>= 1;
        if (swd_rx_bit())
            v |= 0x80u;
    }
    return v;
#else
    uint8_t v;
    DDR &= (uint8_t)~SWD_DIO_MASK;
    LC_REG(LC_T1, LC_B_REG) = swd_delay_cnt;
    LC_REG(LC_R1, LC_CTRL)  = LCC_EN | LCC_RXEN;
    LC_REG(LC_T1, LC_CTRL)  = LCC_EN | LCC_TXEN;
    LT1DATA = 0xFFu;
    while (!(LR1STAT & LCS_RXF)) {}
    while (LT1STAT & LCS_BUSY) {}
    v = LR1DATA;
    LC_REG(LC_T1, LC_CTRL)  = 0u;
    LC_REG(LC_R1, LC_CTRL)  = 0u;
    return v;
#endif
}

static NOINLINE void swd_xfer_once(uint8_t tr) {
    uint8_t p = (uint8_t)(tr ^ (tr >> 1) ^ (tr >> 2) ^ (tr >> 3)) & 1u;
    uint8_t hdr = (uint8_t)(0x81u | ((tr & 0x01u) << 1) | ((tr & 0x02u) << 1) | ((tr & 0x0Cu) << 1) | (p << 5));

    swd_tx_byte(hdr);
    swd_trn_cycle(0u);

    uint8_t ack = swd_rx_bit();
    ack |= (uint8_t)(swd_rx_bit() << 1);
    ack |= (uint8_t)(swd_rx_bit() << 2);

    if (ack != 0x01u) {
        swd_trn_cycle(1u);
        swd_ack = ack;
        return;
    }

    uint8_t i;
    if (tr & 0x02u) {
        for (i = 0u; i < 4u; i++)
            swd_w[i] = swd_rx_byte();
        uint8_t rpar = swd_rx_bit();
        swd_trn_cycle(1u);
        if (rpar != parity4())
            ack = 0x08u;
    } else {
        swd_trn_cycle(1u);
        for (i = 0u; i < 4u; i++)
            swd_tx_byte(swd_w[i]);
        swd_tx_bit(parity4());
    }

    i = swd_idle_cyc;
    if (i) {
        PORT &= (uint8_t)~SWD_DIO_MASK;
        DDR  |= SWD_DIO_MASK;
        while (i--)
            swd_pulse_clk();
    }
    swd_ack = ack;
}

static NOINLINE void swd_cmd_xfer(uint8_t is_block) {
    (void)rx_get(); /* dap_index */
    uint8_t count = rx_get();
    uint8_t fixed_tr = 0u;
    if (is_block) {
        uint8_t cnt_hi = rx_get();
        if (cnt_hi) count = 16u;
        fixed_tr = rx_get();
    }

    uint8_t *hdr_p = tx_p;
    tx_put(0u); /* done placeholder */
    if (is_block)
        tx_put(0u); /* done_hi */
    tx_put(0u); /* ack placeholder */

    uint8_t done = 0u;
    swd_ack = 0u;
    while (done < count) {
        uint8_t tr;
        if (is_block) {
            tr = fixed_tr;
        } else {
            if (!rx_rem) break;
            tr = rx_get();
        }
        if (!(tr & 0x02u)) {
            if (rx_rem < 4u) break;
            for (uint8_t i = 0u; i < 4u; i++)
                swd_w[i] = rx_get();
        } else if (tx_len > 60u) {
            break;
        }

        uint8_t retry = swd_wait_retry;
        do {
            swd_xfer_once(tr);
        } while (swd_ack == 0x02u && retry--);

        if (swd_ack != 0x01u)
            break;
        if (tr & 0x02u) {
            for (uint8_t i = 0u; i < 4u; i++)
                tx_put(swd_w[i]);
        }
        done++;
    }

    hdr_p[0] = done;
    hdr_p[is_block ? 2 : 1] = swd_ack;
}

static NOINLINE void swd_cmd_pins(void) {
    if (rx_rem >= 2u) {
        uint8_t val = rx_get();
        uint8_t sel = rx_get();
        if (sel & 0x01u) {
            DDR |= SWD_CLK_MASK;
            if (val & 0x01u) PORT |= SWD_CLK_MASK;
            else             PORT &= (uint8_t)~SWD_CLK_MASK;
        }
        if (sel & 0x02u) {
            DDR |= SWD_DIO_MASK;
            if (val & 0x02u) PORT |= SWD_DIO_MASK;
            else             PORT &= (uint8_t)~SWD_DIO_MASK;
        }
        if (sel & 0x80u) {
            PORT &= (uint8_t)~SWD_RST_MASK;
            if (val & 0x80u) DDR &= (uint8_t)~SWD_RST_MASK;
            else             DDR |= SWD_RST_MASK;
        }
    }
    swd_dly();
    uint8_t pr = PINR;
    uint8_t cur = 0u;
    if (pr & SWD_CLK_MASK) cur |= 0x01u;
    if (pr & SWD_DIO_MASK) cur |= 0x02u;
    if (pr & SWD_RST_MASK) cur |= 0x80u;
    tx_put(cur);
}

static NOINLINE void swd_cmd_seq(void) {
    uint16_t nbits = rx_get();
    if (!nbits) nbits = 256u;
    DDR |= SWD_DIO_MASK;
    while (nbits && rx_rem) {
        uint8_t b = rx_get();
        if (nbits >= 8u) {
            swd_tx_byte(b);
            nbits -= 8u;
        } else {
            while (nbits--) {
                swd_tx_bit(b);
                b >>= 1;
            }
            break;
        }
    }
    tx_put(0u);
}

void swd_init(void) {
    swd_trn_clks   = 1u;
    swd_idle_cyc   = 0u;
    swd_wait_retry = 16u;
#ifdef CHANGELING_ALPHA_LITE
    swd_delay_cnt  = 2u;
#else
    static const uint8_t cfg_t1[LC_NREG] = {
        0u, LCP_OEM_DDR,
        LCO_OUTSEL(SWD_DIO_PIN) | LCO_OUTEN | LCO_NSEL(SWD_CLK_PIN) | LCO_NEN,
        LCK_NFN, LCT_TWOPH, 0u, 4u, 0u, 0u, LUT_ENC_NRZ, LCH_LEN(8) | LCH_LSBF,
        0u, 0u, 0u, 0u
    };
    static const uint8_t cfg_r1[LC_NREG] = {
        0u, LCP_INSEL(SWD_DIO_PIN), 0u, 0u, LCT_TRIG_PAIR,
        0u, 0u, 0u, LUT_DEC_LEVEL, 0u, LCH_LEN(8) | LCH_LSBF,
        0u, 0u, 0u, 0u
    };
    swd_delay_cnt = 4u;
    lc_setup(LC_T1, cfg_t1);
    lc_setup(LC_R1, cfg_r1);
#endif
    DDR  &= (uint8_t)~(SWD_CLK_MASK | SWD_DIO_MASK | SWD_RST_MASK);
    PORT &= (uint8_t)~(SWD_CLK_MASK | SWD_RST_MASK);
    PORT |= SWD_DIO_MASK;
}

uint8_t swd_process_cmd(const uint8_t *req, uint8_t req_len, uint8_t *resp) {
    if (!req_len)
        return 0u;

    rx_p = req;
    rx_rem = req_len;
    tx_p = resp;
    tx_len = 0u;

    uint8_t cmd = rx_get();
    tx_put(cmd);

    if (cmd == 0x02u) {
        uint8_t port = rx_get();
        if (port <= 1u) {
            PORT &= (uint8_t)~(SWD_CLK_MASK | SWD_RST_MASK);
            PORT |= SWD_DIO_MASK;
            DDR  |= (SWD_CLK_MASK | SWD_DIO_MASK);
            DDR  &= (uint8_t)~SWD_RST_MASK;
            tx_put(0x01u);
        } else {
            tx_put(0x00u);
        }
    } else if (cmd == 0x03u) {
#ifndef CHANGELING_ALPHA_LITE
        LC_REG(LC_T1, LC_CTRL) = 0u;
        LC_REG(LC_R1, LC_CTRL) = 0u;
#endif
        DDR &= (uint8_t)~(SWD_CLK_MASK | SWD_DIO_MASK | SWD_RST_MASK);
        tx_put(0x00u);
    } else if (cmd == 0x04u) {
        swd_idle_cyc = rx_get();
        uint8_t wl = rx_get();
        uint8_t wh = rx_get();
        swd_wait_retry = wh ? 255u : wl;
        tx_put(0x00u);
    } else if (cmd == 0x05u) {
        swd_cmd_xfer(0u);
    } else if (cmd == 0x06u) {
        swd_cmd_xfer(1u);
    } else if (cmd == 0x10u) {
        swd_cmd_pins();
    } else if (cmd == 0x11u) {
        (void)rx_get();
        (void)rx_get();
        uint8_t b2 = rx_get();
        uint8_t b3 = rx_get();
#ifdef CHANGELING_ALPHA_LITE
        swd_delay_cnt = (b3 || b2 >= 45u) ? 1u : (b2 >= 15u ? 4u : 16u);
#else
        swd_delay_cnt = (b3 || b2 >= 100u) ? 4u : (b2 >= 45u ? 8u : (b2 >= 15u ? 30u : 60u));
#endif
        tx_put(0x00u);
    } else if (cmd == 0x12u) {
        swd_cmd_seq();
    } else if (cmd == 0x13u) {
        swd_trn_clks = (uint8_t)((rx_get() & 0x03u) + 1u);
        tx_put(0x00u);
    } else {
        resp[0] = 0xFFu;
        return 1u;
    }

    return tx_len;
}

#ifndef CHANGELING_ALPHA_LITE
/* Standalone Core 1 entry point on dual-core ARCH=alpha. */
int main(void) {
    while (IPC_C0_READY != 0xA5u) {}
    swd_init();
    IPC_C1_READY = 0xA5u;

    for (;;) {
        if (IPC_STATE == IPC_REQ_READY) {
            IPC_RESP_LEN = swd_process_cmd((const uint8_t *)IPC_REQ_BUF,
                                           IPC_REQ_LEN,
                                           (uint8_t *)IPC_RESP_BUF);
            IPC_STATE = IPC_RESP_READY;
        }
    }
}
#endif
