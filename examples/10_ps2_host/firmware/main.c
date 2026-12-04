/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- Basic PS/2 Keyboard Host for Changeling-alpha and Changeling-alpha-lite.
 *
 * Pinout (open-drain via REG_ODE = 0x03, external pull-ups):
 *   uio[0] : PS2_CLK
 *   uio[1] : PS2_DATA
 *
 * Uses Line Cell LC_R0 clocked by external PS2_CLK falling edges (LCK_CSEL(0) | LCK_CEN)
 * with hardware odd-parity verification (LCX_PAR_ODD -> LCS_FERR).
 * Logs initialization and decoded Set-2 scan codes over MBDATA.
 */

#include <changeling.h>

#define PS2_CLK_PIN     0u
#define PS2_DATA_PIN    1u
#define PS2_CLK_MASK    (1u << PS2_CLK_PIN)
#define PS2_DATA_MASK   (1u << PS2_DATA_PIN)

static void put_hex8(uint8_t v) {
    static const char hx[] = "0123456789ABCDEF";
    mbx_putc(hx[v >> 4]);
    mbx_putc(hx[v & 0x0Fu]);
}

static uint8_t ps2_rx_byte(uint8_t *out) {
    uint8_t s0, st, b, sp;

    while (PINR & PS2_CLK_MASK) {}
    s0 = PINR;

    /* Wait ~200 ns (12 ticks @ 60 MHz) so LCP_FILT_3 sees PS2_CLK=0 before enabling LC_R0. */
    delay_after(12u);
    wait_for(EV_DLY);

    LC_REG(LC_R0, LC_CTRL) = LCC_EN | LCC_RXEN;
    while (!(LR0STAT & LCS_RXF)) {}
    st = LR0STAT;
    b  = LR0DATA;
    LC_REG(LC_R0, LC_CTRL) = 0u;
    if (st & LCS_FERR)
        LR0STAT = LCS_FERR;

    /* Wait for parity clock to return high, then catch 11th falling edge (Stop bit). */
    while (!(PINR & PS2_CLK_MASK)) {}
    while (PINR & PS2_CLK_MASK) {}
    sp = PINR;
    while (!(PINR & PS2_CLK_MASK)) {}

    *out = b;
    return (!(s0 & PS2_DATA_MASK) && (sp & PS2_DATA_MASK) && !(st & LCS_FERR)) ? 1u : 0u;
}

static uint8_t ps2_tx_byte(uint8_t b) {
    uint8_t par = 1u;

    /* Host inhibit: pull PS2_CLK low for 110 us (6600 ticks @ 60 MHz). */
    PORT &= (uint8_t)~PS2_CLK_MASK;
    delay_after(6600u);
    wait_for(EV_DLY);

    /* Request-to-send: pull PS2_DATA low (Start=0), then release PS2_CLK. */
    PORT &= (uint8_t)~PS2_DATA_MASK;
    delay_after(300u);
    wait_for(EV_DLY);
    PORT |= PS2_CLK_MASK;

    for (uint8_t i = 0u; i < 8u; i++) {
        while (PINR & PS2_CLK_MASK) {}
        if (b & 1u) { PORT |= PS2_DATA_MASK; par ^= 1u; }
        else        { PORT &= (uint8_t)~PS2_DATA_MASK; }
        b >>= 1;
        while (!(PINR & PS2_CLK_MASK)) {}
    }

    /* Odd parity bit */
    while (PINR & PS2_CLK_MASK) {}
    if (par) PORT |= PS2_DATA_MASK;
    else     PORT &= (uint8_t)~PS2_DATA_MASK;
    while (!(PINR & PS2_CLK_MASK)) {}

    /* Stop bit (release DATA=1) and wait for device ACK (DATA=0) on 11th falling edge */
    while (PINR & PS2_CLK_MASK) {}
    PORT |= PS2_DATA_MASK;
    while (!(PINR & PS2_CLK_MASK)) {}

    while (PINR & PS2_CLK_MASK) {}
    uint8_t ack = (PINR & PS2_DATA_MASK) ? 0u : 1u;
    while (!(PINR & PS2_CLK_MASK)) {}
    return ack;
}

int main(void) {
    static const uint8_t cfg_r0[LC_NREG] = {
        0u,
        LCP_INSEL(PS2_DATA_PIN) | LCP_FILT_3,
        0u,
        LCK_CSEL(PS2_CLK_PIN) | LCK_CEN,
        LCT_EDGE_FALL | LCT_TRIG_EDGE,
        0u, 0u, 0u,
        LUT_DEC_LEVEL,
        0u,
        LCH_LEN(8) | LCH_LSBF,
        0u, 0u, 0u, 0u
    };

    clk_use_ext(1u, 0u);    /* 60 MHz periph, 30 MHz core */

    ODE  = PS2_CLK_MASK | PS2_DATA_MASK;
    PORT = PS2_CLK_MASK | PS2_DATA_MASK;
    DDR  = PS2_CLK_MASK | PS2_DATA_MASK;

    lc_setup(LC_R0, cfg_r0);
    LC_REG(LC_R0, LC_X) = LCX_PAR_ODD;

    mbx_puts("PS2 READY\n");

    uint8_t b = 0u;
    if (ps2_tx_byte(0xEEu) && ps2_rx_byte(&b) && b == 0xEEu)
        mbx_puts("ECHO EE\n");

    if (ps2_tx_byte(0xEDu) && ps2_rx_byte(&b) && b == 0xFAu &&
        ps2_tx_byte(0x04u) && ps2_rx_byte(&b) && b == 0xFAu) {
        mbx_puts("LED 04 OK\n");
    }

    uint8_t is_brk = 0u;
    uint8_t is_ext = 0u;

    for (;;) {
        if (!ps2_rx_byte(&b)) {
            is_brk = 0u;
            is_ext = 0u;
            mbx_puts("PAR ERR\n");
            continue;
        }
        if (b == 0xF0u) {
            is_brk = 1u;
            continue;
        }
        if (b == 0xE0u) {
            is_ext = 1u;
            continue;
        }

        mbx_puts(is_brk ? "REL " : "KEY ");
        if (is_ext && b == 0x75u) {
            mbx_puts("UP");
        } else if (b == 0x33u) {
            mbx_putc('H');
        } else if (b == 0x43u) {
            mbx_putc('I');
        } else if (b == 0x16u) {
            mbx_putc('1');
        } else {
            put_hex8(b);
        }
        mbx_putc('\n');
        is_brk = 0u;
        is_ext = 0u;
    }
}
