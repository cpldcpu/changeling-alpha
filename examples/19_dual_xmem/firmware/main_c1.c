/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c1.c -- Core 1 firmware for 19_dual_xmem.
 */

#include <changeling.h>
#include "ipc.h"

/* 32-byte ROM constant table in cm1; expected XOR = 0xA0 */
static const uint8_t tab1[32] = {
    0xA0u, 0x01u, 0x02u, 0x03u, 0x04u, 0x05u, 0x06u, 0x07u,
    0x10u, 0x11u, 0x12u, 0x13u, 0x14u, 0x15u, 0x16u, 0x17u,
    0x20u, 0x21u, 0x22u, 0x23u, 0x24u, 0x25u, 0x26u, 0x27u,
    0x30u, 0x31u, 0x32u, 0x33u, 0x34u, 0x35u, 0x36u, 0x37u
};

/* 9 chunks x (8 SRAM ld + dec + brne) = 19 core cyc/chunk (odd -> collides every other chunk vs C0's even 20) */
static uint16_t __attribute__((noinline)) burst_sram_72(const volatile uint8_t *p) {
    uint8_t l0 = TCNTL;
    uint8_t h0 = TCNTH;
    uint8_t cnt = 9u;
    __asm__ __volatile__(
        "1:\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "ld __tmp_reg__, %a0+\n\t"
        "dec %1\n\t"
        "brne 1b"
        : "+e"(p), "+r"(cnt)
    );
    uint8_t l1 = TCNTL;
    uint8_t h1 = TCNTH;
    return (uint16_t)(((uint16_t)l1 | ((uint16_t)h1 << 8)) -
                      ((uint16_t)l0 | ((uint16_t)h0 << 8)));
}

/* Pure register loop: 256 iterations with zero data-SRAM or I/O accesses */
static uint16_t __attribute__((noinline)) reg_loop_256(void) {
    uint8_t l0 = TCNTL;
    uint8_t h0 = TCNTH;
    uint8_t cnt = 0u;
    __asm__ __volatile__(
        "1:\n\t"
        "dec %0\n\t"
        "brne 1b"
        : "+r"(cnt)
    );
    uint8_t l1 = TCNTL;
    uint8_t h1 = TCNTH;
    return (uint16_t)(((uint16_t)l1 | ((uint16_t)h1 << 8)) -
                      ((uint16_t)l0 | ((uint16_t)h0 << 8)));
}

int main(void) {
    IPC->c1_tab_addr = (uint16_t)(uintptr_t)tab1;
    IPC->c1_ready    = 0xA5u;
    sw_set(1u);

    for (;;) {
        wait_for(EV_SW0);
        uint8_t cmd = IPC->cmd;
        sw_clr(0u);

        if (cmd == CMD_SRAM_BURST) {
            IPC->c1_ticks = burst_sram_72((const volatile uint8_t *)SRAM_BURST_C1);
        } else if (cmd == CMD_XREAD_C0) {
            const volatile uint8_t *t0 = (const volatile uint8_t *)(uintptr_t)IPC->c0_tab_addr;
            uint8_t xr = 0u;
            for (uint8_t i = 0u; i < 32u; i++)
                xr ^= t0[i];
            IPC->c1_chk = xr;
            IPC->c1_ok  = 1u;
        } else if (cmd == CMD_REGLOOP) {
            IPC->c1_ticks = reg_loop_256();
        } else {
            break;
        }
        sw_set(1u);
    }

    for (;;)
        wait_for(EV_SW0);
}
