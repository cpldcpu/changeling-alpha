/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * examples/21_dmx512_fixture -- DMX512-A 250 kbaud 3-channel RGB dimmer fixture.
 *
 * Works identically on ARCH=alpha-lite and ARCH=alpha at 60.000 MHz peripheral
 * clock / 30.000 MHz core clock (CLKCDIV=1).
 *
 * Zero-buffer streaming state machine: receives all 512 slots on-the-fly with
 * constant O(1) RAM usage.
 *
 * Pinout:
 *   uio[0]     DMX_RX  (LC_R0, 250 kbaud 8N2, LCH_SS + LCS_FERR Break detect)
 *   ui_in[7:5] DIP switch selecting base address: base = 1 + 8 * ((PINB >> 5) & 7)
 *   uo_out[3]  ACT_LED (toggles when base..base+2 are latched)
 *   uo_out[5]  PWM0    (Red,   slot base)
 *   uo_out[6]  PWM1    (Green, slot base + 1)
 *   uo_out[7]  PWM2    (Blue,  slot base + 2)
 */

#include <changeling.h>

#define DMX_RX_MASK     0x01u
#define ACT_LED_MASK    0x08u

/* 60 MHz time_now(): 40 us after stop bit (at ~38 us) => total Break >= 78 us. */
#define BREAK_HOLD_TICKS 2400u

#define ST_IDLE         0u
#define ST_START        1u
#define ST_DATA         2u

int main(void) {
    /* 60.000 MHz peripherals, 30.000 MHz core (CLKCDIV=1). */
    clk_use_ext(1u, 0u);

    /* PWM0..2 on uo_out[5:7]: 60 MHz / 16 / 255 = 14.71 kHz, exact 0..255 duty. */
    PWMTOP = 254u;
    PWM0 = 0u;
    PWM1 = 0u;
    PWM2 = 0u;
    PWMC = (uint8_t)(PWMC_PS(4) | PWMC_EN(0) | PWMC_EN(1) | PWMC_EN(2));

    /* LC_R0: 60 MHz / 2 = 30 MHz (PRE=1). 250 kbaud => B=120 (4.0 us/bit), A=60 (B/2 for LCH_SS). */
    const uint8_t dmx_cfg[LC_NREG] = {
        (uint8_t)(LCC_EN | LCC_RXEN | LCC_PRE(1)),
        (uint8_t)(LCP_INSEL(0) | LCP_FILT_3),
        0u,
        0u,
        (uint8_t)(LCT_EDGE_FALL | LCT_ACC_WAIT | LCT_STOP_FRAME),
        60u,
        120u,
        0u,
        LUT_DEC_LEVEL,
        0u,
        (uint8_t)(LCH_LEN(8) | LCH_LSBF | LCH_SS),
        0u,
        0u,
        LCS_RXF,
        0u
    };
    lc_setup(LC_R0, dmx_cfg);

    uint8_t  state = ST_IDLE;
    uint16_t base = 1u;
    uint16_t slot = 1u;
    uint8_t  r = 0u, g = 0u;

    for (;;) {
        if (!(LR0STAT & (uint8_t)(LCS_RXF | LCS_FERR))) {
            wait_for(EV_LR0);
        }

        uint8_t st = LR0STAT;
        uint8_t b  = LR0DATA;

        if (st & LCS_FERR) {
            LR0STAT = (uint8_t)(LCS_FERR | LCS_OVR);
            if (b == 0u) {
                uint16_t t0 = time_now();
                uint8_t held_low = 1u;
                while ((uint16_t)(time_now() - t0) < BREAK_HOLD_TICKS) {
                    if (PINR & DMX_RX_MASK) {
                        held_low = 0u;
                        break;
                    }
                }
                if (held_low) {
                    /* Wait for Mark After Break (MAB) high level. */
                    while (!(PINR & DMX_RX_MASK)) {}
                    /* Drain any stray byte latched at the end of Break. */
                    while (LR0STAT & (uint8_t)(LCS_RXF | LCS_FERR)) {
                        (void)LR0DATA;
                        LR0STAT = (uint8_t)(LCS_FERR | LCS_OVR);
                    }
                    state = ST_START;
                } else {
                    state = ST_IDLE;
                }
            } else {
                state = ST_IDLE;
            }
            continue;
        }

        if (st & LCS_OVR) {
            LR0STAT = LCS_OVR;
            state = ST_IDLE;
            continue;
        }

        if (state == ST_START) {
            if (b == 0u) {
                base = (uint16_t)(1u + (uint16_t)(((PINB >> 5) & 0x07u) << 3));
                slot = 1u;
                state = ST_DATA;
            } else {
                state = ST_IDLE;
            }
        } else if (state == ST_DATA) {
            if (slot == base) {
                r = b;
            } else if (slot == (uint16_t)(base + 1u)) {
                g = b;
            } else if (slot == (uint16_t)(base + 2u)) {
                PWM0 = r;
                PWM1 = g;
                PWM2 = b;
                PORTC ^= ACT_LED_MASK;
            }

            if (slot < 512u) {
                slot++;
            } else {
                state = ST_IDLE;
            }
        }
    }
}
