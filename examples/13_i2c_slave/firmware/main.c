/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main.c -- I2C slave (target) with line cells for Changeling-alpha-lite and Changeling-alpha.
 *
 * The chip is a small register-mapped peripheral at the 7-bit address 0x2A. Receive cell 0 is clocked by SCL and shifts in
 * the eight bits of a byte, transmit cell 0 shifts the bits of a read out on the falling edges of SCL. The firmware finds
 * START and STOP with the pin-change event on SDA, and drives the acknowledge bit through the direction register.
 * Standard mode and fast mode (100 and 400 kHz) work with the core at the reset divider.
 *
 * Registers (the pointer is the first byte of a write, it increments after each byte and wraps at 8):
 *   0  ID       0xC5, read only
 *   1  PWM0     duty of uo_out[5], 0..255
 *   2  PWM1     duty of uo_out[6]
 *   3  PWM2     duty of uo_out[7]
 *   4  OUT      bit 0 = uo_out[3], bit 1 = uo_out[4]
 *   5  INPUTS   uio[3:0], read only
 *   6  COUNT    number of transactions that ended with a STOP, read only (wraps at 256)
 *   7  SCRATCH  free
 * Writes take effect at the STOP.
 *
 * Pinout: uio[4] SDA, uio[5] SCL, pull-up resistors on the bus.
 */

#include <changeling.h>

#define SDA         0x10u
#define SCL         0x20u
#define I2C_ADDR    0x2Au
#define ID_VALUE    0xC5u
#define NREG        8u

static uint8_t regs[NREG];
static uint8_t ntx;

/*                                          CTRL                  PIN              OUT  CLK                       TIM                          A   B   C  DEC            ENC           SH           MATCH RUN EVM      CS */
static const uint8_t cfg_rx[LC_NREG] = { LCC_EN | LCC_RXEN, LCP_INSEL(4),      0u,  LCK_CSEL(5) | LCK_CEN, LCT_EDGE_RISE | LCT_TRIG_EDGE, 1u, 1u, 0u, LUT_DEC_LEVEL, 0u,           LCH_LEN(8), 0u, 0u,        LCS_RXF, 0u };
static const uint8_t cfg_tx[LC_NREG] = { LCC_EN,             LCP_OEM_BUSY,     LCO_OUTSEL(4), LCK_CSEL(5),  LCT_EDGE_RISE | LCT_TRIG_EDGE, 1u, 1u, 1u, 0u,            LUT_ENC_NRZ, LCH_LEN(8), 0u, LCR_IDLE,  0u,      0u };

static void rx_reset(void) {
    LC_REG(LC_R0, LC_CTRL) = 0u;
    LC_REG(LC_R0, LC_CTRL) = LCC_EN | LCC_RXEN;
}

static uint8_t rdreg(uint8_t i) {
    if (i == 0u) return ID_VALUE;
    if (i == 5u) return PINR & 0x0Fu;
    if (i == 6u) return ntx;
    return regs[i];
}

static void apply(void) {
    PWM0  = regs[1];
    PWM1  = regs[2];
    PWM2  = regs[3];
    PORTC = (uint8_t)((PORTC & ~0x18u) | ((regs[4] & 3u) << 3));
}

/* The eighth clock has been received: acknowledge in the ninth, return at its end. */
static void ack(void) {
    while (PINR & SCL) {}           /* the eighth clock ends */
    DDR |= SDA;                     /* SDA low */
    while (!(PINR & SCL)) {}
    while (PINR & SCL) {}           /* the ninth clock ends */
}

int main(void) {
    uint8_t p = 0u, b, v, ptr = 0u, first, busy = 0u, again = 0u, nack;

    clk_use_ext(1u, 0u);
    ODE   = SDA;                    /* the cell output only pulls SDA low */
    PORT &= (uint8_t)~(SDA | SCL);
    DDR  &= (uint8_t)~(SDA | SCL);
    PWMTOP = 255u;
    PWMC   = PWMC_PS(4) | PWMC_EN(0) | PWMC_EN(1) | PWMC_EN(2);
    lc_setup(LC_R0, cfg_rx);
    lc_setup(LC_T0, cfg_tx);
    PCMSK = SDA;

    for (;;) {
        if (!again) {
            IFRL = EV_PC;
            wait_for(EV_PC);
            p = PINR;
        }
        again = 0u;
        if ((p & (SDA | SCL)) == (SDA | SCL)) {         /* STOP */
            if (busy) { busy = 0u; ntx++; apply(); }
            continue;
        }
        if ((p & (SDA | SCL)) != SCL)                   /* not a START: SDA low while SCL is high */
            continue;
        busy = 1u;
        rx_reset();
        wait_for(EV_LR0);
        b = LR0DATA;
        if ((b >> 1) != I2C_ADDR) { busy = 0u; continue; }      /* another device: no acknowledge */

        if (b & 1u) {                                   /* read: the cell shifts the byte out */
            v = rdreg(ptr);
            ack();
            LC_REG(LC_T0, LC_OUT)  = LCO_OUTSEL(4) | LCO_OUTEN;     /* the cell takes the pin from the port register */
            LC_REG(LC_T0, LC_CTRL) = LCC_EN | LCC_TXEN;
            for (;;) {
                LT0DATA = v;                            /* starts at once: the first bit is on the pin */
                DDR &= (uint8_t)~SDA;                   /* only now release the acknowledge of the address */
                rx_reset();
                wait_for(EV_LR0);                       /* eight clocks have passed */
                (void)LR0DATA;
                ptr = (uint8_t)((ptr + 1u) & (NREG - 1u));
                v = rdreg(ptr);
                while (PINR & SCL) {}                   /* the cell releases SDA after the eighth falling edge */
                while (!(PINR & SCL)) {}                /* acknowledge clock of the master */
                nack = PINR & SDA;
                while (PINR & SCL) {}
                if (nack) break;
            }
            LC_REG(LC_T0, LC_OUT)  = LCO_OUTSEL(4);
            LC_REG(LC_T0, LC_CTRL) = LCC_EN;
            continue;
        }

        ack();                                          /* write: the pointer, then data bytes until STOP or restart */
        DDR &= (uint8_t)~SDA;
        rx_reset();
        first = 1u;
        for (;;) {
            IFRL = EV_PC;
            wait_for(EV_LR0 | EV_PC);
            if (LR0STAT & LCS_RXF) {
                b = LR0DATA;
                ack();
                DDR &= (uint8_t)~SDA;
                rx_reset();
                if (first) {
                    ptr = (uint8_t)(b & (NREG - 1u));
                    first = 0u;
                } else {
                    if (ptr != 0u && ptr != 5u && ptr != 6u)
                        regs[ptr] = b;
                    ptr = (uint8_t)((ptr + 1u) & (NREG - 1u));
                }
                continue;
            }
            p = PINR;
            if (p & SCL) { again = 1u; break; }         /* SDA changed while SCL is high: STOP or restart */
        }
    }
}
