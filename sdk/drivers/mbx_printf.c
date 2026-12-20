/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * mbx_printf.c -- Compact freestanding printf over the host mailbox (MBDATA).
 *
 * Uses repeated subtraction instead of runtime division (`__udivmodhi4`),
 * reads varargs once per specifier to minimize `avrtiny` stack math, and keeps
 * lookup tables in `static const` so `-DCRT0_NO_DATA` remains valid.
 *
 * Supported specifiers (all enabled by default):
 *   `%%`, `%c`, `%s`, `%u`, `%d`/`%i`, `%x`/`%X`, optional `'0'`/`'1'..'5'` width.
 *
 * Compile-time size tuning (`MBX_PRINTF_FLAGS` in Makefile, default all 1):
 *   MBX_PRINTF_MINIMAL=1 : default optional features below to 0 (`%u` and `%%` only)
 *   MBX_PRINTF_WIDTH=0|1 : zero-pad `'0'` and width `'1'..'5'`
 *   MBX_PRINTF_SIGNED=0|1: `%d` / `%i`
 *   MBX_PRINTF_HEX=0|1   : `%x` / `%X` and `mbx_put_hex`
 *   MBX_PRINTF_STR=0|1   : `%s`
 *   MBX_PRINTF_CHAR=0|1  : `%c`
 *   MBX_PRINTF_VPRINTF=0|1: separate `mbx_vprintf(fmt, ap)` entry point
 */

#include <changeling.h>
#include <stdarg.h>

#ifndef MBX_PRINTF_MINIMAL
#define MBX_PRINTF_MINIMAL 0
#endif
#ifndef MBX_PRINTF_WIDTH
#define MBX_PRINTF_WIDTH   (!MBX_PRINTF_MINIMAL)
#endif
#ifndef MBX_PRINTF_SIGNED
#define MBX_PRINTF_SIGNED  (!MBX_PRINTF_MINIMAL)
#endif
#ifndef MBX_PRINTF_HEX
#define MBX_PRINTF_HEX     (!MBX_PRINTF_MINIMAL)
#endif
#ifndef MBX_PRINTF_STR
#define MBX_PRINTF_STR     (!MBX_PRINTF_MINIMAL)
#endif
#ifndef MBX_PRINTF_CHAR
#define MBX_PRINTF_CHAR    (!MBX_PRINTF_MINIMAL)
#endif
#ifndef MBX_PRINTF_VPRINTF
#define MBX_PRINTF_VPRINTF (!MBX_PRINTF_MINIMAL)
#endif

static const uint16_t pow10_tbl[4] = { 10000u, 1000u, 100u, 10u };

static void __attribute__((noinline)) putc_ni(char c) {
    mbx_putc(c);
}

#if MBX_PRINTF_WIDTH
static void __attribute__((noinline)) put_u16_pad(uint16_t v, uint8_t min_digits) {
    uint8_t started = 0u;
    for (uint8_t i = 0u; i < 4u; i++) {
        uint16_t d = pow10_tbl[i];
        uint8_t q = 0u;
        while (v >= d) {
            v -= d;
            q++;
        }
        if (q || started || (uint8_t)(5u - i) <= min_digits) {
            putc_ni((char)('0' + q));
            started = 1u;
        }
    }
    putc_ni((char)('0' + (uint8_t)v));
}

void mbx_put_u16(uint16_t v) {
    put_u16_pad(v, 1u);
}
#else
void mbx_put_u16(uint16_t v) {
    uint8_t started = 0u;
    for (uint8_t i = 0u; i < 4u; i++) {
        uint16_t d = pow10_tbl[i];
        uint8_t q = 0u;
        while (v >= d) {
            v -= d;
            q++;
        }
        if (q || started) {
            putc_ni((char)('0' + q));
            started = 1u;
        }
    }
    putc_ni((char)('0' + (uint8_t)v));
}
#endif

