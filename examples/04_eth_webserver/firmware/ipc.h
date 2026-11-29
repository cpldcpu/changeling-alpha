/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * ipc.h -- Shared-SRAM IPC between Core 0 (10BASE-T + ARP/ICMP/TCP:80)
 * and Core 1 (HTTP server + I2C sensor + PWM + GPIO).
 *
 * Shared 2 KiB SRAM map (0x0040..0x083F):
 *   0x0040..0x034B : eth_frm[780] (.noinit on Core 0; 8 pre + 768 body + 4 FCS)
 *   0x034C..0x03FF : Core 1 stack (grows down from 0x03FF; 180 B headroom)
 *   0x0400..0x041F : struct web_ipc (20 B)
 *   0x0420..0x043F : Core 1 .bss (1 B i2c_err)
 *   0x0440..0x083F : Core 0 stack (grows down from 0x083F)
 */

#ifndef ETH_WEBSERVER_IPC_H
#define ETH_WEBSERVER_IPC_H

#include <stdint.h>

#define ETH_FRM_ADDR    0x0040u
#define ETH_BUF_ADDR    (ETH_FRM_ADDR + 8u)
#define ETH_BUF         ((uint8_t *)(uint16_t)ETH_BUF_ADDR)

#define IPC_ADDR        0x0400u

#ifndef ETH_MAC0
#define ETH_MAC0        0x02u
#define ETH_MAC1        0xC0u
#define ETH_MAC2        0xFFu
#define ETH_MAC3        0xEEu
#define ETH_MAC4        0x00u
#define ETH_MAC5        0x04u
#endif

#ifndef ETH_IP0
#define ETH_IP0         192u
#define ETH_IP1         168u
#define ETH_IP2         4u
#define ETH_IP3         2u
#endif

#ifndef HTTP_PORT
#define HTTP_PORT       80u
#endif

#ifndef LM75_ADDR
#define LM75_ADDR       0x48u               /* 7-bit I2C temperature sensor address */
#endif

#define IPC_C1_READY    (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 0u))   /* +0:  0xA5 once Core 1 is ready */
#define IPC_REQ_READY   (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 1u))   /* +1:  1 = Core 0 handed HTTP req */
#define IPC_REQ_OFF     (*(volatile uint16_t *)(uint16_t)(IPC_ADDR + 2u))   /* +2:  Offset from ETH_BUF */
#define IPC_REQ_LEN     (*(volatile uint16_t *)(uint16_t)(IPC_ADDR + 4u))   /* +4:  Incoming HTTP payload len */
#define IPC_RESP_LEN    (*(volatile uint16_t *)(uint16_t)(IPC_ADDR + 6u))   /* +6:  HTTP response len at +54 */
#define IPC_HTTP_REQS   (*(volatile uint16_t *)(uint16_t)(IPC_ADDR + 8u))   /* +8:  Completed HTTP req counter */
#define IPC_PWM0        (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 10u))  /* +10: PWM0 duty (0..255) */
#define IPC_PWM1        (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 11u))  /* +11: PWM1 duty (0..255) */
#define IPC_PWM2        (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 12u))  /* +12: PWM2 duty (0..255) */
#define IPC_PWM         ((volatile uint8_t   *)(uint16_t)(IPC_ADDR + 10u))  /* +10..+12: indexed PWM array */
#define IPC_GPIO_OUT    (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 13u))  /* +13: uio[3:2] bits [1:0] */
#define IPC_I2C_OK      (*(volatile uint8_t  *)(uint16_t)(IPC_ADDR + 14u))  /* +14: 1 if LM75 ACKed last read */
#define IPC_I2C_RAW     (*(volatile uint16_t *)(uint16_t)(IPC_ADDR + 16u))  /* +16: LM75 reg 0 raw word */
#define IPC_T_IDLE      (*(volatile uint16_t *)(uint16_t)(IPC_ADDR + 18u))  /* +18: Core 0 RX end timestamp */
#define IPC_SIZE        20u

#endif /* ETH_WEBSERVER_IPC_H */
