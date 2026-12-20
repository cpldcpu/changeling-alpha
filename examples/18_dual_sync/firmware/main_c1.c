/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c1.c -- Core 1 firmware for 18_dual_sync.
 */

#include <changeling.h>
#include "ipc.h"

ISR(VEC_SW2) {
    IPC->isr_t = timer_count();
    sw_clr(2u);                             /* Level flag: must clear inside ISR */
    IPC->irq_cnt++;
    sw_set(3u);
}

int main(void) {
    IPC->c1_boot_t = timer_count();
    IPC->c1_id     = core_id();
    IPC->c1_ready  = 0xA5u;

    /* 2. Hardware spinlocks: hold LOCK[1] for Core 0 check, then 64 concurrent increments */
    lock_take(1u);
    sw_put(1u);
    wait_for(EV_SW0);
    sw_clr(0u);
    lock_release(1u);
    sw_put(1u);

    wait_for(EV_SW0);
    sw_clr(0u);
    for (uint8_t i = 0u; i < 64u; i++) {
        lock_take(0u);
        uint16_t v = IPC->shared_cnt;
        __asm__ __volatile__("nop\n\tnop\n\tnop\n\tnop");
        IPC->shared_cnt = (uint16_t)(v + 1u);
        lock_release(0u);
    }
    sw_put(1u);

    /* 3. WAIT / SW0->SW1 ping-pong (16 rounds) */
    for (uint8_t i = 0u; i < 16u; i++) {
        wait_for(EV_SW0);
        IPC->wait_c1_t = timer_count();
        sw_clr(0u);
        IPC->pong_cnt++;
        sw_put(1u);
    }

    /* 4. Inter-core software IRQ (VEC_SW2) while doing background work */
    IERH = (uint8_t)(1u << IFRH_SW2);
    sei();
    sw_put(1u);
    while (IPC->irq_cnt < 8u) {
        IPC->bg_work++;
    }
    cli();
    IERH = 0u;

    /* 5. Lock-free SPSC ring consumer (32 bytes) */
    sw_put(1u);
    wait_for(EV_SW0);
    sw_clr(0u);
    uint8_t tail = 0u;
    uint16_t sum = 0u;
    uint8_t xr = 0u;
    while (tail < 32u) {
        while (IPC->ring_head == tail) {}
        uint8_t v = IPC->ring[tail & RING_MASK];
        tail++;
        IPC->ring_tail = tail;
        sum = (uint16_t)(sum + v);
        xr ^= v;
    }
    IPC->ring_sum  = sum;
    IPC->ring_xor  = xr;
    IPC->ring_done = 1u;
    sw_set(1u);

    /* Park in WAIT until Core 0 halts Core 1 */
    for (;;)
        wait_for(EV_SW0);
}
