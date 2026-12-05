/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * usb_ls.h -- Shared USB Low-Speed (1.5 Mbit/s) driver interface for Changeling-alpha.
 * Safe to include from both C and GNU assembler (.S).
 *
 * Configuration macros (may be passed via -D or changeling.mk):
 *   USB_CPB         Clock cycles per USB bit: 8 @ 12 MHz (default), 10 @ 15 MHz, 40 @ 60 MHz
 *   USB_ENABLE_EP1  0 = EP0 Control only (default, minimal code/RAM)
 *                   1 = EP0 Control + Interrupt EP1 IN (0x81) & EP1 OUT (0x01)
 *   USB_RET_ON_NAK  Return USB_EVT_NAK from usb_poll() on NAK (defaults to USB_ENABLE_EP1)
 */

#ifndef CHANGELING_USB_LS_H
#define CHANGELING_USB_LS_H

#include <changeling.h>

#ifndef USB_CPB
#define USB_CPB 8
#endif

#ifndef USB_ENABLE_EP1
#define USB_ENABLE_EP1 0
#endif

#ifndef USB_RET_ON_NAK
#define USB_RET_ON_NAK USB_ENABLE_EP1
#endif

#if USB_CPB == 40
#define USB_TPS   1
#define USB_T_ANS 82
#else
#define USB_TPS   0
#define USB_T_ANS (((USB_CPB) * 41 + 5) / 10)
#endif

/* USB Packet Identifiers */
#define USB_PID_OUT     0xE1
#define USB_PID_IN      0x69
#define USB_PID_SETUP   0x2D
#define USB_PID_DATA0   0xC3
#define USB_PID_DATA1   0x4B
#define USB_PID_ACK     0xD2
#define USB_PID_NAK     0x5A
#define USB_PID_STALL   0x1E

/* Events returned by usb_poll() */
#define USB_EVT_NAK          0
#define USB_EVT_EP0_SETUP    1
#define USB_EVT_EP0_OUT      2
#define USB_EVT_EP0_IN_MORE  3
#define USB_EVT_EP0_IN_DONE  4
#define USB_EVT_EP1_OUT      5
#define USB_EVT_EP1_IN_DONE  6

#ifndef __ASSEMBLER__
#include <stdint.h>

extern uint8_t usb_poll(void);

extern uint8_t usb_addr;
extern uint8_t ep0_chunks;
extern const uint8_t *ep0_ptr;
extern uint8_t usb_dlen;
extern uint8_t usb_data[12];

#if USB_ENABLE_EP1
extern uint8_t ep1_in_len;
extern const uint8_t *ep1_in_ptr;
extern uint8_t ep1_out_ok;
extern uint8_t ep1_out_pid;
#endif

void usb_ls_crc_tok_init(void);

/* Pre-arm SYNC byte, configure Pair 0 turnaround timer capture, and arm token CRC-5. */
static inline void usb_ls_init_timer(void) {
    LT0DATA = 0x80;
    TCR     = (uint8_t)(TCR_RUN | TCR_PS(USB_TPS));
    TCAP    = (uint8_t)(TCAP_SRC_REF | TCAP_PIN(0));
    usb_ls_crc_tok_init();
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_USB_LS_H */
