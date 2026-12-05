/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0 */
/* changeling_string.h -- the string and memory functions of the SDK library (sdk/lib, libchangeling.a).
 * The SDK does not use avr-libc; these are the functions of <string.h> that firmware for this chip needs.
 * GCC may call memcpy and memset by itself, for instance for structure copies. */
#ifndef CHANGELING_STRING_H
#define CHANGELING_STRING_H

#include <stddef.h>
#include <stdint.h>

void  *memcpy(void *dst, const void *src, size_t n);
void  *memmove(void *dst, const void *src, size_t n);
void  *memset(void *dst, int c, size_t n);
int    memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);
int    strcmp(const char *a, const char *b);
int    strncmp(const char *a, const char *b, size_t n);
char  *strcpy(char *dst, const char *src);

#endif /* CHANGELING_STRING_H */
