/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Pin definitions and shared-SRAM IPC for 08_usb_swd (CMSIS-DAP v2).
 *
 * Pinout on uio[4:0]:
 *   uio[0] : USB D+     (Pair 0)
 *   uio[1] : USB D-     (Pair 0)
 *   uio[2] : SWCLK      (LC_LITE SPI on alpha-lite; LC_T1 NSEL on alpha)
 *   uio[3] : SWDIO      (LC_LITE SPI OEM_DDR on alpha-lite; LC_T1/LC_R1 on alpha)
 *   uio[4] : nRESET     (active-low open-drain via DDR[4] / PORT[4]=0)
 *
 * Dual-core (ARCH=alpha) shared SRAM map (0x0040..0x083F):
 *   0x0040..0x01FF : Core 0 .bss (usb_fs.S + ep0/ep1 TX buffers)
 *   0x0300..0x03FF : Core 1 stack (grows down from 0x03FF; 256 B)
 *   0x0400..0x048F : Shared IPC block (Core 0 <-> Core 1)
 *   0x04B0..0x052F : Core 1 .bss (SWD configuration state)
 *   0x0640..0x083F : Core 0 stack (grows down from 0x083F; 512 B)
 */

#ifndef USB_SWD_IPC_H
#define USB_SWD_IPC_H

#include <stdint.h>

#define SWD_CLK_PIN     2u
#define SWD_DIO_PIN     3u
#define SWD_RST_PIN     4u

#define SWD_CLK_MASK    (1u << SWD_CLK_PIN)
#define SWD_DIO_MASK    (1u << SWD_DIO_PIN)
#define SWD_RST_MASK    (1u << SWD_RST_PIN)

/* Dual-core IPC mailbox in shared 2 KB SRAM */
#define IPC_ADDR        0x0400u
#define IPC_C0_READY    (*(volatile uint8_t *)(uint16_t)(IPC_ADDR + 0u))   /* 0xA5 once USB GPIO init done */
#define IPC_C1_READY    (*(volatile uint8_t *)(uint16_t)(IPC_ADDR + 1u))   /* 0xA5 once SWD engine ready */
#define IPC_STATE       (*(volatile uint8_t *)(uint16_t)(IPC_ADDR + 2u))   /* 0=idle, 1=req, 2=resp */
#define IPC_REQ_LEN     (*(volatile uint8_t *)(uint16_t)(IPC_ADDR + 3u))
#define IPC_RESP_LEN    (*(volatile uint8_t *)(uint16_t)(IPC_ADDR + 4u))
#define IPC_REQ_BUF     ((volatile uint8_t *)(uint16_t)(IPC_ADDR + 16u))   /* 64 B: 0x0410..0x044F */
#define IPC_RESP_BUF    ((volatile uint8_t *)(uint16_t)(IPC_ADDR + 80u))   /* 64 B: 0x0450..0x048F */

#define IPC_IDLE        0u
#define IPC_REQ_READY   1u
#define IPC_RESP_READY  2u

/* Single-core API (ARCH=alpha-lite) */
void swd_init(void);
uint8_t swd_process_cmd(const uint8_t *req, uint8_t req_len, uint8_t *resp);

#endif /* USB_SWD_IPC_H */
