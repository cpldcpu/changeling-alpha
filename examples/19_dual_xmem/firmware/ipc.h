/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared-SRAM layout, code-memory scratch addresses, and SW helpers for 19_dual_xmem.
 */

#ifndef DUAL_XMEM_IPC_H
#define DUAL_XMEM_IPC_H

#include <stdint.h>

#define IPC_ADDR        0x0050u
#define SRAM_BURST_C0   SRAM_HI_BASE            /* 0x0840 (upper 2 KB shared SRAM) */
#define SRAM_BURST_C1   (SRAM_HI_BASE + 0x80u)  /* 0x08C0 */

/* Upper region of Core 1 code memory (PMLIM=0xF0 -> block 0xF0 = word 0x3C0 = byte 0x4F80) */
#define XMEM_PMLIM_BLK  0xF0u
#define XMEM_BELOW_LIM  0x4F78u                 /* block 0xEF (< 0xF0, write-protected) */
#define XMEM_SCRATCH    0x4F80u                 /* block 0xF0 (>= 0xF0, writable under XWE) */
#define XMEM_SCRATCH_PC 0x07C0u                 /* Word PC for Core 0 ICALL to 0x4F80 */

#define CMD_IDLE        0u
#define CMD_SRAM_BURST  1u
#define CMD_XREAD_C0    2u
#define CMD_REGLOOP     3u
#define CMD_PARK        4u

#define sw_set(n)       (IFRH |= (uint8_t)(1u << (4u + ((n) & 3u))))
#define sw_clr(n)       (IFRH &= (uint8_t)~(1u << (4u + ((n) & 3u))))

struct xmem_ipc {
    volatile uint8_t  c1_ready;
    volatile uint8_t  cmd;
    volatile uint16_t c0_tab_addr;
    volatile uint16_t c1_tab_addr;
    volatile uint16_t c1_ticks;
    volatile uint8_t  c1_chk;
    volatile uint8_t  c1_ok;
};

#define IPC ((struct xmem_ipc *)(uint16_t)IPC_ADDR)

#endif /* DUAL_XMEM_IPC_H */
