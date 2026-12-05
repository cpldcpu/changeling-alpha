/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- I2C master with line cell for Changeling-alpha-lite and Changeling-alpha.
 *
 * The SDK driver sdk/drivers/i2c_cell.h shifts the bytes with the line cells of pair 1 (rlc_lite on alpha-lite, the
 * full cells LC_T1/LC_R1 on alpha) at 100 kHz. The firmware does START and STOP only. It talks to a 24C02-type EEPROM
 * and reports the results through the host-link mailbox:
 *
 *   1. bus scan: every 7-bit address 0x08..0x77 is addressed with a write, a device answers with an acknowledge
 *   2. page write of 8 bytes to the EEPROM, then acknowledge polling until the internal write cycle is over
 *   3. read back with a repeated START (pointer write, restart, sequential read)
 *   4. random read of one byte, and a write to an address without a device (no acknowledge)
 *
 * Pinout: uio[4] SDA, uio[5] SCL, external pull-up resistors (4.7 kOhm to the supply) on both.
 */

#include <changeling.h>
#include <i2c_cell.h>

#define EE_ADDR     0x50u
#define EE_OFFSET   0x08u
#define EE_BYTES    8u
#define POLL_MAX    200u

static void put_hex4(uint8_t v) {
    v &= 0x0Fu;
    mbx_putc((char)(v < 10u ? (uint8_t)('0' + v) : (uint8_t)('A' + v - 10u)));
}

static void put_hex8(uint8_t v) {
    put_hex4(v >> 4);
    put_hex4(v);
}

static void scan(void) {
    mbx_puts("SCAN");
    for (uint8_t a = 0x08u; a < 0x78u; a++) {
        i2c_start();
        uint8_t nack = i2c_write((uint8_t)(a << 1));
        i2c_stop();
        if (!nack) {
            mbx_putc(' ');
            put_hex8(a);
        }
    }
    mbx_putc('\n');
}

int main(void) {
    uint8_t wr[EE_BYTES], rd[EE_BYTES];
    uint8_t i, polls, ok;

    clk_use_ext(1u, 0u);
    i2c_init();
    mbx_puts("I2C MASTER\n");

    scan();

    /* page write, then acknowledge polling: the EEPROM does not answer while it writes */
    for (i = 0u; i < EE_BYTES; i++)
        wr[i] = (uint8_t)(0xA0u + 3u * i);
    ok = (i2c_write_regs(EE_ADDR, EE_OFFSET, wr, EE_BYTES) == I2C_OK);
    for (polls = 0u; polls < POLL_MAX; polls++) {
        i2c_start();
        uint8_t nack = i2c_write((uint8_t)(EE_ADDR << 1));
        i2c_stop();
        if (!nack)
            break;
    }
    mbx_puts((ok && polls > 0u && polls < POLL_MAX) ? "EE WRITE OK\n" : "EE WRITE FAIL\n");

    ok = (i2c_read_regs(EE_ADDR, EE_OFFSET, rd, EE_BYTES) == I2C_OK);
    for (i = 0u; i < EE_BYTES; i++)
        ok &= (rd[i] == wr[i]);
    mbx_puts(ok ? "EE READ OK\n" : "EE READ FAIL\n");

    ok = (i2c_read_regs(EE_ADDR, EE_OFFSET + 5u, rd, 1u) == I2C_OK) && rd[0] == wr[5];
    mbx_puts(ok ? "EE RANDOM OK\n" : "EE RANDOM FAIL\n");

    ok = (i2c_write_regs(0x33u, 0u, wr, 1u) == I2C_NACK);
    mbx_puts(ok ? "NACK OK\n" : "NACK FAIL\n");

    mbx_puts("DONE\n");
    for (;;)
        sleep();
}
