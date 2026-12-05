/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * changeling.h -- Standardized Changeling-alpha hardware abstraction header.
 *
 * Usage:
 *   - C files: `#include <changeling.h>` gets typed MMIO accessors, CCP-safe
 *     helpers (`prot_write`, `clk_set_div`, `lc_set_owner`, ...), Line Cell
 *     presets, timer/delay/CRC/lock primitives.
 *   - Assembly files (.S): `#include <changeling.h>` gets numeric register
 *     addresses and bitfields directly without duplicating constants.
 *
 * CCP-protected registers (`CLKCTL`, `CLKCDIV`, `ARB`, `LCOWN`, `PMCR`,
 * `PMLIM`, `HOSTCTL`) are intentionally NOT exposed as plain assignable lvalues by
 * default so accidental unprotected writes fail at compile time.
 */

#ifndef CHANGELING_H
#define CHANGELING_H

#include "changeling_regs.h"

#ifndef __ASSEMBLER__
#include <stdint.h>
#include "changeling_string.h"

#define _IO8(a)     (*(volatile uint8_t  *)(uint16_t)(a))
#define _IO16(a)    (*(volatile uint16_t *)(uint16_t)(a))
#define _CF8(o)     (*(volatile uint8_t  *)(uint16_t)(CFG_BASE + (o)))
#define _CF16(o)    (*(volatile uint16_t *)(uint16_t)(CFG_BASE + (o)))

/* ---------------- Fast I/O registers ---------------- */
#define PINR        _IO8(REG_PINR)
#define DDR         _IO8(REG_DDR)
#define PORT        _IO8(REG_PORT)
#define PINB        _IO8(REG_PINB)
#define PORTC       _IO8(REG_PORTC)
#define LOCK        _IO8(REG_LOCK)
#define IFRL        _IO8(REG_IFRL)
#define IFRH        _IO8(REG_IFRH)
#define IFR         _IO16(REG_IFRL)
#define LR0STAT     _IO8(REG_LR0STAT)
#define LR0DATA     _IO8(REG_LR0DATA)
#define LT0STAT     _IO8(REG_LT0STAT)
#define LT0DATA     _IO8(REG_LT0DATA)
#define MBSTAT      _IO8(REG_MBSTAT)
#define MBDATA      _IO8(REG_MBDATA)
#define CORECTL     _IO8(REG_CORECTL)
#define CLKSTAT     _IO8(REG_CLKSTAT)
#define LR1STAT     _IO8(REG_LR1STAT)
#define LR1DATA     _IO8(REG_LR1DATA)
#define LT1STAT     _IO8(REG_LT1STAT)
#define LT1DATA     _IO8(REG_LT1DATA)
#define WAITL       _IO8(REG_WAITL)
#define WAITH       _IO8(REG_WAITH)
#define IERL        _IO8(REG_IERL)
#define IERH        _IO8(REG_IERH)
#define IER         _IO16(REG_IERL)
#define DLYL        _IO8(REG_DLYL)
#define DLYH        _IO8(REG_DLYH)
#define TCNTL       _IO8(REG_TCNTL)
#define TCNTH       _IO8(REG_TCNTH)
#define TCNT        _IO16(REG_TCNTL)
#define ICRL        _IO8(REG_ICRL)
#define ICRH        _IO8(REG_ICRH)
#define ICR         _IO16(REG_ICRL)
#define CRCIN       _IO8(REG_CRCIN)
#define CRCST       _IO8(REG_CRCST)
#define CCP         _IO8(REG_CCP)
#define SPL         _IO8(REG_SPL)
#define SPH         _IO8(REG_SPH)
#define SREG        _IO8(REG_SREG)

/* ---------------- Unprotected configuration-page registers ---------------- */
#define OSCTRIM     _CF8(OFF_OSCTRIM)
#define CLKPDIV     _CF8(OFF_CLKPDIV)
#define TRINT       _CF8(OFF_TRINT)
#define TRCNTL      _CF8(OFF_TRCNTL)
#define TRCNTH      _CF8(OFF_TRCNTH)
#define TRCNT       _CF16(OFF_TRCNTL)
#define TRTGTL      _CF8(OFF_TRTGTL)
#define TRTGTH      _CF8(OFF_TRTGTH)
#define TRTGT       _CF16(OFF_TRTGTL)
#define TRWIN       _CF8(OFF_TRWIN)
#define CLKOUT      _CF8(OFF_CLKOUT)

