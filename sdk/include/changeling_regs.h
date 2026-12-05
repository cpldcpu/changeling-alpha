/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * changeling_regs.h -- Authoritative numeric register map, memory layout, and
 * bitfield definitions for Changeling-alpha (rcore8 dual-core protocol MCU).
 * Safe to include from both C and GNU assembler (.S) sources.
 */

#ifndef CHANGELING_REGS_H
#define CHANGELING_REGS_H

/* ---------------- Memory map ---------------- */
#define SRAM_BASE           0x0040
#ifdef CHANGELING_ALPHA_LITE
#define SRAM_SIZE           0x0800      /* alpha-lite: 2 KB data at 0x0040..0x083F in the unified 4 KB SRAM */
#else
#define SRAM_SIZE           0x1000      /* alpha: 4 KB shared data memory at 0x0040..0x103F */
/* Upper 2 KB of the alpha data memory. The default linker region and the stacks (CORE0_STACK_TOP,
 * CORE1_STACK_TOP) stay in the lower 2 KB, so this part is free for buffers placed by the firmware. */
#define SRAM_HI_BASE        0x0840
#define SRAM_HI_SIZE        0x0800
#endif
#define CORE0_STACK_TOP     0x083F
#define CORE1_STACK_TOP     0x043F
#define CORE1_DATA_ORIGIN   0x0440
#define CODE0_BASE          0x4000
#define CODE1_BASE          0x4800
#define CODE_MEM_BYTES      0x0800
#define CFG_BASE            0x3F00

#define CCP_SIGNATURE       0xD8

/* ---------------- Fast I/O tier (0x00..0x3F) ---------------- */
#define REG_PINR            0x00
#define REG_DDR             0x01
#define REG_PORT            0x02
#define REG_PINB            0x03
#define REG_PORTC           0x04
#define REG_LOCK            0x05
#define REG_IFRL            0x06
#define REG_IFRH            0x07
#define REG_LR0STAT         0x08
#define REG_LR0DATA         0x09
#define REG_LT0STAT         0x0A
#define REG_LT0DATA         0x0B
#define REG_MBSTAT          0x0C
#define REG_MBDATA          0x0D
#define REG_CORECTL         0x0E
#define REG_CLKSTAT         0x0F
#define REG_LR1STAT         0x10
#define REG_LR1DATA         0x11
#define REG_LT1STAT         0x12
#define REG_LT1DATA         0x13
#define REG_WAITL           0x20
#define REG_WAITH           0x21
#define REG_IERL            0x22
#define REG_IERH            0x23
#define REG_DLYL            0x24
#define REG_DLYH            0x25
#define REG_TCNTL           0x26
#define REG_TCNTH           0x27
#define REG_ICRL            0x28
#define REG_ICRH            0x29
#define REG_CRCIN           0x2A
#define REG_CRCST           0x2A
#define REG_CRC1IN          0x2B        /* alpha: second CRC unit */
#define REG_CRC1ST          0x2B
#define REG_CCP             0x3C
#define REG_SPL             0x3D
#define REG_SPH             0x3E
#define REG_SREG            0x3F

/* ---------------- Configuration page offsets (0x3F00 + off) ---------------- */
#define LC_R0               0x00
#define LC_T0               0x10
#define LC_R1               0x60
#define LC_T1               0x70
#define LC_LITE             0x60

#define REG_LC_R0           (CFG_BASE + LC_R0)
#define REG_LC_T0           (CFG_BASE + LC_T0)
#define REG_LC_R1           (CFG_BASE + LC_R1)
#define REG_LC_T1           (CFG_BASE + LC_T1)
#define REG_LC_LITE         (CFG_BASE + LC_LITE)

/* Merged Lite Cell (0x3F60..0x3F67) offsets & bitfields (alpha-lite) */
#define LL_CTRL             0x0
#define LL_PIN              0x1
#define LL_B                0x2
#define LL_A                0x3
#define LL_C                0x4
#define LL_EVM              0x5
#define LL_SPI              0x6
#define LL_LEN              0x7

#define LLC_TXEN            0x80
#define LLC_RXEN            0x40
#define LLC_CMP             0x20
#define LLC_LSBF            0x10
#define LLC_IDLE            0x08
#define LLC_PRE(n)          ((n) & 7)

