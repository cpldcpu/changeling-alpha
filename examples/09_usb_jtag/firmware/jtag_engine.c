/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * jtag_engine.c -- Compact DirtyJTAG v2 JTAG engine (zero-stack-frame avrtiny pattern).
 *
 * - ARCH=alpha-lite: bit-bang JTAG on uio[2..6] (TCK/TDI/TDO/TMS/nTRST).
 * - ARCH=alpha: standalone Core 1 using Pair 1 (LC_T1/LC_R1, MSB-first LEN=8) for fast byte shifts.
 *
 * CRITICAL: Never clobber DDR[1:0] / PORT[1:0], which USB-FS active-J rearm uses!
 */

#include <changeling.h>
#include "ipc.h"

#define NOINLINE __attribute__((noinline))

/* DirtyJTAG v2 command IDs & flags */
#define DJTAG_CMD_INFO      0x00u
#define DJTAG_CMD_FREQ      0x01u
#define DJTAG_CMD_SETSIG    0x02u
#define DJTAG_CMD_XFER      0x03u
#define DJTAG_CMD_CLK       0x04u
#define DJTAG_FLAG_NO_READ  0x80u
#define DJTAG_FLAG_EXTEND   0x40u
#define DJTAG_FLAG_READOUT  0x80u

/* DirtyJTAG signal bit positions */
#define DJTAG_SIG_TCK       (1u << 1)
#define DJTAG_SIG_TDI       (1u << 2)
#define DJTAG_SIG_TDO       (1u << 3)
#define DJTAG_SIG_TMS       (1u << 4)
#define DJTAG_SIG_TRST      (1u << 5)

static const uint8_t *rx_p;
static uint8_t rx_rem;
static uint8_t *tx_p;
static uint8_t tx_len;
static uint8_t jtag_delay_cnt;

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

static NOINLINE void jtag_dly(void) {
    uint8_t n = jtag_delay_cnt;
    while (n--)
        __asm__ __volatile__("");
}

/* Shift 1 bit MSB-first style: set TDI, sample TDO before/on TCK rising edge, return bit in LSB */
static NOINLINE uint8_t jtag_bit(uint8_t tdi_val) {
    if (tdi_val & 0x80u) PORT |= JTAG_TDI_MASK;
    else                 PORT &= (uint8_t)~JTAG_TDI_MASK;
    jtag_dly();
    PORT |= JTAG_TCK_MASK;
    jtag_dly();
    uint8_t tdo = (PINR & JTAG_TDO_MASK) ? 1u : 0u;
    PORT &= (uint8_t)~JTAG_TCK_MASK;
    return tdo;
}

static NOINLINE uint8_t jtag_xfer_byte(uint8_t tx) {
#ifdef CHANGELING_ALPHA_LITE
    uint8_t rx = 0u;
    for (uint8_t i = 0u; i < 8u; i++) {
        rx = (uint8_t)((rx << 1) | jtag_bit(tx));
        tx <<= 1;
    }
    return rx;
#else
    uint8_t rx;
    LC_REG(LC_T1, LC_B_REG) = jtag_delay_cnt;
    LC_REG(LC_R1, LC_CTRL)  = LCC_EN | LCC_RXEN;
    LC_REG(LC_T1, LC_CTRL)  = LCC_EN | LCC_TXEN;
    LT1DATA = tx;
    while (!(LR1STAT & LCS_RXF)) {}
    while (LT1STAT & LCS_BUSY) {}
    rx = LR1DATA;
    LC_REG(LC_T1, LC_CTRL)  = 0u;
    LC_REG(LC_R1, LC_CTRL)  = 0u;
    return rx;
#endif
}

static NOINLINE void jtag_cmd_info(void) {
    static const char ver[7] = "DJTAG2\n";
    for (uint8_t i = 0u; i < 7u; i++)
        tx_put((uint8_t)ver[i]);
    tx_put(0u);
    tx_put(0u);
    tx_put(0u);
}

static NOINLINE void jtag_cmd_setsig(void) {
    uint8_t mask = rx_get();
    uint8_t val  = rx_get();
    if (mask & DJTAG_SIG_TCK) {
        if (val & DJTAG_SIG_TCK) PORT |= JTAG_TCK_MASK;
        else                     PORT &= (uint8_t)~JTAG_TCK_MASK;
    }
    if (mask & DJTAG_SIG_TDI) {
        if (val & DJTAG_SIG_TDI) PORT |= JTAG_TDI_MASK;
        else                     PORT &= (uint8_t)~JTAG_TDI_MASK;
    }
    if (mask & DJTAG_SIG_TMS) {
        if (val & DJTAG_SIG_TMS) PORT |= JTAG_TMS_MASK;
        else                     PORT &= (uint8_t)~JTAG_TMS_MASK;
    }
    if (mask & DJTAG_SIG_TRST) {
        /* Active-low nTRST: signal high releases nTRST=1, low asserts nTRST=0 */
        if (val & DJTAG_SIG_TRST) PORT |= JTAG_TRST_MASK;
        else                      PORT &= (uint8_t)~JTAG_TRST_MASK;
    }
}

