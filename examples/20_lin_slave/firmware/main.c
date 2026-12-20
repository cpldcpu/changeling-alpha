/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * examples/20_lin_slave -- LIN 2.x auto-baud slave node.
 *
 * Works identically on ARCH=alpha-lite and ARCH=alpha at 60.000 MHz peripheral
 * clock / 30.000 MHz core clock (CLKCDIV=1).
 *
 * Pinout:
 *   uio[0]     LIN_TX  (LC_T0, idle high)
 *   uio[1]     LIN_RX  (LC_R0 with LCC_HDX + Timer 0 TCAP)
 *   uo_out[3]  ACT_LED (toggles on each valid frame)
 *   uo_out[5]  PWM0    (Red   channel, ID 0x10 byte 0)
 *   uo_out[6]  PWM1    (Green channel, ID 0x10 byte 1)
 *   uo_out[7]  PWM2    (Blue  channel, ID 0x10 byte 2)
 *   ui_in[7:5] Digital inputs reported in ID 0x11 byte 0 (bits [2:0])
 *
 * Protocol (LIN 2.x enhanced checksum):
 *   - Auto-baud detects dominant Break (>= 12 bit times) followed by Sync 0x55
 *     using Timer 0 input capture (TCAP) at 3.750 MHz (16x prescaler).
 *   - ID 0x10 (PID 0x50, M->S, 3 bytes + checksum): sets PWM0..2.
 *   - ID 0x11 (PID 0x11, S->M, 2 bytes + checksum): replies with
 *     { (PINB >> 5) & 7, frame_cnt, enhanced_checksum }.
 */

#include <changeling.h>

#define LIN_RX_MASK     0x02u
#define LIN_TX_MASK     0x01u
#define ACT_LED_MASK    0x08u

#define ID_PWM_WRITE    0x10u
#define ID_STATUS_READ  0x11u

/* Timer 0 runs at 60 MHz / 16 = 3.750 MHz (266.67 ns per tick). */
#define MIN_BREAK_TICKS 1800u   /* 480 us (covers 19.2 kbps 13-bit break = 677 us) */
#define SYNC_DT8_MIN    800u    /* ~37.5 kbps upper bound */
#define SYNC_DT8_MAX    6500u   /* ~4.6 kbps lower bound (covers 4.8 kbps) */
#define EDGE_TIMEOUT    8000u   /* ~2.13 ms between consecutive Sync falling edges */

static uint16_t g_bit_ticks;
static uint8_t  g_frame_cnt;

static uint8_t lin_pid(uint8_t id) {
    uint8_t p0 = (uint8_t)(((id >> 0) ^ (id >> 1) ^ (id >> 2) ^ (id >> 4)) & 1u);
    uint8_t p1 = (uint8_t)((~((id >> 1) ^ (id >> 3) ^ (id >> 4) ^ (id >> 5))) & 1u);
    return (uint8_t)((id & 0x3Fu) | (p0 << 6) | (p1 << 7));
}

static uint8_t csum_add(uint8_t sum, uint8_t b) {
    uint16_t s = (uint16_t)sum + b;
    if (s >= 256u) {
        s -= 255u;
    }
    return (uint8_t)s;
}

static uint8_t cap_edge(uint8_t fall, uint16_t *out, uint8_t use_tmo, uint16_t tmo) {
    TCAP = (uint8_t)(TCAP_SRC_PIN | TCAP_PIN(1) | (fall ? TCAP_FALL : 0u));
    IFRL = (uint8_t)EV_CAPT;
    uint16_t t0 = timer_count();
    while (!(IFRL & (uint8_t)EV_CAPT)) {
        if (use_tmo && (uint16_t)(timer_count() - t0) >= tmo) {
            return 0u;
        }
    }
    *out = timer_capture();
    IFRL = (uint8_t)EV_CAPT;
    return 1u;
}

