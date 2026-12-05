/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- I2C temperature sensor with interrupt line for Changeling-alpha-lite and Changeling-alpha.
 *
 * Sensor: TMP102-compatible (12-bit temperature, 0.0625 C per step, thresholds T_LOW and T_HIGH, ALERT output, open drain,
 * active low) at the 7-bit address 0x48. The chip is the I2C master (sdk/drivers/i2c_cell.h, line cells of pair 1) and
 * programs the sensor for interrupt mode: ALERT goes low when the temperature reaches T_HIGH (30 C) and again when it falls
 * below T_LOW (28 C), and goes high when the chip reads the sensor.
 *
 * The chip does nothing in between: it waits for a change of the ALERT pin with the system clock stopped (stop mode, see
 * lp_stop() in sdk/include/changeling_clk.h) and reads the temperature when the pin goes low. It reports through the host-link
 * mailbox:  "TEMP SENSOR 25.00"  at start,  "ALERT HIGH 31.50"  and  "ALERT LOW 27.25"  on the alerts.
 *
 * Pinout: uio[4] SDA, uio[5] SCL (pull-ups), uio[6] ALERT (pull-up, input, PCMSK).
 */

#include <changeling.h>
#include <i2c_cell.h>

#define SENSOR_ADDR 0x48u
#define ALERT_MASK  0x40u       /* uio[6] */

#define REG_TEMP    0u
#define REG_CONFIG  1u
#define REG_TLOW    2u
#define REG_THIGH   3u

#define T_LOW_C     28
#define T_HIGH_C    30

static void put_dec(uint8_t v) {
    mbx_putc((char)('0' + v / 10u));
    mbx_putc((char)('0' + v % 10u));
}

/* temperature in steps of 1/16 C: "-12.50" */
static void put_temp(int16_t t16) {
    uint16_t a = (uint16_t)(t16 < 0 ? -t16 : t16);
    if (t16 < 0)
        mbx_putc('-');
    put_dec((uint8_t)(a >> 4));
    mbx_putc('.');
    put_dec((uint8_t)(((a & 15u) * 25u) >> 2));
}

static uint8_t sensor_write16(uint8_t reg, uint16_t v) {
    uint8_t b[2];
    b[0] = (uint8_t)(v >> 8);
    b[1] = (uint8_t)v;
    return i2c_write_regs(SENSOR_ADDR, reg, b, 2u);
}

static int16_t sensor_temp(void) {
    uint8_t b[2];
    if (i2c_read_regs(SENSOR_ADDR, REG_TEMP, b, 2u) != I2C_OK)
        return (int16_t)0x8000;
    return (int16_t)(((uint16_t)b[0] << 8) | b[1]) >> 4;
}

int main(void) {
    clk_use_ext(1u, 0u);
    i2c_init();
    lp_init();
    PCMSK = ALERT_MASK;

    /* thresholds, then CONFIG: 12 bit, fault queue 1, active-low ALERT, interrupt mode (TM = 1) */
    if (sensor_write16(REG_TLOW, (uint16_t)((uint16_t)T_LOW_C << 8)) ||
        sensor_write16(REG_THIGH, (uint16_t)((uint16_t)T_HIGH_C << 8)) ||
        sensor_write16(REG_CONFIG, 0x62A0u)) {
        mbx_puts("NO SENSOR\n");
        for (;;)
            sleep();
    }
    mbx_puts("TEMP SENSOR ");
    put_temp(sensor_temp());
    mbx_putc('\n');

    for (;;) {
        IFRL = EV_PC;
        if (PINR & ALERT_MASK)
            lp_stop(EV_PC);                         /* no alert: the clock stops until the pin changes */
        if (PINR & ALERT_MASK)
            continue;                               /* the pin went high again (the alert was cleared) */

        int16_t t = sensor_temp();                  /* reading the sensor clears the alert */
        mbx_puts(t >= ((int16_t)T_HIGH_C << 4) ? "ALERT HIGH " : "ALERT LOW ");
        put_temp(t);
        mbx_putc('\n');
    }
}
