/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * changeling_mbx.h -- Host-link mailbox I/O and lightweight printf support.
 *
 * The inline I/O primitives (`mbx_putc`, `mbx_puts`, `mbx_getc`, ...) are
 * always available via `#include <changeling.h>`. Set `USE_MBX_PRINTF = 1`
 * in your project Makefile to link `sdk/drivers/mbx_printf.c` (`mbx_printf`,
 * `mbx_vprintf`, `mbx_put_u16`, `mbx_put_hex`), optionally trimmed via
 * `MBX_PRINTF_FLAGS` (`MBX_PRINTF_MINIMAL=1`, `MBX_PRINTF_HEX`, `MBX_PRINTF_SIGNED`,
 * `MBX_PRINTF_WIDTH`, `MBX_PRINTF_STR`, `MBX_PRINTF_CHAR`, `MBX_PRINTF_VPRINTF`).
 */

#ifndef CHANGELING_MBX_H
#define CHANGELING_MBX_H

#ifndef __ASSEMBLER__
#include <stdarg.h>
#include <stdint.h>

static inline uint8_t mbx_rx_ready(void) {
    return (MBSTAT & MBS_RXF) != 0u;
}

static inline uint8_t mbx_tx_ready(void) {
    return (MBSTAT & MBS_TXE) != 0u;
}

static inline void mbx_putc(char c) {
    while (!(MBSTAT & MBS_TXE)) {}
    MBDATA = (uint8_t)c;
}

static inline uint8_t mbx_try_putc(char c) {
    if (!(MBSTAT & MBS_TXE))
        return 0u;
    MBDATA = (uint8_t)c;
    return 1u;
}

static inline uint8_t mbx_getc(void) {
    wait_for(EV_MBX);
    return MBDATA;
}

static inline uint8_t mbx_try_getc(uint8_t *out) {
    if (!(MBSTAT & MBS_RXF))
        return 0u;
    *out = MBDATA;
    return 1u;
}

static inline void mbx_puts(const char *s) {
    while (*s)
        mbx_putc(*s++);
}

void mbx_put_u16(uint16_t v);
void mbx_put_hex(uint16_t v, uint8_t min_digits, uint8_t upper);
void mbx_vprintf(const char *fmt, va_list ap);
void mbx_printf(const char *fmt, ...);

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_MBX_H */
