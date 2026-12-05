#!/bin/sh
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
# Firmware tests on the alpha-lite system testbench. Needs: iverilog, avr-gcc (freestanding, SDK startup and library; no avr-libc), python3.
cd "$(dirname "$0")/.."
mkdir -p build
export ARCH_DEFS=-DCHANGELING_ALPHA_LITE
RTLDIR=../src/rsoc8/rtl
FW=../src/rsoc8/fw
RTL=${RTL:-"$RTLDIR/rcore8d.v $RTLDIR/rsingle.v $RTLDIR/rlinecells.v $RTLDIR/rlcports_lite.v $RTLDIR/revents_lite.v $RTLDIR/rtimers_lite.v $RTLDIR/rclock.v $RTLDIR/rhost_lite.v $RTLDIR/rpe_top_lite.v $RTLDIR/rpe_osc_stub.v sram_model/RM_IHPSG13_1P_1024x32_c2_bm_bist.v sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v"}
iverilog -g2005 -DSIM -DFUNCTIONAL -o build/tb_sys_lite.vvp tb/tb_sys_lite.v $RTL || exit 1
for f in fw1 fw6 fw7 fw8 fwh; do sh $FW/build.sh $f > /dev/null || exit 1; done
echo "fw1 (UART through line cells, time base, pin change interrupt, flags):      $(vvp -n build/tb_sys_lite.vvp +hex=build/fw1.hex 2>/dev/null | grep -E 'EXIT|TIMEOUT')"
r() { vvp -n build/tb_sys_lite.vvp "$@" 2>/dev/null | grep -E 'EXIT|TIMEOUT|PWM|HOST' | tr '\n' ' '; echo; }
printf "fw6 (timer compare and capture, PWM, CRC from software and from line cells): "; r +hex=build/fw6.hex
printf "fw7 (clocking: dividers, measurement against a reference pin, window, outputs): "; r +hex=build/fw7.hex +ref=1250000
printf "fw8 (program protection: write enables, limit, lock):                         "; r +hex=build/fw8.hex
printf "fw1 loaded through the host link:                                             "; r +hex=build/fw1.hex +spiload
BRK=$(( 0x$(avr-nm build/fwh.elf | awk '$3=="tick"{print $1}') / 2 ))
printf "host link: status, mailbox, halt, memory and register access, step, inject, break: "; r +hex=build/fwh.hex +htest=1 +brk=$BRK +maxcyc=3000000
printf "the same with the core clock enabled every third cycle:                          "; r +hex=build/fwh.hex +htest=1 +brk=$BRK +maxcyc=3000000 +cdiv=3
printf "the same with the core clock enabled every second cycle (reset value):           "; r +hex=build/fwh.hex +htest=1 +brk=$BRK +maxcyc=3000000 +cdivreset
echo "-- core at half the clock rate (+cdiv=2), peripherals at the full rate"
printf "fw1: "; r +hex=build/fw1.hex +cdiv=2
printf "fw6: "; r +hex=build/fw6.hex +cdiv=2
python3 tests/tim_lite_test.py 0 100
# USB HID device against the host model (enumeration, faults, reports)
python3 $FW/gen_usb_desc.py $FW build > /dev/null; CRT0_FLAGS="" DATA_START=0x800440 EXTRA=$FW/usb_stack.S sh $FW/build.sh fwusb 0 > /dev/null || exit 1
u() { vvp -n build/tb_sys_lite.vvp "$@" 2>&1 | grep -E "USB PASS|USB errors|FAIL|SENSOR:" | cut -c1-150 | tr '\n' ' '; }
printf "fwusb (USB HID device, enumeration by the host model), divider 1 and 3:  "; u +hex=build/fwusb.hex +usbhost +maxcyc=9000000; u +hex=build/fwusb.hex +usbhost +cdiv=3 +maxcyc=9000000; echo
printf "fwusb, HID class requests (GET/SET_REPORT with OUT data stage, GET_CONFIGURATION, GET_IDLE, protocol) and endpoint 0 robustness, short enumeration: "; u +hex=build/fwusb.hex +usbhost +quick +feat +ep0 +maxcyc=20000000; echo
iverilog -g2005 -o build/tb_sync_lite.vvp tb/tb_sync_lite.v $RTLDIR/rlcports_lite.v $RTLDIR/rlinecells.v && vvp -n build/tb_sync_lite.vvp | grep -E "PASS|errors"
iverilog -g2005 -o build/tb_clk.vvp tb/tb_clk.v $RTLDIR/rclock.v $RTLDIR/rlinecells.v && printf "clocking block, two unrelated clocks: " && vvp -n build/tb_clk.vvp | grep -E "PASS|FAIL|errors|shortest" | tr "\n" " "; echo
# 10BASE-T frame check with fixed Ethernet CRC-32 mode
sh $FW/build.sh fw14 > /dev/null 2>&1 || exit 1; cp build/fw14.hex build/fw14_good.hex
EXTRA=-DBAD sh $FW/build.sh fw14 > /dev/null 2>&1 || exit 1; cp build/fw14.hex build/fw14_bad.hex
printf "fw14 (10BASE-T frame check with the CRC unit), good frame, then a wrong bit: "; r +hex=build/fw14_good.hex +eth=60000 +ethfcs +ethstart=15000000 +maxcyc=60000 | tr '\n' ' '; r +hex=build/fw14_bad.hex +eth=60000 +ethfcs +ethbad=7 +ethstart=15000000 +maxcyc=60000
# oscillator: the same top level with the oscillator model in place of the stub
sh $FW/build.sh fw9 > /dev/null || exit 1
iverilog -g2005 -DSIM -DFUNCTIONAL -DOSCMODEL -o build/tb_sys_osc_lite.vvp tb/tb_sys_lite.v tb/osc_model.v $(echo $RTL | sed "s# $RTLDIR/rpe_osc_stub.v##") || exit 1
printf "fw9 (switch to the oscillator, trim loop, clock output), strap low:  "; vvp -n build/tb_sys_osc_lite.vvp +hex=build/fw9.hex +ref=5000000 +maxcyc=400000 2>/dev/null | grep -E 'EXIT|TIMEOUT|PINS' | tr '\n' ' '; echo
printf "fw9, strap high, host link at 1 MHz:                                 "; vvp -n build/tb_sys_osc_lite.vvp +hex=build/fw9.hex +ref=5000000 +maxcyc=400000 +strap +spihalf=500 2>/dev/null | grep -E 'EXIT|TIMEOUT|PINS' | tr '\n' ' '; echo
sh $FW/build_usbo.sh > /dev/null || exit 1
printf "fwusbo (USB HID device on the oscillator, trimmed by the keep-alive signal), start -15 %% and +12 %%: "; for e in 0.85 1.12; do vvp -n build/tb_sys_osc_lite.vvp +hex=build/fwusbo.hex +usbhost +oscusb +oscerr=$e +maxcyc=4000000 2>&1 | grep -E "USB PASS|USB errors|FAIL" | cut -c1-120 | tr '\n' ' '; done; echo
