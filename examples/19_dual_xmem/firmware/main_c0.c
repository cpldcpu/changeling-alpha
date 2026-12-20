/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- Core 0 firmware for 19_dual_xmem.
 * Measures:
 *   1. Shared-SRAM contention & ARB modes (ALTERNATE / CORE0 / CORE1)
 *   2. Cross-core code SRAM reads (cm0 <-> cm1) + exact victim stall cycles on Core 1
 *   3. Cross-core write protection (PMCR / PMLIM / sticky PMCR_LOCK) + cross-core execution
 */

#include <changeling.h>
#include "ipc.h"

static const uint8_t tab0[32] = {
    0x00u, 0x11u, 0x12u, 0x13u, 0x14u, 0x15u, 0x16u, 0x17u,
    0x20u, 0x21u, 0x22u, 0x23u, 0x24u, 0x25u, 0x26u, 0x27u,
    0x30u, 0x31u, 0x32u, 0x33u, 0x34u, 0x35u, 0x36u, 0x37u,
    0x40u, 0x41u, 0x42u, 0x43u, 0x44u, 0x45u, 0x46u, 0x47u
};

/* 8 chunks x (8 SRAM ld + nop + dec + brne) = 20 core cyc/chunk (even) */
static uint16_t __attribute__((noinline)) burst_sram_64(const volatile uint8_t *p) {
    uint8_t l0 = TCNTL;
    uint8_t h0 = TCNTH;
    uint8_t cnt = 8u;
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
        "nop\n\t"
        "dec %1\n\t"
        "brne 1b"
        : "+e"(p), "+r"(cnt)
    );
    uint8_t l1 = TCNTL;
    uint8_t h1 = TCNTH;
    return (uint16_t)(((uint16_t)l1 | ((uint16_t)h1 << 8)) -
                      ((uint16_t)l0 | ((uint16_t)h0 << 8)));
}

static uint8_t __attribute__((noinline)) read_xmem_32(const volatile uint8_t *p) {
    uint8_t xr = 0u;
    for (uint8_t i = 0u; i < 32u; i++)
        xr ^= *p++;
    return xr;
}

static uint8_t __attribute__((noinline)) call_cm1(uint8_t arg) {
    register uint8_t r24 __asm__("r24") = arg;
    __asm__ __volatile__(
        "ldi r30, %1\n\t"
        "ldi r31, %2\n\t"
        "icall"
        : "+r"(r24)
        : "M"(XMEM_SCRATCH_PC & 0xFFu), "M"(XMEM_SCRATCH_PC >> 8)
        : "r30", "r31", "r20", "r21", "r22", "r23", "r25", "memory"
    );
    return r24;
}

static void __attribute__((noinline)) run_sram_pair(const char *tag, uint8_t mode) {
    arb_set(mode);
    IPC->cmd = CMD_SRAM_BURST;
    sw_set(0u);
    uint16_t c0 = burst_sram_64((const volatile uint8_t *)SRAM_BURST_C0);
    wait_for(EV_SW1);
    sw_clr(1u);
    mbx_puts(tag);
    mbx_printf(" c0=%u c1=%u\n", c0, IPC->c1_ticks);
}