#define LLP_OUTSEL(p)       (((p) & 7) << 5)
#define LLP_INV             0x10
#define LLP_INSEL(p)        (((p) & 7) << 1)

#define LLE_TXE             0x80
#define LLE_IDLE            0x40
#define LLE_RXF             0x04
#define LLE_FERR            0x02
#define LLE_OVR             0x01

#define LLS_CLKSEL(p)       (((p) & 7) << 5)
#define LLS_SPIEN           0x10
#define LLS_CPOL            0x08
#define LLS_CPHA            0x04
#define LLS_OEM_DDR         0x02

/* Clocking */
#define OFF_CLKCTL          0x20    /* CCP-protected */
#define OFF_OSCTRIM         0x21
#define OFF_CLKCDIV         0x22    /* CCP-protected */
#define OFF_CLKPDIV         0x23
#define OFF_TRINT           0x24
#define OFF_TRCNTL          0x25
#define OFF_TRCNTH          0x26
#define OFF_TRTGTL          0x27
#define OFF_TRTGTH          0x28
#define OFF_TRWIN           0x29
#define OFF_CLKOUT          0x2A
#define OFF_LPCTL           0x2B    /* CCP-protected: stop mode */
#define OFF_LFCMPL          0x2C
#define OFF_LFCMPH          0x2D
#define OFF_LPSTAT          0x2E

#define REG_CLKCTL          (CFG_BASE + OFF_CLKCTL)
#define REG_OSCTRIM         (CFG_BASE + OFF_OSCTRIM)
#define REG_CLKCDIV         (CFG_BASE + OFF_CLKCDIV)
#define REG_CLKPDIV         (CFG_BASE + OFF_CLKPDIV)
#define REG_TRINT           (CFG_BASE + OFF_TRINT)
#define REG_TRCNTL          (CFG_BASE + OFF_TRCNTL)
#define REG_TRCNTH          (CFG_BASE + OFF_TRCNTH)
#define REG_TRTGTL          (CFG_BASE + OFF_TRTGTL)
#define REG_TRTGTH          (CFG_BASE + OFF_TRTGTH)
#define REG_TRWIN           (CFG_BASE + OFF_TRWIN)
#define REG_CLKOUT          (CFG_BASE + OFF_CLKOUT)
#define REG_LPCTL           (CFG_BASE + OFF_LPCTL)
#define REG_LFCMPL          (CFG_BASE + OFF_LFCMPL)
#define REG_LFCMPH          (CFG_BASE + OFF_LFCMPH)
#define REG_LPSTAT          (CFG_BASE + OFF_LPSTAT)

/* 16-bit Timer & PWM */
#define OFF_TCR             0x30
#define OFF_TCAP            0x31
#define OFF_OCRAL           0x32
#define OFF_OCRAH           0x33
#define OFF_OCRBL           0x34
#define OFF_OCRBH           0x35
#define OFF_PWMC            0x38
#define OFF_PWMTOP          0x39
#define OFF_PWM0            0x3A
#define OFF_PWM1            0x3B
#define OFF_PWM2            0x3C

#define REG_TCR             (CFG_BASE + OFF_TCR)
#define REG_TCAP            (CFG_BASE + OFF_TCAP)
#define REG_PWMC            (CFG_BASE + OFF_PWMC)
#define REG_PWMTOP          (CFG_BASE + OFF_PWMTOP)
#define REG_PWM0            (CFG_BASE + OFF_PWM0)
#define REG_PWM1            (CFG_BASE + OFF_PWM1)
#define REG_PWM2            (CFG_BASE + OFF_PWM2)

/* CRC unit */
#define OFF_CRCCTL          0x40
#define OFF_CRCLEN          0x41
#define OFF_CRCPOLY0        0x42
#define REG_CRCCTL          (CFG_BASE + OFF_CRCCTL)
#define REG_CRCLEN          (CFG_BASE + OFF_CRCLEN)
#define REG_CRCPOLY0        (CFG_BASE + 0x42)
#define REG_CRCPOLY1        (CFG_BASE + 0x43)
#define REG_CRCVAL0         (CFG_BASE + 0x46)
#define REG_CRCVAL1         (CFG_BASE + 0x47)
#define REG_CRCVAL2         (CFG_BASE + 0x48)
#define REG_CRCVAL3         (CFG_BASE + 0x49)
#define REG_CRCREF0         (CFG_BASE + 0x4A)
#define REG_CRCREF1         (CFG_BASE + 0x4B)

