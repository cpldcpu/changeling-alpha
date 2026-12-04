/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * Split-code linker script for 04_eth_webserver on alpha-lite (unified 4 KB SRAM):
 *   0x0000..0x07FF (phys 0x000..0x7FF, 2048 B) : text0 (crt0 + eth_10baset + main_c0)
 *   0x0040..0x027F (phys 0x800..0xA3F,  576 B) : data  (eth_frm[452] + .bss + stack)
 *   0x0A40..0x0FFF (phys 0xA40..0xFFF, 1472 B) : text1 (main_c1 + compiler helpers)
 */

OUTPUT_FORMAT("elf32-avr", "elf32-avr", "elf32-avr")
OUTPUT_ARCH(avr:100)

__RODATA_PM_OFFSET__ = DEFINED(__RODATA_PM_OFFSET__) ? __RODATA_PM_OFFSET__ : 0x4000;

MEMORY
{
  text0 (rx)   : ORIGIN = 0x0000,   LENGTH = 0x0800
  text1 (rx)   : ORIGIN = 0x0A10,   LENGTH = 0x05F0
  data  (rw!x) : ORIGIN = 0x800040, LENGTH = 0x0210
}

SECTIONS
{
  .text0 :
  {
    KEEP(*crt0.o(.vectors*))
    KEEP(*crt0.o(.init0))
    KEEP(*crt0.o(.init1))
    KEEP(*crt0.o(.init2))
    KEEP(*crt0.o(.init3))
    KEEP(*crt0.o(.init4))
    KEEP(*crt0.o(.init5))
    KEEP(*crt0.o(.init6))
    KEEP(*crt0.o(.init7))
    KEEP(*crt0.o(.init8))
    KEEP(*crt0.o(.init9))
    *crt0.o(.text .text.*)
    *eth_10baset.o(.text .text.*)
    *main_c0.o(.text .text.*)
    *main_c1.o(.text.poll_i2c .text.i2c_q .text.i2c_wr)
    KEEP(*(.fini*))
    . = ALIGN(2);
  } > text0

  .rodata0 (ADDR(.text0) + SIZEOF(.text0) + __RODATA_PM_OFFSET__) :
  {
    *crt0.o(.rodata .rodata*)
    *eth_10baset.o(.rodata .rodata*)
    *main_c0.o(.rodata .rodata*)
    . = ALIGN(2);
  } AT> text0

  .text1 :
  {
    *main_c1.o(.text .text.*)
    *(.text .text.*)
    . = ALIGN(2);
  } > text1

  .rodata1 (ADDR(.text1) + SIZEOF(.text1) + __RODATA_PM_OFFSET__) :
  {
    *(.rodata .rodata*)
    *(.gnu.linkonce.r*)
    . = ALIGN(2);
  } AT> text1

  .data :
  {
    PROVIDE(__data_start = .);
    *(.data .data* .gnu.linkonce.d*)
    . = ALIGN(2);
    PROVIDE(__data_end = .);
  } > data AT> text1

  __data_load_start = LOADADDR(.data);

  .noinit (NOLOAD) :
  {
    PROVIDE(__noinit_start = .);
    *(.noinit*)
    PROVIDE(__noinit_end = .);
  } > data

  .bss (NOLOAD) :
  {
    PROVIDE(__bss_start = .);
    *(.bss .bss* COMMON)
    PROVIDE(__bss_end = .);
    _end = .;
  } > data
}
