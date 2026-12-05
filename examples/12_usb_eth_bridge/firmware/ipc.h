/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared memory of 12_usb_eth_bridge: Core 0 (USB CDC-ECM device) and Core 1 (10BASE-T MAC).
 *
 * Data memory map (4 KB, 0x0040..0x103F, alpha only):
 *   0x0040..0x00AF : Core 0 .bss (USB driver, EP0 and bridge state)
 *   0x00B0..0x00BF : struct bridge_ipc
 *                    (both in 0x0040..0x00BF, which the reduced AVR core reaches with LDS/STS: -mabsdata)
 *   0x00C0..0x01FF : Core 0 stack (grows down from 0x01FF)
 *   0x0200..0x02FF : Core 1 stack (grows down from 0x02FF; Core 1 has no .data/.bss)
 *   0x0300..0x030B : Core 1 eth_frm (.noinit, ETH_BUF_SZ = 0, not used)
 *   0x03C0..0x09DF : TXB, USB -> Ethernet: 8 B preamble/SFD, frame (up to 1514 B), FCS, room for the
 *                    overrun of the last USB packet (the driver stores up to 68 bytes per packet)
 *   0x09E0..0x0FDF : RXB, Ethernet -> USB: received frame (up to 1514 B + FCS); EP1 IN sends it in place
 *                    (the USB driver appends each packet's CRC16 while sending, USB_FS_IN_CRC)
 */

#ifndef USB_ETH_BRIDGE_IPC_H
#define USB_ETH_BRIDGE_IPC_H

#include <stdint.h>

#define IPC_ADDR        0x00B0u
#define TXB_ADDR        0x03C0u
#define TXB_SIZE        0x0620u
#define RXB_ADDR        0x09E0u
#define RXB_SIZE        0x0600u

#define TXB             ((uint8_t *)(uint16_t)TXB_ADDR)
#define RXB             ((uint8_t *)(uint16_t)RXB_ADDR)

#define FRAME_MAX       1514u               /* Ethernet frame without FCS (MTU 1500) */

/* MAC address of the host's network interface (iMACAddress string; Core 1 forwards the frames for it). */
#ifndef BRIDGE_MAC0
#define BRIDGE_MAC0     0x02u
#define BRIDGE_MAC1     0xC0u
#define BRIDGE_MAC2     0xFFu
#define BRIDGE_MAC3     0xEEu
#define BRIDGE_MAC4     0x00u
#define BRIDGE_MAC5     0x12u
#endif

/* CDC SET_ETHERNET_PACKET_FILTER bits */
#define PF_PROMISCUOUS  0x01u
#define PF_ALL_MULTI    0x02u
#define PF_DIRECTED     0x04u
#define PF_BROADCAST    0x08u
#define PF_MULTICAST    0x10u

/* Software event SW0 (IFRH bit 4): Core 0 sets it when TXB holds a frame and when RXB becomes free; it ends
   Core 1's receive while the line is idle, so Core 1 sends the frame or starts receiving into RXB again. */
#define SW_WAKE         0

struct bridge_ipc {
    volatile uint8_t  c1_ready;             /* +0: 0xA5 once Core 1 has set up its line cells */
    volatile uint8_t  filter;               /* +1: packet filter (PF_*) set by the host */
    volatile uint8_t  tx_ready;             /* +2: 1 = TXB holds a frame of tx_len bytes (Core 0 -> 1) */
    volatile uint8_t  rx_ready;             /* +3: 1 = RXB holds a frame of rx_len bytes (Core 1 -> 0) */
    volatile uint16_t tx_len;               /* +4 */
    volatile uint16_t rx_len;               /* +6 */
    volatile uint16_t tx_frames;            /* +8: frames sent on the wire */
    volatile uint16_t rx_frames;            /* +10: frames handed to USB */
    volatile uint16_t rx_lost;              /* +12: frames on the wire not received because RXB was busy */
    volatile uint8_t  reserved[2];
};

#define IPC ((struct bridge_ipc *)(uint16_t)IPC_ADDR)

#endif /* USB_ETH_BRIDGE_IPC_H */