static void lin_configure(uint16_t bit_ticks) {
    uint8_t pre = 4u;
    uint16_t b = bit_ticks;
    while (b > 240u && pre < 7u) {
        b = (uint16_t)((b + 1u) >> 1);
        pre++;
    }
    uint8_t b8 = (uint8_t)b;
    uint8_t a8 = (uint8_t)(b8 >> 1);

    LC_REG(LC_T0, LC_CTRL)  = 0u;
    LC_REG(LC_T0, LC_PIN)   = LCP_OEM_ON;
    LC_REG(LC_T0, LC_OUT)   = (uint8_t)(LCO_OUTSEL(0) | LCO_OUTEN);
    LC_REG(LC_T0, LC_CLK)   = 0u;
    LC_REG(LC_T0, LC_TIM)   = 0u;
    LC_REG(LC_T0, LC_A_REG) = 0u;
    LC_REG(LC_T0, LC_B_REG) = b8;
    LC_REG(LC_T0, LC_C_REG) = 0u;
    LC_REG(LC_T0, LC_DEC)   = 0u;
    LC_REG(LC_T0, LC_ENC)   = LUT_ENC_NRZ;
    LC_REG(LC_T0, LC_SH)    = (uint8_t)(LCH_LEN(8) | LCH_LSBF | LCH_SS);
    LC_REG(LC_T0, LC_MATCH) = 0u;
    LC_REG(LC_T0, LC_RUN)   = LCR_IDLE;
    LC_REG(LC_T0, LC_EVM)   = LCS_TXE;
    LC_REG(LC_T0, LC_CS)    = 0u;
    LC_REG(LC_T0, LC_CTRL)  = (uint8_t)(LCC_EN | LCC_TXEN | LCC_PRE(pre));

    LC_REG(LC_R0, LC_CTRL)  = 0u;
    LC_REG(LC_R0, LC_PIN)   = (uint8_t)(LCP_INSEL(1) | LCP_FILT_3);
    LC_REG(LC_R0, LC_OUT)   = 0u;
    LC_REG(LC_R0, LC_CLK)   = 0u;
    LC_REG(LC_R0, LC_TIM)   = (uint8_t)(LCT_EDGE_FALL | LCT_ACC_WAIT | LCT_STOP_FRAME);
    LC_REG(LC_R0, LC_A_REG) = a8;
    LC_REG(LC_R0, LC_B_REG) = b8;
    LC_REG(LC_R0, LC_C_REG) = 0u;
    LC_REG(LC_R0, LC_DEC)   = LUT_DEC_LEVEL;
    LC_REG(LC_R0, LC_ENC)   = 0u;
    LC_REG(LC_R0, LC_SH)    = (uint8_t)(LCH_LEN(8) | LCH_LSBF | LCH_SS);
    LC_REG(LC_R0, LC_MATCH) = 0u;
    LC_REG(LC_R0, LC_RUN)   = 0u;
    LC_REG(LC_R0, LC_EVM)   = LCS_RXF;
    LC_REG(LC_R0, LC_CS)    = 0u;
    LC_REG(LC_R0, LC_CTRL)  = (uint8_t)(LCC_EN | LCC_RXEN | LCC_HDX | LCC_PRE(pre));
}

static void wait_break_and_sync(void) {
    for (;;) {
        uint16_t t_fall, t_rise;
        uint16_t e[5];
        uint8_t ok = 1u;

        LC_REG(LC_R0, LC_CTRL) = 0u;

        /* Wait for dominant Break start (falling edge) and end (rising edge). */
        cap_edge(1u, &t_fall, 0u, 0u);
        cap_edge(0u, &t_rise, 0u, 0u);
        uint16_t low_ticks = (uint16_t)(t_rise - t_fall);
        if (low_ticks < MIN_BREAK_TICKS) {
            continue;
        }

        /* Capture 5 falling edges of Sync byte 0x55 (start bit + bits 1, 3, 5, 7). */
        for (uint8_t i = 0u; i < 5u; i++) {
            if (!cap_edge(1u, &e[i], 1u, EDGE_TIMEOUT)) {
                ok = 0u;
                break;
            }
        }
        if (!ok) {
            continue;
        }

        uint16_t dt8 = (uint16_t)(e[4] - e[0]);
        if (dt8 < SYNC_DT8_MIN || dt8 > SYNC_DT8_MAX) {
            continue;
        }
        if (low_ticks < (uint16_t)(dt8 + (dt8 >> 1))) {
            continue;
        }

        uint16_t avg = (uint16_t)(dt8 >> 2);
        uint16_t tol = (uint16_t)(avg >> 3); /* +-12.5% */
        for (uint8_t i = 0u; i < 4u; i++) {
            uint16_t d = (uint16_t)(e[i + 1u] - e[i]);
            if (d < (uint16_t)(avg - tol) || d > (uint16_t)(avg + tol)) {
                ok = 0u;
                break;
            }
        }
        if (!ok) {
            continue;
        }

        /* Wait for Stop bit of 0x55 so LC_R0 arms during idle high before PID. */
        uint16_t t0 = timer_count();
        while (!(PINR & LIN_RX_MASK)) {
            if ((uint16_t)(timer_count() - t0) >= EDGE_TIMEOUT) {
                ok = 0u;
                break;
            }
        }
        if (!ok) {
            continue;
        }

        g_bit_ticks = (uint16_t)((dt8 + 4u) >> 3);
        lin_configure(g_bit_ticks);
        return;
    }
}