int main(void) {
    clk_use_ext(1u, 0u);                    /* 60.000 MHz periph, 30.000 MHz core (CLKCDIV=1) */
    arb_set(ARB_ALTERNATE);

    timer_set(0u);
    TCR = (uint8_t)(TCR_RUN | TCR_PS(0));   /* 60.000 MHz free-running timer */

    memset((void *)IPC, 0, sizeof(*IPC));
    IFRH = 0u;
    IPC->c0_tab_addr = (uint16_t)(uintptr_t)tab0;

    core_start_all();
    while (IPC->c1_ready != 0xA5u) {}

    /* ---- Part 1: Shared data SRAM baseline & ARB contention modes ---- */
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t base_c0 = burst_sram_64((const volatile uint8_t *)SRAM_BURST_C0);
    IPC->cmd = CMD_SRAM_BURST;
    sw_set(0u);
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t base_c1 = IPC->c1_ticks;
    mbx_printf("SRAM BASE c0=%u c1=%u\n", base_c0, base_c1);

    run_sram_pair("ARB ALT", ARB_ALTERNATE);
    run_sram_pair("ARB C0", ARB_CORE0);
    run_sram_pair("ARB C1", ARB_CORE1);
    arb_set(ARB_ALTERNATE);

    /* ---- Part 2: Bidirectional cross-core code reads + victim stall measurement ---- */
    const volatile uint8_t *t1 = (const volatile uint8_t *)(uintptr_t)IPC->c1_tab_addr;
    if (read_xmem_32(t1) != 0xA0u) {
        mbx_puts("FAIL xrd_c1\n");
        return 1;
    }

    IPC->cmd = CMD_XREAD_C0;
    sw_set(0u);
    wait_for(EV_SW1);
    sw_clr(1u);
    if (!IPC->c1_ok || IPC->c1_chk != 0x10u) {
        mbx_puts("FAIL xrd_c0\n");
        return 1;
    }

    /* Core 1 baseline pure-register loop while Core 0 sleeps in WAIT */
    IPC->cmd = CMD_REGLOOP;
    sw_set(0u);
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t rbase = IPC->c1_ticks;

    /* Same loop on Core 1 while Core 0 performs 32 cross-core reads from cm1 */
    IPC->cmd = CMD_REGLOOP;
    sw_set(0u);
    for (volatile uint8_t d = 0u; d < 12u; d++) {}
    uint8_t chk = read_xmem_32(t1);
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t rx = IPC->c1_ticks;
    uint16_t stall = (uint16_t)(rx - rbase);
    if (chk != 0xA0u) {
        mbx_puts("FAIL xrd_chk\n");
        return 1;
    }
    mbx_printf("XREAD OK base=%u xrd=%u stall=%u\n", rbase, rx, stall);

    /* ---- Part 3: PMCR / PMLIM write protection + cross-core execution ---- */
    volatile uint8_t *below = (volatile uint8_t *)(uint16_t)XMEM_BELOW_LIM;
    volatile uint8_t *scr   = (volatile uint8_t *)(uint16_t)XMEM_SCRATCH;

    /* 3a: PMCR=0 blocks cross-core write */
    *scr = 0x5Au;
    if (*scr != 0xFFu) {
        mbx_puts("FAIL prot_0\n");
        return 1;
    }

    /* 3b: PMLIM=0xF0 + XWE allows >= 0x4F80, blocks < 0x4F80 */
    pm_set_lim(XMEM_PMLIM_BLK);
    pm_set_ctrl(PMCR_XWE);
    *below = 0xA5u;
    if (*below != 0xFFu) {
        mbx_puts("FAIL pmlim\n");
        return 1;
    }
    /* Write AVR machine code at 0x4F80: subi r24, 0xF9 (-7 -> +7); ret */
    scr[0] = 0x89u;
    scr[1] = 0x5Fu;
    scr[2] = 0x08u;
    scr[3] = 0x95u;
    if (scr[0] != 0x89u || scr[1] != 0x5Fu || scr[2] != 0x08u || scr[3] != 0x95u) {
        mbx_puts("FAIL xwrite\n");
        return 1;
    }

    /* 3c: PMCR_LOCK blocks writes and cannot be cleared */
    pm_set_ctrl(PMCR_LOCK | PMCR_XWE);
    scr[4] = 0x33u;
    pm_set_ctrl(PMCR_XWE);
    scr[4] = 0x44u;
    if (scr[4] != 0xFFu) {
        mbx_puts("FAIL pmlock\n");
        return 1;
    }
    mbx_puts("XPROT OK\n");

    /* 3d: Halt Core 1 and execute the injected function in cm1 via ICALL */
    core_halt_other(CORE_EN(0));
    uint8_t res = call_cm1(35u);
    if (res != 42u) {
        mbx_puts("FAIL xexec\n");
        return 1;
    }
    mbx_printf("XEXEC OK res=%u\nDONE\n", (uint16_t)res);
    return 0;
}
