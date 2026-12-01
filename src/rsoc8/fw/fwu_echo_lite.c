/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0 */
/* Alpha-lite verification firmware:
 *  - Pair 0 (full rlc_rx/rlc_tx) on pins 4/5: 8N1 UART echo @ CPB=30 (1 Mbaud @ 30 MHz)
 *  - Pair 1 (merged rlc_lite)    on pins 2/3: 8N1 UART echo @ CPB=30 (1 Mbaud @ 30 MHz)
 *  - Exercises .rodata (LDF), .data copy, .bss zeroing, stack (RCALL/RET), and SRAM (LD/ST).
 */
#include <changeling.h>

#ifndef CPB
#define CPB 30
#endif

static const uint8_t PROGMEM_PAD[4] = { 0x5A, 0xA5, 0x3C, 0x00 };
static volatile uint8_t ram_xor = 0x5A;
static volatile uint16_t rx_count = 0;

static const uint8_t cfg_t0[] = LC_UART_TX(5, 0, CPB);
static const uint8_t cfg_r0[] = LC_UART_RX(4, 0, (3 * CPB + 1) / 2, CPB);

static __attribute__((noinline)) uint8_t roundtrip_sram(uint8_t v) {
    uint8_t k = PROGMEM_PAD[0] ^ ram_xor;
    rx_count++;
    return v ^ k;
}

int main(void) {
    lc_setup(LC_T0, cfg_t0);
    lc_setup(LC_R0, cfg_r0);
    lc_lite_uart_init(2, 3, 0, CPB);

    for (;;) {
        wait_for(EV_LR0 | EV_LR1);
        if (LR0STAT & LCS_RXF) {
            uint8_t d = roundtrip_sram(LR0DATA);
            while (!(LT0STAT & LCS_TXE)) ;
            LT0DATA = d;
        }
        if (LR1STAT & LCS_RXF) {
            uint8_t d = roundtrip_sram(LR1DATA);
            while (!(LT1STAT & LCS_TXE)) ;
            LT1DATA = d;
        }
    }
}