static NOINLINE void jtag_cmd_clk(uint8_t cmd) {
    uint8_t sigs = rx_get();
    uint8_t nclk = rx_get();
    uint8_t tdo  = 0u;

    if (sigs & DJTAG_SIG_TDI) PORT |= JTAG_TDI_MASK;
    else                      PORT &= (uint8_t)~JTAG_TDI_MASK;
    if (sigs & DJTAG_SIG_TMS) PORT |= JTAG_TMS_MASK;
    else                      PORT &= (uint8_t)~JTAG_TMS_MASK;

    while (nclk--) {
        jtag_dly();
        PORT |= JTAG_TCK_MASK;
        jtag_dly();
        tdo = (PINR & JTAG_TDO_MASK) ? 1u : 0u;
        PORT &= (uint8_t)~JTAG_TCK_MASK;
    }

    if (cmd & DJTAG_FLAG_READOUT)
        tx_put(tdo);
}

static NOINLINE void jtag_cmd_xfer(uint8_t cmd) {
    uint16_t nbits = rx_get();
    if (cmd & DJTAG_FLAG_EXTEND)
        nbits += 256u;

    while (nbits && rx_rem) {
        uint8_t b = rx_get();
        if (nbits >= 8u) {
            uint8_t r = jtag_xfer_byte(b);
            if (!(cmd & DJTAG_FLAG_NO_READ))
                tx_put(r);
            nbits -= 8u;
        } else {
            uint8_t r = 0u;
            uint8_t rem = (uint8_t)nbits;
            for (uint8_t i = 0u; i < rem; i++) {
                r = (uint8_t)((r << 1) | jtag_bit(b));
                b <<= 1;
            }
            /* Left-align partial MSB-first result as DirtyJTAG expects */
            r <<= (uint8_t)(8u - rem);
            if (!(cmd & DJTAG_FLAG_NO_READ))
                tx_put(r);
            break;
        }
    }
}

void jtag_init(void) {
#ifdef CHANGELING_ALPHA_LITE
    jtag_delay_cnt = 1u;
#else
    static const uint8_t cfg_t1[LC_NREG] = {
        0u, LCP_OEM_DDR,
        LCO_OUTSEL(JTAG_TDI_PIN) | LCO_OUTEN | LCO_NSEL(JTAG_TCK_PIN) | LCO_NEN,
        LCK_NFN, LCT_TWOPH, 0u, 4u, 0u, 0u, LUT_ENC_NRZ, LCH_LEN(8),
        0u, 0u, 0u, 0u
    };
    static const uint8_t cfg_r1[LC_NREG] = {
        0u, LCP_INSEL(JTAG_TDO_PIN), 0u, 0u, LCT_TRIG_PAIR,
        0u, 0u, 0u, LUT_DEC_LEVEL, 0u, LCH_LEN(8),
        0u, 0u, 0u, 0u
    };
    jtag_delay_cnt = 4u;
    lc_setup(LC_T1, cfg_t1);
    lc_setup(LC_R1, cfg_r1);
#endif
    PORT &= (uint8_t)~(JTAG_TCK_MASK | JTAG_TDI_MASK | JTAG_TMS_MASK);
    PORT |= JTAG_TRST_MASK;
    DDR  &= (uint8_t)~JTAG_TDO_MASK;
    DDR  |= (JTAG_TCK_MASK | JTAG_TDI_MASK | JTAG_TMS_MASK | JTAG_TRST_MASK);
}

uint8_t jtag_process_cmd(const uint8_t *req, uint8_t req_len, uint8_t *resp) {
    rx_p = req;
    rx_rem = req_len;
    tx_p = resp;
    tx_len = 0u;

    while (rx_rem) {
        uint8_t cmd = rx_get();
        uint8_t op = cmd & 0x0Fu;
        if (op == DJTAG_CMD_INFO) {
            jtag_cmd_info();
        } else if (op == DJTAG_CMD_FREQ) {
            uint8_t fhi = rx_get();
            (void)rx_get();
#ifdef CHANGELING_ALPHA_LITE
            jtag_delay_cnt = (fhi >= 4u) ? 1u : (fhi >= 1u ? 4u : 12u);
#else
            jtag_delay_cnt = (fhi >= 24u) ? 4u : (fhi >= 8u ? 8u : 30u);
#endif
        } else if (op == DJTAG_CMD_SETSIG) {
            jtag_cmd_setsig();
        } else if (op == DJTAG_CMD_XFER) {
            jtag_cmd_xfer(cmd);
        } else if (op == DJTAG_CMD_CLK) {
            jtag_cmd_clk(cmd);
        } else {
            break;
        }
    }

    return tx_len;
}

#ifndef CHANGELING_ALPHA_LITE
/* Standalone Core 1 entry point on dual-core ARCH=alpha. */
int main(void) {
    while (IPC_C0_READY != 0xA5u) {}
    jtag_init();
    IPC_C1_READY = 0xA5u;

    for (;;) {
        if (IPC_STATE == IPC_REQ_READY) {
            IPC_RESP_LEN = jtag_process_cmd((const uint8_t *)IPC_REQ_BUF,
                                            IPC_REQ_LEN,
                                            (uint8_t *)IPC_RESP_BUF);
            IPC_STATE = IPC_RESP_READY;
        }
    }
}
#endif