/* Second CRC unit (alpha only): same layout as the first, configuration block at 0x3F80 */
#define OFF_CRC1CTL         0x80
#define OFF_CRC1LEN         0x81
#define REG_CRC1CTL         (CFG_BASE + 0x80)
#define REG_CRC1LEN         (CFG_BASE + 0x81)
#define REG_CRC1POLY0       (CFG_BASE + 0x82)
#define REG_CRC1POLY1       (CFG_BASE + 0x83)
#define REG_CRC1VAL0        (CFG_BASE + 0x86)
#define REG_CRC1VAL1        (CFG_BASE + 0x87)
#define REG_CRC1VAL2        (CFG_BASE + 0x88)
#define REG_CRC1VAL3        (CFG_BASE + 0x89)
#define REG_CRC1REF0        (CFG_BASE + 0x8A)
#define REG_CRC1REF1        (CFG_BASE + 0x8B)

/* System & program memory protection */
#define REG_ARB             (CFG_BASE + 0x50)   /* CCP-protected */
#define REG_LCOWN           (CFG_BASE + 0x51)   /* CCP-protected */
#define REG_DBGSEL          (CFG_BASE + 0x52)
#define REG_ODE             (CFG_BASE + 0x53)
#define REG_PCMSK           (CFG_BASE + 0x54)
#define REG_PMCR            (CFG_BASE + 0x58)   /* CCP-protected */
#define REG_PMLIM           (CFG_BASE + 0x59)   /* CCP-protected */
#define REG_HOSTCTL         (CFG_BASE + 0x5A)   /* CCP-protected */

/* ---------------- Event flags & interrupt vectors ---------------- */
#define EV_PC               0x0001
#define EV_CAPT             0x0002
#define EV_OCA              0x0004
#define EV_OCB              0x0008
#define EV_OVF              0x0010
#define EV_MBX              0x0020
#define EV_TRIM             0x0040
#define EV_DLY              0x0080
#define EV_LR0              0x0100
#define EV_LT0              0x0200
#define EV_LR1              0x0400
#define EV_LT1              0x0800
#define EV_SW0              0x1000
#define EV_SW1              0x2000
#define EV_SW2              0x4000
#define EV_SW3              0x8000

#define IFRL_DLY            7
#define IFRH_LR0            0
#define IFRH_LT0            1
#define IFRH_LR1            2
#define IFRH_LT1            3
#define IFRH_SW0            4
#define IFRH_SW1            5
#define IFRH_SW2            6
#define IFRH_SW3            7

/* ---------------- Status & pin bitfields ---------------- */
#define LCS_RXF             0x80
#define LCS_TXE             0x40
#define LCS_FERR            0x40
#define LCS_BUSY            0x20
#define LCS_EOP             0x20
#define LCS_ARB             0x10
#define LCS_IDLE            0x10
#define LCS_MATCH           0x08
#define LCS_OVR             0x04
#define LCS_STUFF           0x02
#define LCS_BOTHL           0x01
#define LCS_RXF_BIT         7
#define LCS_TXE_BIT         6
#define LCS_EOP_BIT         5
#define LCS_BUSY_BIT        5
#define LCS_ARB_BIT         4

#define MBS_RXF             0x80
#define MBS_TXE             0x40

#define CORE_EN(n)          (0x01 << (n))
#define CORE_WAIT(n)        (0x10 << (n))
#define CORE_ID             0x80

#define LOCK_OTHER(n)       (0x10 << (n))

#define CKS_SRC             0x01
#define CKS_OSCRUN          0x02
#define CKS_EXTP            0x04
#define CKS_TRIMD           0x08
#define CKS_MDONE           0x10
#define CKS_MVALID          0x20
#define CKS_STRAP           0x80

#define PINB_HSCK           0x01
#define PINB_HCS            0x02
#define PINB_HMOSI          0x04
#define PINB_STRAP          0x08
#define PINB_REF            0x10
#define PORTC_CKO           0x02
#define PORTC_DBG           0x04