#define TCR         _CF8(OFF_TCR)
#define TCAP        _CF8(OFF_TCAP)
#define OCRA        _CF16(OFF_OCRAL)
#define OCRB        _CF16(OFF_OCRBL)

#define PWMC        _CF8(OFF_PWMC)
#define PWMTOP      _CF8(OFF_PWMTOP)
#define PWM0        _CF8(OFF_PWM0)
#define PWM1        _CF8(OFF_PWM1)
#define PWM2        _CF8(OFF_PWM2)

#define CRCCTL      _CF8(OFF_CRCCTL)
#define CRCLEN      _CF8(OFF_CRCLEN)
#define CRCPOLY0    _CF8(0x42)
#define CRCPOLY1    _CF8(0x43)
#define CRCPOLY2    _CF8(0x44)
#define CRCPOLY3    _CF8(0x45)
#define CRCVAL0     _CF8(0x46)
#define CRCVAL1     _CF8(0x47)
#define CRCVAL2     _CF8(0x48)
#define CRCVAL3     _CF8(0x49)
#define CRCREF0     _CF8(0x4A)
#define CRCREF1     _CF8(0x4B)
#define CRCREF2     _CF8(0x4C)
#define CRCREF3     _CF8(0x4D)
/* second CRC unit (alpha) */
#define CRC1IN      _IO8(REG_CRC1IN)
#define CRC1ST      _IO8(REG_CRC1ST)
#define CRC1CTL     _CF8(0x80)
#define CRC1LEN     _CF8(0x81)
#define CRC1POLY0   _CF8(0x82)
#define CRC1POLY1   _CF8(0x83)
#define CRC1VAL0    _CF8(0x86)
#define CRC1VAL1    _CF8(0x87)
#define CRC1VAL2    _CF8(0x88)
#define CRC1VAL3    _CF8(0x89)
#define CRC1REF0    _CF8(0x8A)
#define CRC1REF1    _CF8(0x8B)

#define DBGSEL      _CF8(0x52)
#define ODE         _CF8(0x53)
#define PCMSK       _CF8(0x54)

/* Legacy lvalue accessors enabled only when requested by rpe.h compatibility shim */
#ifdef CHANGELING_LEGACY_PROT_LVALUES
#define CLKCTL      _CF8(OFF_CLKCTL)
#define CLKCDIV     _CF8(OFF_CLKCDIV)
#define ARB         _CF8(0x50)
#define LCOWN       _CF8(0x51)
#define PMCR        _CF8(0x58)
#define PMLIM       _CF8(0x59)
#define HOSTCTL     _CF8(0x5A)
#define CCP_UNLOCK() (CCP = CCP_SIGNATURE)
#define PROT_WRITE(reg, val) do { \
    uint8_t v_ = (val); \
    volatile uint8_t *p_ = &(reg); \
    uint8_t s_ = CCP_SIGNATURE; \
    __asm__ __volatile__("out 0x3C, %2\n\tst %a1, %0" : : "r"(v_), "e"(p_), "d"(s_)); \
} while (0)
#endif

/* Safe CCP-protected write taking numeric 16-bit address (e.g. REG_CLKCTL, REG_LCOWN). */
static inline void prot_write(uint16_t addr, uint8_t val) {
    uint8_t sig = CCP_SIGNATURE;
    volatile uint8_t *ptr = (volatile uint8_t *)addr;
    __asm__ __volatile__(
        "out %2, %3\n\t"
        "st  %a1, %0"
        :
        : "r"(val), "e"(ptr), "I"(REG_CCP), "d"(sig)
    );
}

static inline void wait_for(uint16_t mask) {
    WAITH = (uint8_t)(mask >> 8);
    WAITL = (uint8_t)mask;
}

static inline uint16_t timer_count(void) {
    uint8_t l = TCNTL;
    return (uint16_t)l | ((uint16_t)TCNTH << 8);
}

