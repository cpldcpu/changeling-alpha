/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- Core 0 firmware for 18_dual_sync.
 * Tests CORECTL boot/halt & wait-status, hardware LOCK[0..3], SW0/SW1 + WAIT,
 * SW2 inter-core IRQ + SW3 ack, and lock-free SPSC ring buffer with Timer 0 timing.
 */

#include <changeling.h>
#include "ipc.h"

int main(void) {
    clk_use_ext(1u, 0u);                    /* 60.000 MHz periph, 30.000 MHz core (CLKCDIV=1) */
    arb_set(ARB_ALTERNATE);

    if (core_id() != 0u) {
        mbx_puts("FAIL core_id\n");
        return 1;
    }

    timer_set(0u);
    TCR = (uint8_t)(TCR_RUN | TCR_PS(0));   /* Timer 0 free-running @ 60.000 MHz (16.67 ns/tick) */

    memset((void *)IPC, 0, sizeof(*IPC));
    IFRH = 0u;

    /* 1. Boot Core 1 via CORECTL and measure startup latency */
    uint16_t t0 = timer_count();
    core_start_all();
    while (IPC->c1_ready != 0xA5u) {}
    uint16_t boot_cyc = (uint16_t)(IPC->c1_boot_t - t0);
    mbx_printf("BOOT OK id=%u cyc=%u\n", (uint16_t)IPC->c1_id, boot_cyc);

    /* 2. Hardware spinlocks: cross-core visibility, exclusion, and 128-update stress */
    wait_for(EV_SW1);
    sw_clr(1u);
    if ((LOCK & 0x22u) != 0x20u || lock_try(1u)) {
        mbx_puts("FAIL lock_excl\n");
        return 1;
    }
    sw_set(0u);
    wait_for(EV_SW1);
    sw_clr(1u);
    if (!lock_try(1u)) {
        mbx_puts("FAIL lock_acq\n");
        return 1;
    }
    lock_release(1u);

    t0 = timer_count();
    lock_take(0u);
    lock_release(0u);
    uint16_t lock_1x = (uint16_t)(timer_count() - t0);

    /* Wait until Core 1 is waiting at EV_SW0, then run 64+64=128 contended increments */
    t0 = timer_count();
    sw_put(0u);
    for (uint8_t i = 0u; i < 64u; i++) {
        lock_take(0u);
        uint16_t v = IPC->shared_cnt;
        __asm__ __volatile__("nop\n\tnop\n\tnop\n\tnop");
        IPC->shared_cnt = (uint16_t)(v + 1u);
        lock_release(0u);
    }
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t lock_128x = (uint16_t)(timer_count() - t0);
    if (IPC->shared_cnt != 128u) {
        mbx_printf("FAIL lock_cnt=%u\n", IPC->shared_cnt);
        return 1;
    }
    mbx_printf("LOCK OK cnt=%u 1x=%u 128x=%u\n", IPC->shared_cnt, lock_1x, lock_128x);

    /* 3. Software events + WAIT + CORECTL wait-status (16 ping-pongs) */
    uint16_t tmo = 0u;
    while (!(CORECTL & 0x20u) && ++tmo) {}
    uint8_t wt_ok = (CORECTL & 0x20u) ? 1u : 0u;

    uint16_t w1 = 0u, wrtt = 0u;
    for (uint8_t i = 0u; i < 16u; i++) {
        t0 = timer_count();
        sw_put(0u);
        wait_for(EV_SW1);
        sw_clr(1u);
        uint16_t t1 = timer_count();
        w1   = (uint16_t)(IPC->wait_c1_t - t0);
        wrtt = (uint16_t)(t1 - t0);
    }
    if (!wt_ok || IPC->pong_cnt != 16u) {
        mbx_puts("FAIL wait\n");
        return 1;
    }
    mbx_printf("WAIT OK wt=%u 1w=%u rtt=%u\n", (uint16_t)wt_ok, w1, wrtt);

    /* 4. Inter-core software IRQ (SW2 triggers ISR(VEC_SW2) on Core 1, acked via SW3) */
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t i1 = 0u, irtt = 0u;
    for (uint8_t i = 0u; i < 8u; i++) {
        for (volatile uint8_t d = 0u; d < 20u; d++) {}
        t0 = timer_count();
        sw_set(2u);
        wait_for(EV_SW3);
        sw_clr(3u);
        uint16_t t1 = timer_count();
        i1   = (uint16_t)(IPC->isr_t - t0);
        irtt = (uint16_t)(t1 - t0);
    }
    if (IPC->irq_cnt != 8u || IPC->bg_work == 0u) {
        mbx_puts("FAIL irq\n");
        return 1;
    }
    mbx_printf("IRQ OK cnt=%u 1w=%u rtt=%u bg=%u\n",
               (uint16_t)IPC->irq_cnt, i1, irtt, IPC->bg_work);

    /* 5. Lock-free SPSC shared-SRAM ring buffer (32 bytes through 16-byte ring) */
    wait_for(EV_SW1);
    sw_clr(1u);
    t0 = timer_count();
    sw_set(0u);
    for (uint8_t i = 0u; i < 32u; i++) {
        while ((uint8_t)(i - IPC->ring_tail) >= RING_LEN) {}
        IPC->ring[i & RING_MASK] = (uint8_t)(0x10u + i);
        IPC->ring_head = (uint8_t)(i + 1u);
    }
    wait_for(EV_SW1);
    sw_clr(1u);
    uint16_t ring_cyc = (uint16_t)(timer_count() - t0);
    if (!IPC->ring_done || IPC->ring_sum != 0x03F0u || IPC->ring_xor != 0u) {
        mbx_puts("FAIL ring\n");
        return 1;
    }
    mbx_printf("RING OK sum=%x xor=%x cyc=%u\n",
               IPC->ring_sum, (uint16_t)IPC->ring_xor, ring_cyc);

    /* Halt Core 1 cleanly and finish */
    core_halt_other(CORE_EN(0));
    mbx_puts("DONE\n");
    return 0;
}
