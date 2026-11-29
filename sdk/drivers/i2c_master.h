/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * i2c_master.h -- Production firmware I2C master driver for Changeling-alpha.
 * Derived from src/rsoc8/fw/i2cm.h using open-drain DDR switching on PINR/DDR/PORT.
 *
 * Configuration macros (override before #include <i2c_master.h>):
 *   I2C_SDA_MASK  Bit mask on uio (default 0x10 -> uio[4])
 *   I2C_SCL_MASK  Bit mask on uio (default 0x20 -> uio[5])
 *   I2C_Q         Quarter bit period in peripheral cycles (default 60 -> ~250 kHz @ 60 MHz, 50 kHz @ 12 MHz)
 *   I2C_STR_TMO   Clock-stretching timeout in peripheral cycles (default 3000)
 *   I2C_BUSY_TMO  Bus-idle wait timeout in peripheral cycles (default 600)
 */

#ifndef CHANGELING_I2C_MASTER_H
#define CHANGELING_I2C_MASTER_H

#include <changeling.h>

#ifndef I2C_SDA_MASK
#define I2C_SDA_MASK 0x10u
#endif
#ifndef I2C_SCL_MASK
#define I2C_SCL_MASK 0x20u
#endif
#ifndef I2C_Q
#define I2C_Q        60u
#endif
#ifndef I2C_STR_TMO
#define I2C_STR_TMO  3000u
#endif
#ifndef I2C_BUSY_TMO
#define I2C_BUSY_TMO 600u
#endif

#define I2C_OK   0u
#define I2C_NACK 1u
#define I2C_TMO  2u
#define I2C_BUSY 3u
#define I2C_ARB  4u

static uint8_t i2c_err;

static inline void i2c_hold(void) {
    delay_after(I2C_Q);
    wait_for(EV_DLY);
}

static inline void i2c_free(void) {
    DDR &= (uint8_t)~(I2C_SDA_MASK | I2C_SCL_MASK);
}

static void __attribute__((unused)) i2c_hold_high(void) {
    uint16_t t0 = time_now();
    while ((PINR & I2C_SCL_MASK) && (uint16_t)(time_now() - t0) < I2C_Q) {}
}

static void __attribute__((unused)) i2c_scl_release(void) {
    DDR &= (uint8_t)~I2C_SCL_MASK;
    if (PINR & I2C_SCL_MASK)
        return;
    uint16_t t0 = time_now();
    while (!(PINR & I2C_SCL_MASK)) {
        if ((uint16_t)(time_now() - t0) > I2C_STR_TMO) {
            i2c_err = I2C_TMO;
            i2c_free();
            return;
        }
    }
}

static void __attribute__((unused)) i2c_wait_free(void) {
    uint16_t t0 = time_now();
    while ((PINR & (I2C_SDA_MASK | I2C_SCL_MASK)) != (I2C_SDA_MASK | I2C_SCL_MASK)) {
        if ((uint16_t)(time_now() - t0) > I2C_BUSY_TMO) {
            i2c_err = (PINR & I2C_SCL_MASK) ? I2C_BUSY : I2C_TMO;
            return;
        }
    }
}

static void __attribute__((unused)) i2c_start(void) {
    i2c_err = I2C_OK;
    PORT &= (uint8_t)~(I2C_SDA_MASK | I2C_SCL_MASK);
    i2c_free();
    i2c_wait_free();
    if (i2c_err)
        return;
    DDR |= I2C_SDA_MASK;
    if (!(PINR & I2C_SCL_MASK)) {
        i2c_err = I2C_ARB;
        i2c_free();
        return;
    }
    i2c_hold();
    DDR |= I2C_SCL_MASK;
    i2c_hold();
}

static uint8_t __attribute__((unused)) i2c_bit(uint8_t out, uint8_t chk) {
    if (i2c_err)
        return 1u;
    if (out)
        DDR &= (uint8_t)~I2C_SDA_MASK;
    else
        DDR |= I2C_SDA_MASK;
    i2c_hold();
    i2c_scl_release();
    if (i2c_err)
        return 1u;
    uint8_t v = (PINR & I2C_SDA_MASK) ? 1u : 0u;
    if (chk && out && !v) {
        i2c_err = I2C_ARB;
        i2c_free();
        return v;
    }
    i2c_hold_high();
    DDR |= I2C_SCL_MASK;
    return v;
}

static void __attribute__((unused)) i2c_restart(void) {
    if (i2c_err)
        return;
    DDR &= (uint8_t)~I2C_SDA_MASK;
    i2c_hold();
    i2c_scl_release();
    if (i2c_err)
        return;
    i2c_hold();
    DDR |= I2C_SDA_MASK;
    i2c_hold();
    DDR |= I2C_SCL_MASK;
    i2c_hold();
}

static void __attribute__((unused)) i2c_stop(void) {
    if (i2c_err)
        return;
    DDR |= I2C_SDA_MASK;
    i2c_hold();
    i2c_scl_release();
    if (i2c_err)
        return;
    i2c_hold();
    DDR &= (uint8_t)~I2C_SDA_MASK;
    i2c_hold();
}

static uint8_t __attribute__((unused)) i2c_wr(uint8_t b) {
    for (uint8_t i = 0; i < 8u; i++) {
        i2c_bit(b & 0x80u, 1u);
        b <<= 1;
    }
    uint8_t a = i2c_bit(1u, 0u);
    if (i2c_err)
        return i2c_err;
    return a ? I2C_NACK : I2C_OK;
}

static uint8_t __attribute__((unused)) i2c_rd(uint8_t nack) {
    uint8_t b = 0;
    for (uint8_t i = 0; i < 8u; i++)
        b = (uint8_t)(b << 1) | i2c_bit(1u, 0u);
    i2c_bit(nack, 0u);
    return b;
}

static uint8_t __attribute__((unused)) i2c_recover(void) {
    i2c_err = I2C_OK;
    PORT &= (uint8_t)~(I2C_SDA_MASK | I2C_SCL_MASK);
    i2c_free();
    for (uint8_t i = 0; i < 9u; i++) {
        DDR |= I2C_SCL_MASK;
        i2c_hold();
        i2c_scl_release();
        if (i2c_err)
            return I2C_BUSY;
        i2c_hold();
        if (PINR & I2C_SDA_MASK)
            break;
    }
    DDR |= I2C_SCL_MASK;
    i2c_hold();
    DDR |= I2C_SDA_MASK;
    i2c_hold();
    i2c_scl_release();
    if (i2c_err)
        return I2C_BUSY;
    i2c_hold();
    DDR &= (uint8_t)~I2C_SDA_MASK;
    i2c_hold();
    i2c_err = I2C_OK;
    return ((PINR & (I2C_SDA_MASK | I2C_SCL_MASK)) == (I2C_SDA_MASK | I2C_SCL_MASK)) ? I2C_OK : I2C_BUSY;
}

#endif /* CHANGELING_I2C_MASTER_H */
