/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Pin definitions and dual-core SRAM IPC layout for 09_usb_jtag.
 */

#ifndef JTAG_IPC_H
#define JTAG_IPC_H

#include <stdint.h>

/* uio[0..1] reserved for USB Full-Speed D+/D- (Pair 0). */
#define JTAG_TCK_PIN    2u
#define JTAG_TDI_PIN    3u
#define JTAG_TDO_PIN    4u
#define JTAG_TMS_PIN    5u
#define JTAG_TRST_PIN   6u

#define JTAG_TCK_MASK   (1u << JTAG_TCK_PIN)
#define JTAG_TDI_MASK   (1u << JTAG_TDI_PIN)
#define JTAG_TDO_MASK   (1u << JTAG_TDO_PIN)
#define JTAG_TMS_MASK   (1u << JTAG_TMS_PIN)
#define JTAG_TRST_MASK  (1u << JTAG_TRST_PIN)

void    jtag_init(void);
uint8_t jtag_process_cmd(const uint8_t *req, uint8_t req_len, uint8_t *resp);

#ifndef CHANGELING_ALPHA_LITE
#define IPC_BASE        0x0400u
#define IPC_C0_READY    (*(volatile uint8_t *)(IPC_BASE + 0x00u))
#define IPC_C1_READY    (*(volatile uint8_t *)(IPC_BASE + 0x01u))
#define IPC_STATE       (*(volatile uint8_t *)(IPC_BASE + 0x02u))
#define IPC_REQ_LEN     (*(volatile uint8_t *)(IPC_BASE + 0x03u))
#define IPC_RESP_LEN    (*(volatile uint8_t *)(IPC_BASE + 0x04u))
#define IPC_REQ_BUF     ((volatile uint8_t *)(IPC_BASE + 0x10u))
#define IPC_RESP_BUF    ((volatile uint8_t *)(IPC_BASE + 0x50u))

#define IPC_IDLE        0u
#define IPC_REQ_READY   1u
#define IPC_RESP_READY  2u
#endif

#endif /* JTAG_IPC_H */
