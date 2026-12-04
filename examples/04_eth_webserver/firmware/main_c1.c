/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c1.c -- HTTP server & hardware I/O handler for 04_eth_webserver:
 * HTTP/1.0 server (HTML dashboard at '/' + JSON API at '/api') controlling
 * hardware PWM0..2 (uo_out[5:7]), GPIO outputs (uio[3:2]), digital inputs (ui_in[7:5]),
 * and live I2C LM75 temperature readout (uio[4:5]) via sdk/drivers/i2c_master.h.
 *
 * On ARCH=alpha, runs standalone on Core 1 via shared-SRAM IPC (ipc.h).
 * On ARCH=alpha-lite, links directly into the single-core image (web_init / web_handle_http).
 */

#include <changeling.h>
#include "ipc.h"

#ifdef CHANGELING_ALPHA_LITE
static uint8_t  web_pwm[3];
static uint8_t  web_gpio;
static uint8_t  web_i2c_ok;
static uint16_t web_i2c_raw;
static uint16_t web_reqs;

#define WEB_BUF       ETH_BUF
#define WEB_PWM       web_pwm
#define WEB_PWM0      web_pwm[0]
#define WEB_PWM1      web_pwm[1]
#define WEB_PWM2      web_pwm[2]
#define WEB_GPIO_OUT  web_gpio
#define WEB_I2C_OK    web_i2c_ok
#define WEB_I2C_RAW   web_i2c_raw
#define WEB_HTTP_REQS web_reqs
#else
#include <i2c_master.h>
#define WEB_BUF       ETH_BUF
#define WEB_PWM       IPC_PWM
#define WEB_PWM0      IPC_PWM0
#define WEB_PWM1      IPC_PWM1
#define WEB_PWM2      IPC_PWM2
#define WEB_GPIO_OUT  IPC_GPIO_OUT
#define WEB_I2C_OK    IPC_I2C_OK
#define WEB_I2C_RAW   IPC_I2C_RAW
#define WEB_HTTP_REQS IPC_HTTP_REQS
#endif

static uint8_t *wp;

static void emit_c(uint8_t c) {
    *wp++ = c;
}

static void __attribute__((noinline)) emit_s(const char *s) {
    while (*s)
        emit_c((uint8_t)*s++);
}

static void __attribute__((noinline)) emit_u16(uint16_t v) {
    static const uint16_t p10[4] = { 10000u, 1000u, 100u, 10u };
    uint8_t started = 0u;
    for (uint8_t i = 0; i < 4u; i++) {
        uint16_t d = p10[i];
        uint8_t q = 0u;
        while (v >= d) {
            v -= d;
            q++;
        }
        if (q || started) {
            started = 1u;
            emit_c((uint8_t)('0' + q));
        }
    }
    emit_c((uint8_t)('0' + (uint8_t)v));
}

static void __attribute__((noinline)) emit_kv(const char *prefix, uint16_t v) {
    emit_s(prefix);
    emit_u16(v);
}

static void __attribute__((noinline)) emit_inp(uint8_t ch, uint8_t v) {
#ifdef CHANGELING_ALPHA_LITE
    if (ch <= '2') {
        emit_c('P');
        emit_c(ch);
    } else {
        emit_c('G');
    }
    emit_s("<input name=");
    if (ch <= '2')
        emit_c('p');
    emit_c(ch);
    emit_kv(" value=", v);
    emit_s("><br>");
#else
    emit_c('P');
    emit_c(ch);
    emit_s("<input name=p");
    emit_c(ch);
    emit_kv(" size=3 value=", v);
    emit_s("><br>");
#endif
}

static void __attribute__((noinline)) emit_temp(uint8_t dot) {
    if (!WEB_I2C_OK) {
        emit_s(dot ? "N/A" : "null");
        return;
    }
    uint16_t raw = WEB_I2C_RAW;
    int8_t hi = (int8_t)(raw >> 8);
    uint8_t frac = ((uint8_t)raw & 0x80u) ? 5u : 0u;
    uint8_t mag = (uint8_t)hi;
    if (hi < 0) {
        emit_c('-');
        mag = (uint8_t)(-hi);
    }
    if (!dot) {
        emit_u16((uint16_t)(((uint16_t)mag << 3) + ((uint16_t)mag << 1) + frac));
        return;
    }
    emit_u16(mag);
    emit_c('.');
    emit_c((uint8_t)('0' + frac));
}