static inline uint16_t timer_capture(void) {
    uint8_t l = ICRL;
    return (uint16_t)l | ((uint16_t)ICRH << 8);
}

static inline void timer_set(uint16_t v) {
    TCNTH = (uint8_t)(v >> 8);
    TCNTL = (uint8_t)v;
}

static inline uint16_t time_now(void) {
    uint8_t l = DLYL;
    return (uint16_t)l | ((uint16_t)DLYH << 8);
}

static inline void delay_until(uint16_t t) {
    DLYH = (uint8_t)(t >> 8);
    DLYL = (uint8_t)t;
}

static inline void delay_after(uint16_t units) {
    delay_until(time_now() + units);
}

/* CRC units: len = width minus one (0..15) for a 16-bit CRC with polynomial poly, or 31 (any of 16..31) for the
 * fixed Ethernet CRC-32 (poly is then not used). crc_* use the first unit, crc1_* the second unit of alpha. */
static inline void crc_setup(uint8_t ctl, uint8_t len, uint32_t poly, uint32_t init) {
    CRCCTL = 0;
    CRCLEN = len;
    CRCPOLY0 = (uint8_t)poly;
    CRCPOLY1 = (uint8_t)(poly >> 8);
    CRCVAL0 = (uint8_t)init;
    CRCVAL1 = (uint8_t)(init >> 8);
    CRCVAL2 = (uint8_t)(init >> 16);
    CRCVAL3 = (uint8_t)(init >> 24);
    CRCCTL = ctl | CRC_EN;
}

static inline void crc_wait(void) {
    while (CRCCTL & CRC_BUSY) {}
}

static inline uint32_t crc_value(void) {
    return (uint32_t)CRCVAL0 | ((uint32_t)CRCVAL1 << 8) |
           ((uint32_t)CRCVAL2 << 16) | ((uint32_t)CRCVAL3 << 24);
}

static inline void crc1_setup(uint8_t ctl, uint8_t len, uint32_t poly, uint32_t init) {
    CRC1CTL = 0;
    CRC1LEN = len;
    CRC1POLY0 = (uint8_t)poly;
    CRC1POLY1 = (uint8_t)(poly >> 8);
    CRC1VAL0 = (uint8_t)init;
    CRC1VAL1 = (uint8_t)(init >> 8);
    CRC1VAL2 = (uint8_t)(init >> 16);
    CRC1VAL3 = (uint8_t)(init >> 24);
    CRC1CTL = ctl | CRC_EN;
}

static inline void crc1_wait(void) {
    while (CRC1CTL & CRC_BUSY) {}
}

static inline uint32_t crc1_value(void) {
    return (uint32_t)CRC1VAL0 | ((uint32_t)CRC1VAL1 << 8) |
           ((uint32_t)CRC1VAL2 << 16) | ((uint32_t)CRC1VAL3 << 24);
}

#define ISR_(n) void __vector_##n(void) __attribute__((signal, used)); void __vector_##n(void)
#define ISR(n)  ISR_(n)
#define VEC_PC   1
#define VEC_CAPT 2
#define VEC_OCA  3
#define VEC_OCB  4
#define VEC_OVF  5
#define VEC_MBX  6
#define VEC_TRIM 7
#define VEC_DLY  8
#define VEC_LR0  9
#define VEC_LT0  10
#define VEC_LR1  11
#define VEC_LT1  12
#define VEC_SW0  13
#define VEC_SW1  14
#define VEC_SW2  15
#define VEC_SW3  16

#define lock_try(n)     (LOCK |= (uint8_t)(1u << (n)), (LOCK & (uint8_t)(1u << (n))))
#define lock_take(n)    do { } while (!lock_try(n))
#define lock_release(n) (LOCK &= (uint8_t)~(1u << (n)))
#define sei()           __asm__ __volatile__("sei")
#define cli()           __asm__ __volatile__("cli")
#define sleep()         __asm__ __volatile__("sleep")

#include "changeling_lc.h"
#include "changeling_clk.h"
#include "changeling_dual.h"
#include "changeling_mbx.h"

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_H */
