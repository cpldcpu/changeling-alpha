/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared-SRAM layout and SW0..SW3 atomic flag helpers for 18_dual_sync.
 *
 * Shared 4 KiB SRAM map (0x0040..0x103F, alpha only):
 *   0x0050..0x0079 : struct sync_ipc (within 0x0040..0x00BF for single-word LDS/STS)
 *   0x0080..0x02FF : Core 0 stack (grows down from 0x02FF; zero .data/.bss)
 *   0x0300..0x03FF : Core 1 stack (grows down from 0x03FF; zero .data/.bss)
 */

#ifndef DUAL_SYNC_IPC_H
#define DUAL_SYNC_IPC_H

#include <stdint.h>

#define IPC_ADDR        0x0050u
#define RING_LEN        16u
#define RING_MASK       (RING_LEN - 1u)

/* SW0..SW3 in IFRH[7:4] are level flags with masked write: use sbi/cbi so sibling SW bits stay intact. */
#define sw_set(n)       (IFRH |= (uint8_t)(1u << (4u + ((n) & 3u))))
#define sw_clr(n)       (IFRH &= (uint8_t)~(1u << (4u + ((n) & 3u))))
static inline void sw_put(uint8_t n) {
    uint8_t m = (uint8_t)(1u << (4u + (n & 3u)));
    while (IFRH & m) {}
    IFRH |= m;
}

struct sync_ipc {
    volatile uint8_t  c1_ready;     /* 0xA5 once Core 1 is running */
    volatile uint8_t  c1_id;        /* Core 1's observed core_id() */
    volatile uint16_t c1_boot_t;    /* Timer 0 count on Core 1 entry */
    volatile uint16_t shared_cnt;   /* Mutex-protected increment counter */
    volatile uint16_t wait_c1_t;    /* Timer 0 count when Core 1 wakes from WAIT */
    volatile uint8_t  pong_cnt;     /* WAIT ping-pong count */
    volatile uint8_t  irq_cnt;      /* ISR(VEC_SW2) invocation count */
    volatile uint16_t isr_t;        /* Timer 0 count inside ISR(VEC_SW2) */
    volatile uint16_t bg_work;      /* Background loop progress on Core 1 during IRQ test */
    volatile uint8_t  ring_head;    /* Producer index (monotonic) */
    volatile uint8_t  ring_tail;    /* Consumer index (monotonic) */
    volatile uint16_t ring_sum;     /* Sum of 32 bytes popped by Core 1 */
    volatile uint8_t  ring_xor;     /* XOR of 32 bytes popped by Core 1 */
    volatile uint8_t  ring_done;    /* Consumer done flag */
    volatile uint8_t  ring[RING_LEN];
};

#define IPC ((struct sync_ipc *)(uint16_t)IPC_ADDR)

#endif /* DUAL_SYNC_IPC_H */
