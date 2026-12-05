/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * i2c_cell.h -- I2C master (controller) with the bytes shifted by a line cell.
 *
 * Compared with i2c_master.h (every bit in firmware) the line cell generates SCL and shifts the eight data bits and the
 * acknowledge bit; the firmware does only START, repeated START and STOP and waits for the cell. The cell runs SPI mode 0
 * (clock idles low, data changes on the falling and is sampled on the rising edge of SCL, most significant bit first),
 * which is the I2C bit format. Both pins are open drain (REG_ODE): a one released by the cell is pulled up by the bus.
 *
 *   ARCH=alpha-lite   the merged simple cell rlc_lite of pair 1 (LC_LITE, SPI master mode)
 *   ARCH=alpha        transmit cell 1 and receive cell 1 (LC_T1/LC_R1, second output = SCL)
 *
 * Only the cells of pair 1 are used, so pair 0 stays free for USB, 10BASE-T or an I2C slave (on alpha the driver takes pair 1 for
 * its core, see I2C_CORE). The functions are the same
 * on both variants. The cell does not look at SCL: a device that stretches the clock is not supported (use i2c_master.h).
 *
 * Configuration macros (override before #include <i2c_cell.h>):
 *   I2C_SDA_PIN  uio pin of SDA (default 4)
 *   I2C_SCL_PIN  uio pin of SCL (default 5)
 *   I2C_PRE      cell prescaler, the cell tick is 2^I2C_PRE peripheral cycles (default 2)
 *   I2C_B        half period of SCL in cell ticks, 1..255 (default 75: 300 cycles = 100 kHz at 60 MHz peripherals)
 *   I2C_Q        quarter period for START, STOP and the set-up and hold times, in peripheral cycles (default 150)
 *   I2C_CORE     alpha only: the core that runs the driver (default 0). After reset pair 1 belongs to core 1; i2c_init()
 *                gives it to the core named here, so core 0 can use it.
 *
 * Use: i2c_init(); i2c_start(); i2c_write(addr << 1); i2c_write(reg); i2c_start(); i2c_write(addr << 1 | 1);
 *      b = i2c_read(0); b2 = i2c_read(1) (1 = no acknowledge after the last byte); i2c_stop().
 * i2c_write() returns 0 if the device acknowledged and 1 if not.
 * i2c_write_regs() and i2c_read_regs() wrap the register access with a pointer (EEPROM, sensors, expanders).
 */

#ifndef CHANGELING_I2C_CELL_H
#define CHANGELING_I2C_CELL_H

#include <changeling.h>

#ifndef I2C_SDA_PIN
#define I2C_SDA_PIN 4
#endif
#ifndef I2C_SCL_PIN
#define I2C_SCL_PIN 5
#endif
#ifndef I2C_PRE
#define I2C_PRE     2
#endif
#ifndef I2C_B
#define I2C_B       75
#endif
#ifndef I2C_Q
#define I2C_Q       150u
#endif
#ifndef I2C_CORE
#define I2C_CORE    0
#endif

#define I2C_SDA     (1u << I2C_SDA_PIN)
#define I2C_SCL     (1u << I2C_SCL_PIN)

#define I2C_OK      0u
#define I2C_NACK    1u

static uint8_t i2c_active;      /* a transfer is open: SCL is low and the cell owns the pins */

#ifdef __GNUC__
#define I2C_UNUSED __attribute__((unused))
#else
#define I2C_UNUSED
#endif

#ifdef CHANGELING_ALPHA_LITE

static void I2C_UNUSED i2c_cell_off(void) {
    LC_REG(LC_LITE, LL_CTRL) = 0u;
}

static void I2C_UNUSED i2c_cell_on(void) {
    LC_REG(LC_LITE, LL_CTRL) = (uint8_t)(LLC_TXEN | LLC_RXEN | LLC_IDLE | LLC_PRE(I2C_PRE));
}

/* Shift nbits (1..8) out and in, return the received bits (the cell is idle between the calls). */
static uint8_t I2C_UNUSED i2c_shift(uint8_t val, uint8_t nbits) {
    LC_REG(LC_LITE, LL_LEN) = (uint8_t)(nbits & 7u);
    LT1DATA = val;
    while (!(LR1STAT & LCS_RXF)) {}
    while (LT1STAT & LCS_BUSY) {}
    return LR1DATA;
}

static void I2C_UNUSED i2c_cell_setup(void) {
    LC_REG(LC_LITE, LL_PIN)  = (uint8_t)(LLP_OUTSEL(I2C_SDA_PIN) | LLP_INSEL(I2C_SDA_PIN));
    LC_REG(LC_LITE, LL_B)    = (uint8_t)I2C_B;
    LC_REG(LC_LITE, LL_SPI)  = (uint8_t)(LLS_CLKSEL(I2C_SCL_PIN) | LLS_SPIEN);
    LC_REG(LC_LITE, LL_EVM)  = 0u;
    LC_REG(LC_LITE, LL_CTRL) = 0u;
}

#else /* ARCH=alpha: full cells of pair 1 */

static void I2C_UNUSED i2c_cell_off(void) {
    LC_REG(LC_T1, LC_CTRL) = 0u;
    LC_REG(LC_R1, LC_CTRL) = 0u;
}

static void I2C_UNUSED i2c_cell_on(void) {
    LC_REG(LC_R1, LC_CTRL) = (uint8_t)(LCC_EN | LCC_RXEN | LCC_PRE(I2C_PRE));
    LC_REG(LC_T1, LC_CTRL) = (uint8_t)(LCC_EN | LCC_TXEN | LCC_PRE(I2C_PRE));
}

static uint8_t I2C_UNUSED i2c_shift(uint8_t val, uint8_t nbits) {
    uint8_t sh = LCH_LEN(nbits);
    LC_REG(LC_T1, LC_SH) = sh;
    LC_REG(LC_R1, LC_SH) = sh;
    LT1DATA = val;
    while (!(LR1STAT & LCS_RXF)) {}
    while (LT1STAT & LCS_BUSY) {}
    return LR1DATA;
}

static void I2C_UNUSED i2c_cell_setup(void) {
#if I2C_CORE == 0
    lc_set_owner((uint8_t)(lc_get_owner() & 0x01u));     /* pair 1 to core 0 */
#else
    lc_set_owner((uint8_t)(lc_get_owner() | 0x02u));     /* pair 1 to core 1 (reset value) */
#endif
    static const uint8_t cfg_t1[LC_NREG] = {
        0u, LCP_OEM_ON,
        LCO_OUTSEL(I2C_SDA_PIN) | LCO_OUTEN | LCO_NSEL(I2C_SCL_PIN) | LCO_NEN,
        LCK_NFN, LCT_TWOPH, 0u, (uint8_t)I2C_B, 0u, 0u, LUT_ENC_NRZ, LCH_LEN(8),
        0u, LCR_IDLE, 0u, 0u
    };
    static const uint8_t cfg_r1[LC_NREG] = {
        0u, LCP_INSEL(I2C_SDA_PIN), 0u, 0u, LCT_TRIG_PAIR,
        0u, 0u, 0u, LUT_DEC_LEVEL, 0u, LCH_LEN(8),
        0u, 0u, 0u, 0u
    };
    lc_setup(LC_T1, cfg_t1);
    lc_setup(LC_R1, cfg_r1);
}

#endif

static void I2C_UNUSED i2c_q(void) {
    delay_after(I2C_Q);
    wait_for(EV_DLY);
}

/* Bus idle: both lines released (pulled up), the cell off. */
static void I2C_UNUSED i2c_init(void) {
    ODE  |= (uint8_t)(I2C_SDA | I2C_SCL);          /* a one only releases the pin */
    PORT &= (uint8_t)~(I2C_SDA | I2C_SCL);
    DDR  &= (uint8_t)~(I2C_SDA | I2C_SCL);
    i2c_cell_setup();
    i2c_active = 0u;
}

/* START, or repeated START if a transfer is open. Leaves SCL low and hands both pins to the cell. */
static void I2C_UNUSED i2c_start(void) {
    if (i2c_active) {
        i2c_cell_off();                             /* the port register holds both lines low */
        i2c_q();
        DDR &= (uint8_t)~I2C_SDA;                   /* SDA high while SCL is low */
        i2c_q();
        DDR &= (uint8_t)~I2C_SCL;                   /* SCL high */
        i2c_q();
    }
    DDR |= I2C_SDA;                                 /* START: SDA falls while SCL is high */
    i2c_q();
    DDR |= I2C_SCL;
    i2c_q();
    i2c_cell_on();
    i2c_active = 1u;
}

/* STOP: SDA rises while SCL is high. */
static void I2C_UNUSED i2c_stop(void) {
    i2c_cell_off();                                 /* SCL and SDA are held low by the port register */
    i2c_q();
    DDR &= (uint8_t)~I2C_SCL;
    i2c_q();
    DDR &= (uint8_t)~I2C_SDA;
    i2c_q();
    i2c_active = 0u;
}

/* One byte to the device and the acknowledge bit back: 0 = acknowledged, 1 = not. */
static uint8_t I2C_UNUSED i2c_write(uint8_t b) {
    (void)i2c_shift(b, 8u);
    return i2c_shift(1u, 1u) & 1u;
}

/* One byte from the device. nack = 0: acknowledge (more bytes follow), 1: no acknowledge (last byte). */
static uint8_t I2C_UNUSED i2c_read(uint8_t nack) {
    uint8_t b = i2c_shift(0xFFu, 8u);
    (void)i2c_shift(nack ? 1u : 0u, 1u);
    return b;
}

/* Write n bytes to the register pointer reg of the device at the 7-bit address addr. Returns I2C_OK or I2C_NACK. */
static uint8_t I2C_UNUSED i2c_write_regs(uint8_t addr, uint8_t reg, const uint8_t *data, uint8_t n) {
    uint8_t err = I2C_OK;
    i2c_start();
    if (i2c_write((uint8_t)(addr << 1)) || i2c_write(reg))
        err = I2C_NACK;
    while (!err && n--) {
        if (i2c_write(*data++))
            err = I2C_NACK;
    }
    i2c_stop();
    return err;
}

/* Set the register pointer, then read n bytes (repeated START). Returns I2C_OK or I2C_NACK. */
static uint8_t I2C_UNUSED i2c_read_regs(uint8_t addr, uint8_t reg, uint8_t *data, uint8_t n) {
    i2c_start();
    if (i2c_write((uint8_t)(addr << 1)) || i2c_write(reg)) {
        i2c_stop();
        return I2C_NACK;
    }
    i2c_start();
    if (i2c_write((uint8_t)((addr << 1) | 1u))) {
        i2c_stop();
        return I2C_NACK;
    }
    while (n--)
        *data++ = i2c_read(n == 0u);
    i2c_stop();
    return I2C_OK;
}

#endif /* CHANGELING_I2C_CELL_H */
