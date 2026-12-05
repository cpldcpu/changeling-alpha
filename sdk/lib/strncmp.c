/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0 */
/* strncmp -- compare at most n characters of zero-terminated strings. */
#include <changeling_string.h>

int strncmp(const char *a, const char *b, size_t n) {
    for (; n; n--, a++, b++) {
        if (*a != *b || !*a) return (int)(uint8_t)*a - (int)(uint8_t)*b;
    }
    return 0;
}
