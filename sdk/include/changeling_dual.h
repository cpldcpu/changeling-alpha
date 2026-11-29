/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * changeling_dual.h -- Dual-core control, arbitration, and shared lock helpers.
 */

#ifndef CHANGELING_DUAL_H
#define CHANGELING_DUAL_H

#ifndef __ASSEMBLER__
#include <stdint.h>

static inline uint8_t core_id(void) {
    return (CORECTL & CORE_ID) ? 1u : 0u;
}

static inline void core_halt_other(uint8_t core_mask) {
    CORECTL = core_mask & 0x03u;
}

static inline void core_start_all(void) {
    CORECTL = (uint8_t)(CORE_EN(0) | CORE_EN(1));
}

static inline void arb_set(uint8_t mode) {
    prot_write(REG_ARB, mode & 0x03u);
}

static inline void pm_set_ctrl(uint8_t val) {
    prot_write(REG_PMCR, val);
}

static inline void pm_set_lim(uint8_t lim) {
    prot_write(REG_PMLIM, lim);
}

static inline void sw_event_set(uint8_t idx) {
    IFRH = (uint8_t)(0x10u << (idx & 3u));
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_DUAL_H */
