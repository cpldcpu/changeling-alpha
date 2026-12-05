/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- WS2812 RGB LED emulation for Changeling-alpha-lite and Changeling-alpha.
 *
 * The chip behaves like a WS2812 / WS2812B LED in a chain, with one line cell pair (pair 0):
 *   - receive cell 0 decodes DIN (uio[0]) with 800 kHz pulse-width timing: a rising edge starts a timer, the level 0.6 us later
 *     is the bit. After the last bit, 2.5 us without an edge sets the idle flag.
 *   - the first 24 bits of a frame (green, red, blue, most significant bit first) are the colour of this LED. Transmit cell 0 is
 *     linked to the receive cell of the pair: from the 25th bit on it sends one bit for each received bit on DOUT (uio[1]) with
 *     new pulse widths (T1H 0.8 us, T0H 0.4 us). The next LED in the chain sees a clean signal.
 *   - a line that stays low for 50 us is the reset: the colour is latched and appears on the three PWM outputs
 *     uo_out[5] red, uo_out[6] green, uo_out[7] blue (14.6 kHz, 8 bit). The next frame starts at the first LED again.
 * A pause shorter than the reset time inside a frame is nothing special: the data goes on.
 *
 * Pinout: uio[0] DIN, uio[1] DOUT, uo_out[5:7] PWM0..2.
 */

#include <changeling.h>

#define DIN_PIN         0u
#define DOUT_PIN        1u
#define T1H             48u     /* 0.8 us at 60 MHz */
#define T0H             24u     /* 0.4 us */
#define MIN_PERIOD      70u     /* shortest period of a forwarded bit, 1.17 us */
#define SAMPLE          36u     /* 0.6 us after the rising edge: high = 1 */
#define IDLE_CYCLES     150u    /* 2.5 us without an edge: end of the data */
#define RESET_TICKS     3000u   /* 50 us at 60 MHz */

static const uint8_t cfg_rx[LC_NREG] = {
    LCC_EN | LCC_RXEN, LCP_INSEL(DIN_PIN), 0u, 0u,
    LCT_EDGE_RISE | LCT_ACC_WAIT | LCT_STOP_SAMPLE,
    SAMPLE, IDLE_CYCLES, 0u, LUT_DEC_LEVEL, 0u, LCH_LEN(8),
    0u, 0u, LCS_RXF | LCS_IDLE, 0u
};
static const uint8_t cfg_fwd[LC_NREG] = {
    LCC_EN, LCP_OEM_ON, LCO_OUTSEL(DOUT_PIN) | LCO_OUTEN, 0u,
    LCT_TRIG_PAIR,
    T1H, MIN_PERIOD, T0H, 0u, LUT_ENC_NRZ, LCH_LEN(8) | LCH_SRC | LCH_CMP,
    0u, 0u, 0u, 0u
};

int main(void) {
    uint8_t col[3] = {0u, 0u, 0u};
    uint8_t n = 0u, st, b;

    clk_use_ext(1u, 0u);
    PWMTOP = 255u;
    PWMC   = PWMC_PS(4) | PWMC_EN(0) | PWMC_EN(1) | PWMC_EN(2);
    lc_setup(LC_T0, cfg_fwd);
    lc_setup(LC_R0, cfg_rx);

    for (;;) {
        wait_for(EV_LR0);
        st = LR0STAT;
        if (st & LCS_RXF) {
            b = LR0DATA;
            if (n < 3u)
                col[n] = b;
            if (n < 255u)
                n++;
            if (n == 3u)
                LC_REG(LC_T0, LC_CTRL) = LCC_EN | LCC_TXEN;     /* forward from the 25th bit on */
        }
        if (st & LCS_OVR)
            LR0STAT = LCS_OVR;
        if ((st & LCS_IDLE) && !(st & LCS_RXF)) {
            LR0STAT = LCS_IDLE;
            if (n == 0u)
                continue;
            /* the line is low: is it the reset? A new bit within 50 us means the frame goes on. */
            uint16_t t0 = time_now();
            while ((uint16_t)(time_now() - t0) < RESET_TICKS) {
                if (LR0STAT & LCS_RXF)
                    break;
            }
            if (LR0STAT & LCS_RXF)
                continue;
            LC_REG(LC_T0, LC_CTRL) = LCC_EN;                    /* frame over: stop forwarding, latch the colour */
            if (n >= 3u) {
                PWM0 = col[1];                                  /* red   */
                PWM1 = col[0];                                  /* green */
                PWM2 = col[2];                                  /* blue  */
            }
            n = 0u;
        }
    }
}
