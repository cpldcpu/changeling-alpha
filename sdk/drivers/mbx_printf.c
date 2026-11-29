/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * mbx_printf.c -- Compact freestanding printf over the host mailbox (MBDATA).
 *
 * Uses repeated subtraction instead of runtime division (`__udivmodhi4`),
 * reads varargs once per specifier to minimize `avrtiny` stack math, and keeps
 * lookup tables in `static const` so `-DCRT0_NO_DATA` remains valid.
 * Supported specifiers: `%%`, `%c`, `%s`, `%u`, `%d`, `%i`, `%x`, `%X`,
 * with optional `'0'` zero-pad flag and `'1'..'5'` minimum width.
 */

#include <changeling.h>
#include <stdarg.h>

static const uint16_t pow10_tbl[4] = { 10000u, 1000u, 100u, 10u };

static void put_u16_pad(uint16_t v, uint8_t min_digits) {
    uint8_t started = 0u;
    for (uint8_t i = 0u; i < 4u; i++) {
        uint16_t d = pow10_tbl[i];
        uint8_t q = 0u;
        while (v >= d) {
            v -= d;
            q++;
        }
        if (q || started || (uint8_t)(5u - i) <= min_digits) {
            mbx_putc((char)('0' + q));
            started = 1u;
        }
    }
    mbx_putc((char)('0' + (uint8_t)v));
}

void mbx_put_u16(uint16_t v) {
    put_u16_pad(v, 1u);
}

void mbx_put_hex(uint16_t v, uint8_t min_digits, uint8_t upper) {
    uint8_t started = 0u;
    uint8_t shift = 12u;
    for (uint8_t i = 4u; i > 0u; i--) {
        uint8_t nib = (uint8_t)((v >> shift) & 0x0Fu);
        if (nib || started || i <= min_digits || i == 1u) {
            char c = (nib < 10u)
                ? (char)('0' + nib)
                : (char)((uint8_t)(upper ? 'A' : 'a') + (uint8_t)(nib - 10u));
            mbx_putc(c);
            started = 1u;
        }
        shift = (uint8_t)(shift - 4u);
    }
}

void mbx_vprintf(const char *fmt, va_list ap) {
    while (*fmt) {
        char ch = *fmt++;
        if (ch != '%') {
            mbx_putc(ch);
            continue;
        }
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
        char spec = *fmt;
        if (!spec)
            break;
        fmt++;

        if (spec == '%') {
            mbx_putc('%');
            continue;
        }

        uint16_t arg = (uint16_t)va_arg(ap, unsigned int);
        if (spec == 'c') {
            mbx_putc((char)arg);
        } else if (spec == 's') {
            const char *s = (const char *)(uintptr_t)arg;
            mbx_puts(s ? s : "(null)");
        } else if (spec == 'x' || spec == 'X') {
            mbx_put_hex(arg, width ? width : 1u, spec == 'X');
        } else if (spec == 'u') {
            put_u16_pad(arg, zero_pad ? width : 1u);
        } else if (spec == 'd' || spec == 'i') {
            int16_t sv = (int16_t)arg;
            uint16_t uv = (sv < 0) ? (uint16_t)(0u - (uint16_t)sv) : (uint16_t)sv;
            if (sv < 0) {
                mbx_putc('-');
                if (width > 0u)
                    width--;
            }
            put_u16_pad(uv, zero_pad ? width : 1u);
        } else {
            mbx_putc('%');
            mbx_putc(spec);
        }
    }
}

void mbx_printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    mbx_vprintf(fmt, ap);
    va_end(ap);
}
