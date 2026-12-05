/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0 */
/* Firmware test 15, one core: the 4 KB data memory and the two CRC units.
   1. A pattern in the upper 2 KB (0x0840..0x103F) is written and read back; a variable in the lower 2 KB and the
      stack below 0x083F must not change (the upper half is not a copy of the lower half).
   2. Both CRC units at the same time from software: Ethernet CRC-32 on unit 0, CRC-16/USB on unit 1, compared with
      the published check values of "123456789".
   Exit code 0 = pass. */
#include "rpe.h"
#define EXIT(c) do { _IO8(0x1F) = (c); for (;;) ; } while (0)

static volatile uint8_t canary = 0x5A;
static const uint8_t msg[9] = { '1', '2', '3', '4', '5', '6', '7', '8', '9' };

static uint8_t pat(uint16_t a) { return (uint8_t)(a ^ (a >> 8) ^ 0xA5); }

int main(void)
{
    volatile uint8_t *p;
    uint16_t a;
    uint8_t i;
    /* ---- 1: upper half of the data memory */
    for (a = SRAM_HI_BASE; a < SRAM_HI_BASE + SRAM_HI_SIZE; a++) { p = (volatile uint8_t *)a; *p = pat(a); }
    if (canary != 0x5A) EXIT(1);
    for (a = SRAM_HI_BASE; a < SRAM_HI_BASE + SRAM_HI_SIZE; a++) { p = (volatile uint8_t *)a; if (*p != pat(a)) EXIT(2); }
    /* the lower half is separate memory: the byte 2 KB below an upper address is not the same */
    p = (volatile uint8_t *)(SRAM_HI_BASE + 0x100);
    *p = 0x11;
    if (*(volatile uint8_t *)(SRAM_HI_BASE + 0x100 - 0x800) == 0x11) EXIT(3);
    /* ---- 2: both CRC units fed by software, interleaved */
    crc_setup(CRC_RIGHT | CRC_SRC_SW, 31, 0xEDB88320ul, 0xFFFFFFFFul);   /* unit 0: Ethernet CRC-32 */
    crc1_setup(CRC_RIGHT | CRC_SRC_SW, 15, 0xA001u, 0xFFFFu);            /* unit 1: CRC-16/USB */
    for (i = 0; i < sizeof msg; i++) {
        CRCIN = msg[i];
        CRC1IN = msg[i];
        crc_wait();
        crc1_wait();
    }
    if ((crc_value() ^ 0xFFFFFFFFul) != 0xCBF43926ul) EXIT(4);
    if (((uint16_t)crc1_value() ^ 0xFFFFu) != 0xB4C8u) EXIT(5);
    EXIT(0);
}
