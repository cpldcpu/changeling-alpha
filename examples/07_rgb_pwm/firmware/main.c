/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- Interrupt-driven 3-channel RGB PWM rainbow + sleep() demo.
 *
 * Peripherals exercised:
 *   - 3-channel PWM (`PWM0..2` on `uo_out[5:7]`): Red, Green, Blue LED channels
 *   - 16-bit Timer 0 in CTC mode (`EV_OCA` interrupt): steps RGB palette every tick
 *   - Bidirectional pin change (`EV_PC` interrupt on `uio[0]`): pauses/resumes color fade
 *   - Low-power `sleep()` between interrupts (`core_wait[0] == 1`, `rdual.idle == 1`)
 *   - `PORTC` status LEDs (`uo_out[0]` reclaimed SPI MISO pin high, `uo_out[3]` paused,
 *     `uo_out[4]` timer tick heartbeat)
 *
 * Build with default timing for 60 MHz hardware (~14.7 kHz PWM, 100 Hz tick, ~7.65 s cycle),
 * or `-DSIM_FAST` for accelerated RTL simulation (64 clocks/PWM period, 1024 clocks/tick).
 */

#include <changeling.h>

#ifdef SIM_FAST
#define PWM_MAX     64u
#define PWM_PS_CFG  PWMC_PS(0)   /* 64 clocks per PWM period = 937.5 kHz @ 60 MHz */
#define STEP_INC    8u           /* 8 steps per sector -> 24 ticks full rainbow */
#define TIM_PS_CFG  TCR_PS(0)    /* 1:1 prescaler -> 60 MHz timer clock */
#define TIM_OCRA    1023u        /* 1024 clocks (16 PWM periods) per interrupt */
#else
#define PWM_MAX     255u
#ifdef CHANGELING_ALPHA_LITE
#define PWM_PS_CFG  PWMC_PS(3)   /* /8 prescaler -> 30 MHz / (8 * 255) = 14.7 kHz PWM */
#define TIM_PS_CFG  TCR_PS(5)    /* /32 prescaler -> 937.5 kHz timer clock */
#else
#define PWM_PS_CFG  PWMC_PS(4)   /* /16 prescaler -> 60 MHz / (16 * 255) = 14.7 kHz PWM */
#define TIM_PS_CFG  TCR_PS(6)    /* /64 prescaler -> 937.5 kHz timer clock */
#endif
#define STEP_INC    1u           /* 255 steps per sector -> 765 ticks (7.65 s) full cycle */
#define TIM_OCRA    9374u        /* 9375 ticks -> 100 Hz (10 ms) color update interrupt */
#endif

static volatile uint8_t sector;  /* 0: R->G, 1: G->B, 2: B->R */
static volatile uint8_t pos;     /* 0 .. PWM_MAX - STEP_INC */
static volatile uint8_t paused;  /* 0: running, 1: paused by button */

static void apply_rgb(void) {
    uint8_t s = sector;
    uint8_t p = pos;
    uint8_t inv = (uint8_t)(PWM_MAX - p);
    uint8_t r = 0u, g = 0u, b = 0u;

    if (s == 0u) {
        r = inv; g = p;
    } else if (s == 1u) {
        g = inv; b = p;
    } else {
        b = inv; r = p;
    }
    PWM0 = r;
    PWM1 = g;
    PWM2 = b;
}

/* Timer 0 Compare A interrupt: advance rainbow step unless paused, toggle OUT4 heartbeat.
 * Hardware automatically clears IFRL.OCA upon interrupt entry. */
ISR(VEC_OCA) {
    PORTC ^= 0x10u;
    if (!paused) {
        uint8_t next = (uint8_t)(pos + STEP_INC);
        if (next >= PWM_MAX) {
            next = 0u;
            uint8_t s = (uint8_t)(sector + 1u);
            sector = (s >= 3u) ? 0u : s;
        }
        pos = next;
        apply_rgb();
    }
}

/* Pin-change interrupt on uio[0]: rising edge toggles pause and reflects state on uo_out[3].
 * Hardware automatically clears IFRL.PC upon interrupt entry. */
ISR(VEC_PC) {
    if (PINR & 0x01u) {
        uint8_t p = (uint8_t)(paused ^ 1u);
        paused = p;
        if (p)
            PORTC |= 0x08u;
        else
            PORTC &= (uint8_t)~0x08u;
    }
}

int main(void) {
    /* Reclaimed uo_out[0] high (visible when CS_N=1), uo_out[3:4] low; uio[0] as input. */
    PORTC = 0x01u;
    DDR   = 0x00u;

    /* 3-channel double-buffered hardware PWM on uo_out[5:7]. */
    PWMTOP = (uint8_t)(PWM_MAX - 1u);
    apply_rgb();
    PWMC   = (uint8_t)(PWM_PS_CFG | PWMC_EN(0) | PWMC_EN(1) | PWMC_EN(2));

    /* Pin-change mask for uio[0] pause/resume button and clear any stale flags. */
    PCMSK = 0x01u;
    IFRL  = (uint8_t)(EV_OCA | EV_PC);

    /* 16-bit Timer 0 in CTC mode comparing against OCRA. */
    OCRA  = TIM_OCRA;
    TCNT  = 0u;
    TCR   = (uint8_t)(TCR_RUN | TCR_CTC | TIM_PS_CFG);

    /* Enable EV_OCA and EV_PC interrupts, then sleep forever between interrupts. */
    IERL = (uint8_t)(EV_OCA | EV_PC);
    sei();

    for (;;)
        sleep();
}
