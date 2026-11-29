/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * Starter firmware template for Changeling-alpha (Core 0 @ 30 MHz from 60 MHz EXT).
 *
 * Demonstrates:
 *   - Formatted host logging via `mbx_printf` over MBDATA (`USE_MBX_PRINTF = 1`)
 *   - Reclaimed output uo_out[0] (`PORTC[0]`, shared with SPI MISO when CS_N=0)
 *   - Dedicated output uo_out[3] (`PORTC[3]`) and bidirectional GPIO `uio[0]`
 *   - Optional runtime host-link lockout via CCP-protected HOSTCTL (`0x3F5A`)
 *   - Event-driven host mailbox input (`mbx_getc()`, `wait_for(EV_MBX)`)
 */

#include <changeling.h>

int main(void) {
    /* Optional: lock out the 1-wire link after boot if uio[7] is used as GPIO/LC:
     *   prot_write(REG_HOSTCTL, HOSTCTL_OWDIS);
     */

    /* Drive uo_out[0] high (visible whenever SPI CS_N=1 or HOSTCTL.SPIDIS=1)
     * and uo_out[3] low; configure uio[0] as a bidirectional output. */
    PORTC = 0x01;
    DDR   = 0x01;
    PORT  = 0x00;

    mbx_printf("Changeling OK\n");

    uint16_t count = 0u;
    for (;;) {
        uint8_t rx = mbx_getc();
        PORTC ^= 0x08;
        PORT  ^= 0x01;
        count++;
        mbx_printf("#%u rx=0x%02X (%d)\n", count, (unsigned int)rx, (int)(int8_t)rx);
    }
}