/* ---------------- Line Cell offsets & bitfields ---------------- */
#define LC_CTRL             0x0
#define LC_PIN              0x1
#define LC_OUT              0x2
#define LC_CLK              0x3
#define LC_TIM              0x4
#define LC_A_REG            0x5
#define LC_B_REG            0x6
#define LC_C_REG            0x7
#define LC_EC               0x7
#define LC_DEC              0x8
#define LC_ENC              0x9
#define LC_SH               0xA
#define LC_MATCH            0xB
#define LC_RUN              0xC
#define LC_EVM              0xD
#define LC_CS               0xE
#define LC_X                0xF
#define LC_NREG             15

#define LCX_PAR_ODD         0x01
#define LCX_PAR_EVEN        0x02
#define LCX_PAR_BIT9        0x03
#define LCX_ESTR            0x04
#define LCX_BCD             0x04
#define LCX_BEV             0x08
#define LCX_NOSTUFF         0x08
#define LCX_STP             0x10
#define LCX_STA             0x20
#define LCX_ECF             0x40
#define LCX_X9              0x80

#define LCC_EN              0x80
#define LCC_RXEN            0x40
#define LCC_TXEN            0x20
#define LCC_UNIT            0x10
#define LCC_HDX             0x08
#define LCC_PRE(n)          ((n) & 7)

#define LCP_INSEL(p)        (((p) & 7) << 5)
#define LCP_INV             0x10
#define LCP_FILT_OFF        0x00
#define LCP_FILT_2          0x04
#define LCP_FILT_3          0x08
#define LCP_MSEL(p)         (((p) & 7) << 5)
#define LCP_MON             0x10
#define LCP_ABRT            0x08
#define LCP_OEM_DDR         0x00
#define LCP_OEM_ON          0x01
#define LCP_OEM_BUSY        0x02

#define LCO_OUTSEL(p)       (((p) & 7) << 5)
#define LCO_OUTEN           0x10
#define LCO_NSEL(p)         (((p) & 7) << 1)
#define LCO_NEN             0x01

#define LCK_CSEL(p)         (((p) & 7) << 5)
#define LCK_CEN             0x10
#define LCK_NFN             0x08
#define LCK_CPOL            0x04
#define LCK_CPHA            0x02
#define LCK_BLEN            0x01

#define LCT_EDGE_NONE       0x00
#define LCT_EDGE_RISE       0x40
#define LCT_EDGE_FALL       0x80
#define LCT_EDGE_BOTH       0xC0
#define LCT_ACC_WAIT        0x20
#define LCT_STOP_RUN        0x00
#define LCT_STOP_SAMPLE     0x08
#define LCT_STOP_FRAME      0x10
#define LCT_TWOPH           0x04
#define LCT_TRIG_TIMER      0x00
#define LCT_TRIG_EDGE       0x01
#define LCT_TRIG_PAIR       0x02

#define LCH_LEN(bits)       ((((bits) - 1) & 7) << 5)
#define LCH_LSBF            0x10
#define LCH_SRC             0x08
#define LCH_CMP             0x04
#define LCH_CSKIP           0x04
#define LCH_MEN             0x02
#define LCH_SS              0x01

#define LCR_LIM(n)          (((n) & 7) << 5)
#define LCR_RMODE           0x10
#define LCR_LOW2            0x08
#define LCR_IDLE            0x04
#define LCR_EOP             0x02
#define LCR_EOPJ            0x01
#define LCR_REF_NONE        0x00
#define LCR_REF_EDGE        0x01
#define LCR_REF_BOTHL       0x02
#define LCR_REF_BOTHL_IDLE  0x03

#define LCX_SSEL(p)         (((p) & 7) << 5)
#define LCX_SSEN            0x10
#define LCX_SSPOL           0x08

#define LUT_DEC_LEVEL       0xF0
#define LUT_DEC_INVERT      0x0F
#define LUT_DEC_NRZI        0xC3
#define LUT_ENC_NRZ         0xF0
#define LUT_ENC_NRZI        0xA5
#define LUT_ENC_MANCH       0xC3

/* ---------------- Clocking control bits ---------------- */
#define CKC_SRC             0x01
#define CKC_OSCEN           0x02
#define CKC_LOOP            0x04
#define CKC_TRIMD           0x08
#define CKC_REF_HOST        0x00
#define CKC_REF_PIN         0x10
#define CKC_REF_CELL        0x20
#define CKC_REF_SLOW        0x30
#define CKC_REFCELL(n)      (((n) & 1) << 6)
#define CKC_RELAXEN         0x80
#define TRI_MEAS            0x80
#define TRINT_MEAS          0x80
#define CKO_EN              0x80
#define CLKOUT_EN           0x80