#ifdef CHANGELING_ALPHA_LITE
#define I2C_SDA_MASK 0x10u
#define I2C_SCL_MASK 0x20u

static void i2c_q(void) {
    delay_after(60u);
    wait_for(EV_DLY);
}

static uint8_t i2c_bit(uint8_t out) {
    if (out) DDR &= (uint8_t)~I2C_SDA_MASK; else DDR |= I2C_SDA_MASK;
    i2c_q();
    DDR &= (uint8_t)~I2C_SCL_MASK;
    while (!(PINR & I2C_SCL_MASK)) {}
    i2c_q();
    uint8_t v = (PINR & I2C_SDA_MASK) ? 1u : 0u;
    i2c_q();
    DDR |= I2C_SCL_MASK;
    return v;
}

static void i2c_start_op(uint8_t rep) {
    if (rep) {
        DDR &= (uint8_t)~I2C_SDA_MASK;
        i2c_q();
        DDR &= (uint8_t)~I2C_SCL_MASK;
        i2c_q();
    }
    DDR |= I2C_SDA_MASK;
    i2c_q();
    DDR |= I2C_SCL_MASK;
    i2c_q();
}

static uint8_t i2c_wr(uint8_t b) {
    for (uint8_t i = 0; i < 8u; i++) { i2c_bit(b & 0x80u); b <<= 1; }
    return i2c_bit(1u);
}

static uint8_t i2c_rd(uint8_t nack) {
    uint8_t b = 0u;
    for (uint8_t i = 0; i < 8u; i++) b = (uint8_t)(b << 1) | i2c_bit(1u);
    i2c_bit(nack);
    return b;
}

static void __attribute__((noinline)) poll_i2c(void) {
    uint8_t addr_w = (uint8_t)(LM75_ADDR << 1);
    PORT &= (uint8_t)~(I2C_SDA_MASK | I2C_SCL_MASK);
    DDR  &= (uint8_t)~(I2C_SDA_MASK | I2C_SCL_MASK);
    i2c_start_op(0u);
    if (i2c_wr(addr_w) || i2c_wr(0x00u)) {
        WEB_I2C_OK = 0u;
    } else {
        i2c_start_op(1u);
        if (i2c_wr((uint8_t)(addr_w | 1u))) {
            WEB_I2C_OK = 0u;
        } else {
            uint8_t hi = i2c_rd(0u);
            uint8_t lo = i2c_rd(1u);
            WEB_I2C_RAW = ((uint16_t)hi << 8) | lo;
            WEB_I2C_OK  = 1u;
        }
    }
    DDR |= I2C_SDA_MASK;
    i2c_q();
    DDR &= (uint8_t)~I2C_SCL_MASK;
    i2c_q();
    DDR &= (uint8_t)~I2C_SDA_MASK;
    i2c_q();
}
#else
static void __attribute__((noinline)) poll_i2c(void) {
    uint8_t addr_w = (uint8_t)(LM75_ADDR << 1);
    i2c_start();
    if (i2c_wr(addr_w) != I2C_OK || i2c_wr(0x00u) != I2C_OK)
        goto fail;
    i2c_restart();
    if (i2c_wr((uint8_t)(addr_w | 1u)) != I2C_OK)
        goto fail;
    uint8_t hi = i2c_rd(0u);
    uint8_t lo = i2c_rd(1u);
    i2c_stop();
    if (i2c_err)
        goto fail_nostop;
    WEB_I2C_RAW = ((uint16_t)hi << 8) | lo;
    WEB_I2C_OK  = 1u;
    return;
fail:
    i2c_stop();
fail_nostop:
    WEB_I2C_OK = 0u;
}
#endif

static void apply_outputs(void) {
    PWM0 = WEB_PWM0;
    PWM1 = WEB_PWM1;
    PWM2 = WEB_PWM2;
    PORT = (uint8_t)((PORT & ~0x0Cu) | ((WEB_GPIO_OUT & 0x03u) << 2));
}

