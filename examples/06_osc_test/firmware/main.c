/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- Minimal standalone internal-oscillator bring-up & characterization demo.
 *
 * Tests both macros inside rpe_clk_analog (8-bit trimmed ring oscillator + ~98.6 kHz
 * relaxation oscillator), hardware frequency counter (TRCNT), hardware closed-loop
 * auto-trim (CKC_LOOP), CLKOUT (/16 on uo_out[1]), and DBG (clk_slow on uo_out[2]),
 * reporting over 115,200 8N1 UART on Pair 0 (uio[3]=TX, uio[2]=RX).
 */

#include <changeling.h>

#ifdef CHANGELING_ALPHA_LITE
/* 30.000 MHz ext -> 30 MHz periph; PRE=1, B=130 -> 260 cyc/bit = 115,385 bps. */
static const uint8_t cfg_uart_rx[LC_NREG] = LC_UART_RX(2, 1, 195, 130);
static const uint8_t cfg_uart_tx[LC_NREG] = LC_UART_TX(3, 1, 130);
#else
static const uint8_t cfg_uart_rx[LC_NREG] = LC_UART_RX(2, 0, 156, 104);
static const uint8_t cfg_uart_tx[LC_NREG] = LC_UART_TX(3, 0, 104);
#endif

static const uint8_t trim_table[8] = { 0u, 32u, 64u, 96u, 128u, 160u, 201u, 255u };

static uint8_t ref_mode;   /* CKC_REF_PIN (preferred) or CKC_REF_SLOW | CKC_RELAXEN */
static uint8_t relax_on;   /* 0 or CKC_RELAXEN */

static void uart_tx_flush(void) {
    while (LT0STAT & LCS_BUSY) {}
}

static void uart_putc(char c) {
    while (!(LT0STAT & LCS_TXE)) {}
    LT0DATA = (uint8_t)c;
}

static void uart_puts(const char *s) {
    while (*s)
        uart_putc(*s++);
}

static void uart_put_u16(uint16_t v) {
    static const uint16_t pow10[4] = { 10000u, 1000u, 100u, 10u };
    uint8_t started = 0u;
    for (uint8_t i = 0u; i < 4u; i++) {
        uint16_t d = pow10[i];
        uint8_t q = 0u;
        while (v >= d) {
            v -= d;
            q++;
        }
        if (q || started) {
            uart_putc((char)('0' + q));
            started = 1u;
        }
    }
    uart_putc((char)('0' + (uint8_t)v));
}

static void switch_clk(uint8_t ctl) {
    uint8_t want_int = (ctl & CKC_SRC) ? 1u : 0u;
    clk_set_ctl(ctl);
    if (ctl & CKC_OSCEN) {
        while (!(CLKSTAT & CKS_OSCRUN)) {}
    }
    while ((CLKSTAT & CKS_SRC) != want_int) {}
}

static void use_uart_clk(uint8_t allow_ext) {
    uart_tx_flush();
    if (allow_ext && (CLKSTAT & CKS_EXTP))
        switch_clk((uint8_t)(CKC_OSCEN | relax_on));
}

static uint16_t meas_periods(uint8_t ctl, uint8_t n_minus_1) {
    uart_tx_flush();
    switch_clk(ctl);
    TRWIN = 0u;
    TRINT = (uint8_t)(TRINT_MEAS | n_minus_1);
    for (uint16_t t = 0u; t < 60000u; t++) {
        if (CLKSTAT & CKS_MDONE)
            return TRCNT;
        __asm__ __volatile__("nop");
    }
    return 0u;
}

static void print_tc(const char *prefix, uint8_t trim, uint16_t cnt) {
    uart_puts(prefix);
    uart_puts("T=");
    uart_put_u16(trim);
    uart_puts(" C=");
    uart_put_u16(cnt);
    uart_puts("\r\n");
}

static uint16_t run_hw_loop_lock(uint16_t target) {
#ifdef CHANGELING_ALPHA_LITE
    OSCTRIM = 96u;
#else
    OSCTRIM = 180u;
#endif
    TRTGT   = target;
    TRWIN   = 0u;
    uart_tx_flush();
    switch_clk((uint8_t)(CKC_LOOP | ref_mode | CKC_OSCEN | CKC_SRC));
    TRINT = (uint8_t)(TRINT_MEAS | 7u);

    uint16_t cnt = 0u;
    for (uint8_t iter = 0u; iter < 96u; iter++) {
        uint16_t tmo;
        for (tmo = 0u; tmo < 60000u; tmo++) {
            if (CLKSTAT & CKS_MDONE)
                break;
        }
        if (tmo == 60000u)
            break;
        cnt   = TRCNT;
        TRINT = (uint8_t)(TRINT_MEAS | 7u);
        uint16_t err = (cnt >= target) ? (uint16_t)(cnt - target) : (uint16_t)(target - cnt);
        if (err <= 16u)
            break;
    }

    switch_clk((uint8_t)(ref_mode | CKC_OSCEN | CKC_SRC));
    return cnt;
}