/* Stop mode: LPCTL (protected), LPSTAT */
#define LPC_STOP            0x80    /* stop the system clock while all cores wait; cleared by a timer or pin wake */
#define LPC_LFRUN           0x40    /* low-frequency timer on the relaxation oscillator runs */
#define LPC_WKOW            0x20    /* uio[7] low wakes (one-wire host link) */
#define LPC_WKHOST          0x10    /* host link CS_N low wakes (reset value 1) */
#define LPC_PS(n)           ((n) & 7)   /* timer prescaler 2^n */
#define LPS_LF              0x01    /* wake flag of the timer, write 1 to clear */
#define DBGSEL_EN           0x80

/* ---------------- Timer, PWM, CRC, System ---------------- */
#define TCR_RUN             0x80
#define TCR_CTC             0x40
#define TCR_PS(n)           ((n) & 7)
#define TCAP_FALL           0x80
#define TCAP_SRC_PIN        0x00
#define TCAP_SRC_EDGE       0x20
#define TCAP_SRC_REF        0x40
#define TCAP_SRC_OFF        0x60
#define TCAP_PIN(p)         ((p) & 7)

#define PWMC_EN(n)          (1 << (n))
#define PWMC_PS(n)          (((n) & 7) << 4)

#define CRC_EN              0x80
#define CRC_RIGHT           0x40
#define CRC_SRC_SW          0x00
#define CRC_SRC_R0          0x08
#define CRC_SRC_T0          0x10
#define CRC_SRC_R1          0x18
#define CRC_SRC_T1          0x20
#define CRCLEN_ETH32        0x10        /* fixed IEEE 802.3 CRC-32 (any CRCLEN of 16..31) */
#define CRCST_EQF           0x80
#define CRCST_EQ            0x40
#define CRCST_BUSY          0x20
#define CRC_BUSY            0x02
#define CRC_RESIDUAL_ETH    0xDEBB20E3UL
#define CRC_RESIDUAL_USB16  0xB001
#define CRC_RESIDUAL_USB5   0x06

#define ARB_ALTERNATE       0
#define ARB_CORE0           1
#define ARB_CORE1           2
#define LCOWN_PAIR(pair, c) (((c) & 1) << (pair))
#define DBG_EN              0x80

#define PMCR_PWE            0x01
#define PMCR_XWE            0x02
#define PMCR_LOCK           0x80

#define HOSTCTL_OWDIS       0x01
#define HOSTCTL_SPIDIS      0x02

/* ---------------- Assembly-friendly short register names ---------------- */
#ifdef __ASSEMBLER__
#define PINR        REG_PINR
#define DDR         REG_DDR
#define PORT        REG_PORT
#define PINB        REG_PINB
#define PORTC       REG_PORTC
#define LOCK        REG_LOCK
#define IFRL        REG_IFRL
#define IFRH        REG_IFRH
#define LR0STAT     REG_LR0STAT
#define LR0DATA     REG_LR0DATA
#define LT0STAT     REG_LT0STAT
#define LT0DATA     REG_LT0DATA
#define MBSTAT      REG_MBSTAT
#define MBDATA      REG_MBDATA
#define CORECTL     REG_CORECTL
#define CLKSTAT     REG_CLKSTAT
#define LR1STAT     REG_LR1STAT
#define LR1DATA     REG_LR1DATA
#define LT1STAT     REG_LT1STAT
#define LT1DATA     REG_LT1DATA
#define WAITL       REG_WAITL
#define WAITH       REG_WAITH
#define IERL        REG_IERL
#define IERH        REG_IERH
#define DLYL        REG_DLYL
#define DLYH        REG_DLYH
#define TCNTL       REG_TCNTL
#define TCNTH       REG_TCNTH
#define ICRL        REG_ICRL
#define ICRH        REG_ICRH
#define CRCIN       REG_CRCIN
#define CRCST       REG_CRCST
#define CCP         REG_CCP
#define SPL         REG_SPL
#define SPH         REG_SPH
#define SREG        REG_SREG
#endif

#endif /* CHANGELING_REGS_H */
