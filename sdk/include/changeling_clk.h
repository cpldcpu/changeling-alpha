/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * changeling_clk.h -- Clocking, divider, and internal oscillator trim helpers.
 */

#ifndef CHANGELING_CLK_H
#define CHANGELING_CLK_H

#ifndef __ASSEMBLER__
#include <stdint.h>

static inline void clk_set_ctl(uint8_t val) {
    prot_write(REG_CLKCTL, val);
}

static inline uint8_t clk_get_ctl(void) {
    return *(const volatile uint8_t *)(uint16_t)REG_CLKCTL;
}

static inline void clk_set_div(uint8_t cdiv, uint8_t pdiv) {
    prot_write(REG_CLKCDIV, cdiv);
    CLKPDIV = pdiv;
}

/* Stay on external clock and set core/peripheral dividers (cdiv=0 allowed only <= 30 MHz). */
static inline void clk_use_ext(uint8_t cdiv, uint8_t pdiv) {
    clk_set_div(cdiv, pdiv);
}

/* Start internal analog ring oscillator with initial trim, wait for OSCRUN, switch to internal clock. */
static inline void clk_use_int_ring(uint8_t trim, uint8_t cdiv, uint8_t pdiv) {
    OSCTRIM = trim;
    clk_set_div(cdiv, pdiv);
    clk_set_ctl(CKC_OSCEN);
    while (!(CLKSTAT & CKS_OSCRUN)) {}
    clk_set_ctl(CKC_OSCEN | CKC_SRC);
    while (!(CLKSTAT & CKS_SRC)) {}
}

/* Trim internal ring oscillator against USB LS 1 ms Keep-Alive SE0s on Pair 0.
 * Wait until MVALID reports |TRCNT - target| <= lock_err, then tighten TRWIN = track_win. */
static inline void clk_trim_usb_keepalive(uint16_t target, uint8_t init_win,
                                          uint16_t lock_err, uint8_t track_win) {
    TRTGT = target;
    TRWIN = init_win;
    clk_set_ctl(CKC_REF_CELL | CKC_LOOP | CKC_OSCEN | CKC_SRC);

    for (;;) {
        if (LR0STAT & LCS_EOP)
            LR0STAT = LCS_EOP;
        if (CLKSTAT & CKS_MVALID) {
            uint16_t cnt = TRCNT;
            uint16_t err = (cnt >= target) ? (cnt - target) : (target - cnt);
            if (err <= lock_err)
                break;
        }
    }
    TRWIN = track_win;
}

/* Lock internal ring oscillator to USB Full-Speed 1.000 ms SOF EOPs on Pair 0.
 * Uses shift-based proportional jumps during initial coarse lock, then enables tight
 * hardware tracking (TRWIN = track_win). Assumes Pair 0 RX is initialized for USB FS. */
static inline void clk_trim_usb_fs_sof(uint16_t target, uint16_t lock_err, uint8_t track_win) {
    TRTGT = target;
    TRWIN = 0u;
    clk_set_ctl(CKC_REF_CELL | CKC_OSCEN | CKC_SRC);
    TRINT = TRINT_MEAS;

    for (;;) {
        uint8_t st = LR0STAT;
        if (st & LCS_RXF)
            (void)LR0DATA;
        if (st & LCS_EOP)
            LR0STAT = LCS_EOP;
        if (CLKSTAT & CKS_MDONE) {
            uint16_t cnt = TRCNT;
            TRINT = TRINT_MEAS;
            uint8_t slow = (cnt < target) ? 1u : 0u;
            uint16_t aerr = slow ? (uint16_t)(target - cnt) : (uint16_t)(cnt - target);
            if (aerr <= lock_err)
                break;
            uint8_t step = (uint8_t)((aerr + 128u) >> 8);
            if (step == 0u)
                step = 1u;
            uint8_t cur = OSCTRIM;
            if (slow) {
                uint16_t nt = (uint16_t)cur + step;
                OSCTRIM = (nt > 255u) ? 255u : (uint8_t)nt;
            } else {
                OSCTRIM = (step > cur) ? 0u : (uint8_t)(cur - step);
            }
        }
    }

    while (LR0STAT & LCS_RXF)
        (void)LR0DATA;
    LR0STAT = LCS_EOP;
    TRWIN = track_win;
    clk_set_ctl(CKC_REF_CELL | CKC_LOOP | CKC_OSCEN | CKC_SRC);
}

/* ---- Stop mode (low power) ----
 * With LPC_STOP set and all cores waiting the system clock is gated off. What ends the stop:
 *   - the low-frequency timer: (periods) periods of the ~98.6 kHz relaxation oscillator, prescaled by 2^ps, sets EV_TRIM and LPS_LF
 *   - a change on a pin of PCMSK (EV_PC)
 *   - the host link (CS_N low); the stop continues when the access is over
 * wait_for() must name the events that are expected, otherwise the core waits for ever (and sleeps ever deeper). Writing
 * LPC_STOP while a wake is pending does not stop the clock. LPC_STOP is cleared by the timer or pin wake; lp_clear() clears
 * the timer flag, which otherwise ends every later stop at once. Timer and prescaler are set with the timer off.
 */
static uint8_t lp_ctl;                /* set by lp_init() or lp_timer() */

/* Stop on pin changes and the host link only (no timer). Call it before lp_stop() if lp_timer() is not used. */
static inline void lp_init(void) {
    lp_ctl = LPC_WKHOST;
}

static inline void lp_timer(uint16_t periods, uint8_t ps) {
    prot_write(REG_LPCTL, LPC_WKHOST);
    LFCMP = (uint16_t)(periods - 1u);
    lp_ctl = (uint8_t)(LPC_LFRUN | LPC_WKHOST | LPC_PS(ps));
    prot_write(REG_LPCTL, lp_ctl);
}

static inline void lp_clear(void) {
    LPSTAT = LPS_LF;
}

static inline void lp_stop(uint16_t events) {
    prot_write(REG_LPCTL, (uint8_t)(lp_ctl | LPC_STOP));
    wait_for(events);
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_CLK_H */