static uint8_t rx_byte_timeout(uint8_t *out) {
    uint16_t tmo = (uint16_t)(g_bit_ticks * 24u);
    uint16_t t0 = timer_count();
    for (;;) {
        uint8_t st = LR0STAT;
        if (st & LCS_RXF) {
            uint8_t b = LR0DATA;
            if (st & (LCS_FERR | LCS_OVR)) {
                LR0STAT = (uint8_t)(LCS_FERR | LCS_OVR);
                return 0u;
            }
            *out = b;
            return 1u;
        }
        if ((uint16_t)(timer_count() - t0) >= tmo) {
            return 0u;
        }
    }
}

static void tx_byte(uint8_t b) {
    while (!(LT0STAT & LCS_TXE)) {}
    LT0DATA = b;
}

int main(void) {
    /* 60.000 MHz peripherals, 30.000 MHz core (CLKCDIV=1). */
    clk_use_ext(1u, 0u);

    /* uio[0] idle high before LC_T0 takes over. */
    PORT = LIN_TX_MASK;
    DDR  = LIN_TX_MASK;

    /* Timer 0 free-running at 60 MHz / 16 = 3.750 MHz. */
    TCR = (uint8_t)(TCR_RUN | TCR_PS(4));

    /* PWM0..2 on uo_out[5:7]: 60 MHz / 16 / 255 = 14.71 kHz, exact 0..255 duty. */
    PWMTOP = 254u;
    PWM0 = 0u;
    PWM1 = 0u;
    PWM2 = 0u;
    PWMC = (uint8_t)(PWMC_PS(4) | PWMC_EN(0) | PWMC_EN(1) | PWMC_EN(2));

    g_frame_cnt = 0u;

    for (;;) {
        uint8_t pid;
        wait_break_and_sync();

        if (!rx_byte_timeout(&pid)) {
            continue;
        }
        uint8_t id = (uint8_t)(pid & 0x3Fu);
        if (pid != lin_pid(id)) {
            continue;
        }

        if (id == ID_PWM_WRITE) {
            uint8_t d0, d1, d2, rx_csum;
            if (!rx_byte_timeout(&d0) || !rx_byte_timeout(&d1) ||
                !rx_byte_timeout(&d2) || !rx_byte_timeout(&rx_csum)) {
                continue;
            }
            uint8_t s = csum_add(pid, d0);
            s = csum_add(s, d1);
            s = csum_add(s, d2);
            if ((uint8_t)(s + rx_csum) != 0xFFu) {
                continue;
            }
            PWM0 = d0;
            PWM1 = d1;
            PWM2 = d2;
            g_frame_cnt++;
            PORTC ^= ACT_LED_MASK;
        } else if (id == ID_STATUS_READ) {
            uint16_t t0 = timer_count();
            while ((uint16_t)(timer_count() - t0) < g_bit_ticks) {}
            uint8_t b0 = (uint8_t)((PINB >> 5) & 0x07u);
            uint8_t b1 = g_frame_cnt;
            uint8_t s = csum_add(pid, b0);
            s = csum_add(s, b1);
            uint8_t cs = (uint8_t)(~s);
            tx_byte(b0);
            tx_byte(b1);
            tx_byte(cs);
            while (LT0STAT & LCS_BUSY) {}
            PORTC ^= ACT_LED_MASK;
        }
    }
}
