#!/bin/sh
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
# build_u.sh source out "defines"   builds fw/source.c with the defines into build/out.hex (core 0 image)
# example: sh fw/build_u.sh fwu_echo echo60 "-DCPB=60"
set -e
FW=$(dirname "$0")
SDK="$FW/../../../sdk"
mkdir -p build
sh "$SDK/lib/build.sh" build
S=$1; O=$2; D=$3
avr-gcc -mmcu=attiny40 -Os -Wall -ffreestanding -nostdlib -DCRT0_VECTORS -I"$SDK/include" -I"$FW" $D \
    -Wl,--defsym=__RODATA_PM_OFFSET__=0x4000 -Wl,--defsym=__DATA_REGION_LENGTH__=0x800 \
    -o build/$O.elf "$SDK/crt/crt0.S" "$FW/$S.c" $EXTRA -Lbuild -lchangeling -lgcc
avr-objcopy -O binary build/$O.elf build/$O.bin
python3 -c "
b=open('build/$O.bin','rb').read(); b+=b'\0'*(len(b)%2)
open('build/$O.hex','w').write('\n'.join('%04x'%(b[i]|b[i+1]<<8) for i in range(0,len(b),2))+'\n')
print('$O: %d bytes'%len(b))"