int main(void) {
#ifdef CHANGELING_ALPHA_LITE
    clk_use_ext(0u, 0u);                /* 30 MHz ext -> 30 MHz core & periph */
#else
    clk_use_ext(1u, 4u);                /* 60 MHz ext -> 30 MHz core, 12 MHz periph */
#endif
    relax_on = 0u;

    lc_setup(LC_R0, cfg_uart_rx);
    lc_setup(LC_T0, cfg_uart_tx);
    CLKOUT = (uint8_t)(CLKOUT_EN | 3u); /* f_clk / 16 on uo_out[1] */
    DBGSEL = (uint8_t)(DBGSEL_EN | 15u);/* clk_slow on uo_out[2] */

    uart_puts("\r\nOSC_TEST\r\n");

    /* 1. Measure ~98.6 kHz relaxation oscillator against external 60 MHz clock (32 periods) */
    uint16_t relax_cnt = meas_periods((uint8_t)(CKC_REF_SLOW | CKC_RELAXEN | CKC_OSCEN), 31u);
    uart_puts("RELAX=");
    uart_put_u16(relax_cnt);
    uart_puts("\r\n");

    /* 2. Auto-detect external reference pin (ui_in[4]); fall back to clk_slow if absent */
    OSCTRIM = 128u;
    uint16_t probe = meas_periods((uint8_t)(CKC_REF_PIN | CKC_OSCEN | CKC_SRC), 31u);
    ref_mode = probe ? CKC_REF_PIN : (uint8_t)(CKC_REF_SLOW | CKC_RELAXEN);
    relax_on = (ref_mode & CKC_RELAXEN) ? CKC_RELAXEN : 0u;

    /* 3. Sweep 8 ring trim points (switch to EXT if present so UART stays 115.2k baud) */
    for (uint8_t i = 0u; i < 8u; i++) {
        uint8_t tr = trim_table[i];
        OSCTRIM = tr;
        uint16_t cnt = meas_periods((uint8_t)(ref_mode | CKC_OSCEN | CKC_SRC), 31u);
        use_uart_clk(1u);
        print_tc("", tr, cnt);
    }

    /* 4. Measure ring at nominal trim=201 with relaxation oscillator co-running (both_active) */
    OSCTRIM = 201u;
    uint16_t both_cnt = meas_periods((uint8_t)(ref_mode | CKC_RELAXEN | CKC_OSCEN | CKC_SRC), 31u);
    use_uart_clk(1u);
    uart_puts("BOTH=");
    uart_put_u16(both_cnt);
    uart_puts("\r\n");

    /* 5. Hardware closed-loop auto-trim (60 MHz on alpha, 30 MHz on alpha-lite) */
#ifdef CHANGELING_ALPHA_LITE
    uint16_t target = (ref_mode == CKC_REF_PIN) ? 2400u : (uint16_t)(relax_cnt >> 2);
#else
    uint16_t target = (ref_mode == CKC_REF_PIN) ? 4800u : (uint16_t)(relax_cnt >> 2);
#endif
    uint16_t lock_cnt = run_hw_loop_lock(target);
    print_tc("LOCK ", OSCTRIM, lock_cnt);
    uart_puts("READY\r\n");

    /* 6. Interactive UART monitor running on the internal ring oscillator */
    for (;;) {
        if (!(LR0STAT & LCS_RXF))
            continue;
        uint8_t ch = LR0DATA;
        if (ch == '+') {
            if (OSCTRIM < 255u)
                OSCTRIM = (uint8_t)(OSCTRIM + 1u);
        } else if (ch == '-') {
            if (OSCTRIM > 0u)
                OSCTRIM = (uint8_t)(OSCTRIM - 1u);
        } else if (ch == 'r') {
            relax_on ^= CKC_RELAXEN;
            switch_clk((uint8_t)(ref_mode | relax_on | CKC_OSCEN | CKC_SRC));
            uart_puts("RLX=");
            uart_putc(relax_on ? '1' : '0');
            uart_puts("\r\n");
            continue;
        } else if (ch >= '0' && ch <= '7') {
            OSCTRIM = trim_table[(uint8_t)(ch - '0')];
        } else if (ch == 'l') {
            uint16_t c = run_hw_loop_lock(target);
            print_tc("LOCK ", OSCTRIM, c);
            continue;
        } else {
            continue;
        }
        uint16_t c = meas_periods((uint8_t)(ref_mode | relax_on | CKC_OSCEN | CKC_SRC), 7u);
        print_tc("", OSCTRIM, c);
    }
}
