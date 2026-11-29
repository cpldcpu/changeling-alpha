/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * usb_fs.h -- Shared USB Full-Speed (12.000 Mbit/s) device driver interface for
 * Changeling-alpha at 60.000 MHz peripheral clock (Line Cell Pair 0 + hardware CRC).
 * Safe to include from both C and GNU assembler (.S).
 *
 * Configuration macros (may be passed via -D or changeling.mk):
 *   USB_FS_DP_PIN    D+ uio pin index (default 0)
 *   USB_FS_DM_PIN    D- uio pin index (default 1)
 *   USB_RET_ON_NAK   1 = return USB_EVT_NAK from usb_fs_poll() on NAK (default 0)
 */

#ifndef CHANGELING_USB_FS_H
#define CHANGELING_USB_FS_H

#include <changeling.h>

#ifndef USB_FS_DP_PIN
#define USB_FS_DP_PIN   0
#endif

#ifndef USB_FS_DM_PIN
#define USB_FS_DM_PIN   1
#endif

#ifndef USB_RET_ON_NAK
#define USB_RET_ON_NAK  0
#endif

/* Sentinel written to ep0_in_len to return USB_PID_STALL on the next EP0 IN */
#define USB_EP0_STALL   0xFF

/* USB Packet Identifiers */
#define USB_PID_OUT     0xE1
#define USB_PID_IN      0x69
#define USB_PID_SOF     0xA5
#define USB_PID_SETUP   0x2D
#define USB_PID_DATA0   0xC3
#define USB_PID_DATA1   0x4B
#define USB_PID_ACK     0xD2
#define USB_PID_NAK     0x5A
#define USB_PID_STALL   0x1E

/* Events returned by usb_fs_poll() */
#define USB_EVT_NAK         0
#define USB_EVT_EP0_SETUP   1
#define USB_EVT_EP0_OUT     2
#define USB_EVT_EP0_IN_DONE 3
#define USB_EVT_EP1_OUT     4
#define USB_EVT_EP1_IN_DONE 5

#ifndef __ASSEMBLER__
#include <stdint.h>

extern uint8_t usb_addr;
extern uint8_t ep0_in_len;
extern const uint8_t *ep0_in_ptr;
extern uint8_t ep1_in_len;
extern const uint8_t *ep1_in_ptr;
extern uint8_t ep1_out_ok;
extern uint8_t ep1_out_crc;
extern uint8_t usb_dlen;
extern uint8_t usb_data[68];

uint8_t usb_fs_poll(void);
void usb_fs_copy_crc16(uint8_t *dst, const uint8_t *src, uint8_t len);

/* Build complete wire packet [PID, payload[0..len-1], crc16_lo, crc16_hi] and return len + 3. */
static inline uint8_t usb_fs_frame_pkt(uint8_t *dst, uint8_t pid, const uint8_t *src, uint8_t len) {
    dst[0] = pid;
    usb_fs_copy_crc16(dst + 1, src, len);
    return (uint8_t)(len + 3u);
}

/* Configure Line Cell Pair 0 + GPIO active-J drive for 12 Mbit/s USB Full-Speed. */
static inline void usb_fs_hw_init(void) {
    static const uint8_t cfg_r0[LC_NREG] = LC_USB_FS_RX(USB_FS_DP_PIN, USB_FS_DM_PIN);
    static const uint8_t cfg_t0[LC_NREG] = LC_USB_FS_TX(USB_FS_DP_PIN, USB_FS_DM_PIN);
    PORT    = (uint8_t)(1u << USB_FS_DP_PIN);  /* Active J (D+=1, D-=0) when LC_T0.EN=0 */
    DDR     = (uint8_t)((1u << USB_FS_DP_PIN) | (1u << USB_FS_DM_PIN));
    lc_setup(LC_R0, cfg_r0);
    lc_setup(LC_T0, cfg_t0);
    LT0DATA = 0x80u;
}

#endif /* !__ASSEMBLER__ */
#endif /* CHANGELING_USB_FS_H */
