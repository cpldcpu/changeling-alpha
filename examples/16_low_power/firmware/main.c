/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- Low-power node with stop mode for Changeling-alpha-lite and Changeling-alpha.
 *
 * The core sleeps with the system clock gated off. Two things wake it:
 *   - the low-frequency timer, a counter on the ~98.6 kHz relaxation oscillator (lp_timer(): every second)
 *   - a button on uio[0] (pin change, PCMSK)
 * On each timer wake the firmware pulses uo_out[3] (stands for a measurement or a radio packet) and counts it. A button press
 * is counted and reported through the host-link mailbox. uo_out[4] is high while the core runs.
 *
 * The host link (CS_N low) also restarts the clock, for as long as the access lasts.
 *
 * Build with -DSIM_FAST for the testbench: a wake every 5 periods of the relaxation oscillator (50.7 us) instead of 1 s.
 */

#include <changeling.h>

#define BTN_MASK    0x01u       /* uio[0] */
#define LED_WAKE    0x08u       /* PORTC: uo_out[3], pulse at each timer wake */
#define LED_AWAKE   0x10u       /* PORTC: uo_out[4], high while the core runs */

#ifdef SIM_FAST
#define WAKE_PERIODS    5u      /* 5 periods of 10.14 us */
#define WAKE_PS         0u
#else
#define WAKE_PERIODS    49300u  /* 49300 ticks of 2 periods = 1.0 s at 98.6 kHz */
#define WAKE_PS         1u
#endif

static void put_hex8(uint8_t v) {
    for (uint8_t i = 0u; i < 2u; i++) {
        uint8_t n = (uint8_t)((i == 0u ? v >> 4 : v) & 0x0Fu);
        mbx_putc((char)(n < 10u ? (uint8_t)('0' + n) : (uint8_t)('A' + n - 10u)));
    }
}

int main(void) {
    uint8_t n_tmr = 0u, n_btn = 0u;

    clk_use_ext(1u, 0u);
    PORTC = LED_AWAKE;
    PCMSK = BTN_MASK;
    mbx_puts("LOW POWER READY\n");

    lp_timer(WAKE_PERIODS, WAKE_PS);

    for (;;) {
        lp_clear();
        IFRL = EV_TRIM | EV_PC;                 /* a wake that arrives from here on is not lost */
        PORTC &= (uint8_t)~LED_AWAKE;
        lp_stop(EV_TRIM | EV_PC);               /* the clock is off until a wake */
        PORTC |= LED_AWAKE;

        uint8_t ev = IFRL;
        if (ev & EV_TRIM) {
            n_tmr++;
            PORTC |= LED_WAKE;
            PORTC &= (uint8_t)~LED_WAKE;
        }
        if ((ev & EV_PC) && (PINR & BTN_MASK)) {
            n_btn++;
            mbx_puts("BTN ");
            put_hex8(n_btn);
            mbx_puts(" TMR ");
            put_hex8(n_tmr);
            mbx_putc('\n');
        }
    }
}