#if MBX_PRINTF_HEX
#if MBX_PRINTF_WIDTH
void mbx_put_hex(uint16_t v, uint8_t min_digits, uint8_t upper) {
    uint8_t started = 0u;
    for (uint8_t i = 4u; i > 0u; i--) {
        uint8_t nib = (uint8_t)(v >> 12);
        v <<= 4;
        if (nib || started || i <= min_digits || i == 1u) {
            char c = (nib < 10u)
                ? (char)('0' + nib)
                : (char)((uint8_t)(upper ? 'A' : 'a') + (uint8_t)(nib - 10u));
            putc_ni(c);
            started = 1u;
        }
    }
}
#else
static void __attribute__((noinline)) put_hex_min(uint16_t v, uint8_t upper) {
    uint8_t started = 0u;
    for (uint8_t i = 4u; i > 0u; i--) {
        uint8_t nib = (uint8_t)(v >> 12);
        v <<= 4;
        if (nib || started || i == 1u) {
            char c = (nib < 10u)
                ? (char)('0' + nib)
                : (char)((uint8_t)(upper ? 'A' : 'a') + (uint8_t)(nib - 10u));
            putc_ni(c);
            started = 1u;
        }
    }
}

void mbx_put_hex(uint16_t v, uint8_t min_digits, uint8_t upper) {
    (void)min_digits;
    put_hex_min(v, upper);
}
#endif
#endif

static inline void vprintf_body(const char *fmt, va_list ap) {
    while (*fmt) {
        char ch = *fmt++;
        if (ch != '%') {
            putc_ni(ch);
            continue;
        }
#if MBX_PRINTF_WIDTH
        uint8_t zero_pad = 0u;
        uint8_t width = 0u;
        if (*fmt == '0') {
            zero_pad = 1u;
            fmt++;
        }
        if (*fmt >= '1' && *fmt <= '5') {
            width = (uint8_t)(*fmt - '0');
            fmt++;
        }
#endif
        char spec = *fmt;
        if (!spec)
            break;
        fmt++;

        if (spec == '%') {
            putc_ni('%');
            continue;
        }

        uint16_t arg = (uint16_t)va_arg(ap, unsigned int);
#if MBX_PRINTF_CHAR
        if (spec == 'c') {
            putc_ni((char)arg);
            continue;
        }
#endif
#if MBX_PRINTF_STR
        if (spec == 's') {
            const char *s = (const char *)(uintptr_t)arg;
            mbx_puts(s ? s : "(null)");
            continue;
        }
#endif
#if MBX_PRINTF_HEX
        if (spec == 'x' || spec == 'X') {
#if MBX_PRINTF_WIDTH
            mbx_put_hex(arg, width ? width : 1u, spec == 'X');
#else
            put_hex_min(arg, spec == 'X');
#endif
            continue;
        }
#endif
#if MBX_PRINTF_SIGNED
        if (spec == 'd' || spec == 'i') {
            int16_t sv = (int16_t)arg;
            uint16_t uv = (sv < 0) ? (uint16_t)(0u - (uint16_t)sv) : (uint16_t)sv;
            if (sv < 0) {
                putc_ni('-');
#if MBX_PRINTF_WIDTH
                if (width > 0u)
                    width--;
#endif
            }
#if MBX_PRINTF_WIDTH
            put_u16_pad(uv, zero_pad ? width : 1u);
#else
            mbx_put_u16(uv);
#endif
            continue;
        }
#endif
        if (spec == 'u') {
#if MBX_PRINTF_WIDTH
            put_u16_pad(arg, zero_pad ? width : 1u);
#else
            mbx_put_u16(arg);
#endif
        } else {
            putc_ni('%');
            putc_ni(spec);
        }
    }
}

#if MBX_PRINTF_VPRINTF
void mbx_vprintf(const char *fmt, va_list ap) {
    vprintf_body(fmt, ap);
}
#endif

void mbx_printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
#if MBX_PRINTF_VPRINTF
    mbx_vprintf(fmt, ap);
#else
    vprintf_body(fmt, ap);
#endif
    va_end(ap);
}
