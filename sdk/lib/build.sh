#!/bin/sh
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
# build.sh <output dir>  ->  <output dir>/libchangeling.a
# The small C library of the SDK (memcpy, memset, ... in place of avr-libc). One function per object file, so
# that the linker takes only the functions a program uses. Link with -L<output dir> -lchangeling -lgcc.
set -e
LIB=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-build}
CC=${AVR_CC:-avr-gcc}
AR=${AVR_AR:-avr-ar}
mkdir -p "$OUT/libchangeling"
for f in "$LIB"/*.c; do
    n=$(basename "$f" .c)
    "$CC" -mmcu=attiny40 -Os -Wall -Wextra -ffreestanding -fno-builtin -fno-tree-loop-distribute-patterns -I"$LIB/../include" -c "$f" -o "$OUT/libchangeling/$n.o"
done
rm -f "$OUT/libchangeling.a"
"$AR" rcs "$OUT/libchangeling.a" "$OUT"/libchangeling/*.o