/* Parses ?p0=..&p1=..&p2=..&g=.. sequentially using NUL sentinel at end. */
static void __attribute__((noinline)) parse_query(const uint8_t *p) {
    while (*p != '?') {
        if (*p < ' ')
            return;
        p++;
    }
    p++;

    while (*p > ' ') {
        uint8_t k0 = *p++;
        uint8_t k1 = *p;
        while (*p != '=' && *p != '&' && *p > ' ')
            p++;
        if (*p != '=') {
            if (*p == '&') p++;
            continue;
        }
        p++;

        uint8_t val = 0u;
        while (*p >= '0' && *p <= '9') {
            uint8_t d = (uint8_t)(*p++ - '0');
            if (val > 25u || (val == 25u && d > 5u))
                val = 255u;
            else
                val = (uint8_t)((val << 3) + (val << 1) + d);
        }

        if (k0 == 'p' && k1 >= '0' && k1 <= '2')
            WEB_PWM[(uint8_t)(k1 - '0')] = val;
        else if (k0 == 'g')
            WEB_GPIO_OUT = (uint8_t)(val & 0x03u);

        if (*p == '&')
            p++;
    }
}

static uint16_t format_http(uint16_t req_off, uint16_t rlen) {
    uint8_t *req = WEB_BUF + req_off;

    uint8_t api = (rlen >= 8u && req[5] == 'a' && req[6] == 'p' && req[7] == 'i');
    uint8_t qlen = (rlen > 120u) ? 120u : (uint8_t)rlen;
    req[qlen] = 0u;
    parse_query(req);
    apply_outputs();
    poll_i2c();

    WEB_HTTP_REQS++;

    wp = WEB_BUF + 54;
    emit_s("HTTP/1.0 200 OK\r\nContent-Type: ");
    emit_s(api ? "application/json\r\n\r\n{\"temp_c10\":"
#ifdef CHANGELING_ALPHA_LITE
               : "text/html\r\n\r\nChangeling-alpha<br>Temp: ");
#else
               : "text/html\r\n\r\n<h3>Changeling-alpha</h3>Temp: ");
#endif
    emit_temp(!api);

    if (api) {
        emit_kv(",\"i2c\":", WEB_I2C_OK);
        emit_kv(",\"pwm\":[", WEB_PWM0);
        emit_kv(",", WEB_PWM1);
        emit_kv(",", WEB_PWM2);
        emit_kv("],\"gpio\":", WEB_GPIO_OUT);
        emit_kv(",\"in\":", (uint8_t)((PINB >> 5) & 0x07u));
        emit_kv(",\"req\":", WEB_HTTP_REQS);
        emit_c('}');
    } else {
        emit_kv(" C | In: ", (uint8_t)((PINB >> 5) & 0x07u));
        emit_s("<form>");
        emit_inp('0', WEB_PWM0);
        emit_inp('1', WEB_PWM1);
        emit_inp('2', WEB_PWM2);
#ifdef CHANGELING_ALPHA_LITE
        emit_inp('g', WEB_GPIO_OUT);
        emit_s("<button>Set</button></form><a href=/api>JSON</a>");
#else
        emit_s("G<input name=g");
        emit_kv(" size=3 value=", WEB_GPIO_OUT);
        emit_s("><button>Set</button></form><a href=/api>JSON</a>");
#endif
    }

    return (uint16_t)(wp - (WEB_BUF + 54));
}

static void init_http_io(void) {
    DDR  = 0x0Cu;                           /* uio[3:2] outputs, uio[5:4] open-drain I2C */
    PORT = 0x00u;

    WEB_PWM0      = 64u;
    WEB_PWM1      = 128u;
    WEB_PWM2      = 192u;
    WEB_GPIO_OUT  = 0u;
    WEB_HTTP_REQS = 0u;

    PWMTOP = 255u;
    apply_outputs();
    PWMC = (uint8_t)(PWMC_EN(0) | PWMC_EN(1) | PWMC_EN(2) | PWMC_PS(4)); /* ~14.65 kHz @ 60 MHz */

    poll_i2c();
}

#ifdef CHANGELING_ALPHA_LITE
void web_init(void) {
    init_http_io();
}

uint16_t web_handle_http(uint16_t req_off, uint16_t req_len) {
    return format_http(req_off, req_len);
}
#else
int main(void) {
    init_http_io();
    IPC_C1_READY = 0xA5u;

    for (;;) {
        if (IPC_REQ_READY) {
            IPC_RESP_LEN  = format_http(IPC_REQ_OFF, IPC_REQ_LEN);
            IPC_REQ_READY = 0u;
        }
    }
}
#endif
