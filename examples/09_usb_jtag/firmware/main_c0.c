/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- USB 2.0 Full-Speed (12 Mbit/s) DirtyJTAG v2 Probe (Core 0 / alpha-lite).
 *
 * Uses Line Cell Pair 0 + hardware CRC5/CRC16 on uio[0..1] (D+/D-).
 * Note: DirtyJTAG commands without a response (CMD_FREQ, CMD_SETSIG, CMD_CLK without
 * READOUT, CMD_XFER with NO_READ) return rlen == 0, which immediately re-arms EP1 OUT.
 */

#include <changeling.h>
#include <usb_fs.h>
#include "ipc.h"

#ifndef CORE_CDIV
#define CORE_CDIV 1
#endif

static const uint8_t dev_desc[18] = {
    18, 0x01, 0x00, 0x02,       /* bLength=18, DEVICE, bcdUSB=2.00 */
    0xFF, 0x00, 0x00, 64,       /* Vendor-specific class, bMaxPacketSize0=64 */
    0x09, 0x12, 0x09, 0xC0,     /* VID=0x1209, PID=0xC009 */
    0x00, 0x02, 1, 2, 0, 1      /* bcdDevice=2.00, iMfr=1, iProd=2, 1 config */
};

static const uint8_t cfg_desc[32] = {
    9, 0x02, 32, 0, 1, 1, 0, 0x80, 50,
    9, 0x04, 0, 0, 2, 0xFF, 0x00, 0x00, 0,
    7, 0x05, 0x01, 0x02, 64, 0, 0,  /* EP1 Bulk OUT (64 B) */
    7, 0x05, 0x81, 0x02, 64, 0, 0   /* EP1 Bulk IN  (64 B) */
};

static const uint8_t str_lang[4] = { 4, 0x03, 0x09, 0x04 };

static const uint8_t str_mfr[22] = {
    22, 0x03,
    'C',0, 'h',0, 'a',0, 'n',0, 'g',0, 'e',0, 'l',0, 'i',0, 'n',0, 'g',0
};

static const uint8_t str_prod[42] = {
    42, 0x03,
    'C',0, 'h',0, 'a',0, 'n',0, 'g',0, 'e',0, 'l',0, 'i',0, 'n',0, 'g',0, ' ',0,
    'D',0, 'i',0, 'r',0, 't',0, 'y',0, 'J',0, 'T',0, 'A',0, 'G',0
};

static const uint8_t zero2[2] = { 0u, 0u };

static uint8_t ep0_tx_buf[67];
static uint8_t ep1_tx_buf[67];
static uint8_t pending_addr;
static uint8_t cur_cfg;
static uint8_t rx_pkts;
static uint8_t ep1_in_toggle;

static void handle_setup(void) {
    uint8_t bmReqType = usb_data[1];
    uint8_t bRequest  = usb_data[2];
    uint8_t wValLo    = usb_data[3];
    uint8_t wValHi    = usb_data[4];
    uint8_t wLen      = (usb_data[8] || usb_data[7] > 64u) ? 64u : usb_data[7];
    const uint8_t *src = zero2;
    uint8_t total = 0u;

    ep0_in_ptr = ep0_tx_buf;

    if (bmReqType == 0x80u && bRequest == 0x06u) {
        if (wValHi == 0x01u) {
            src = dev_desc;
            total = sizeof(dev_desc);
        } else if (wValHi == 0x02u) {
            src = cfg_desc;
            total = sizeof(cfg_desc);
        } else if (wValHi == 0x03u) {
            if (wValLo == 0u) {
                src = str_lang;
                total = sizeof(str_lang);
            } else if (wValLo == 1u) {
                src = str_mfr;
                total = sizeof(str_mfr);
            } else if (wValLo == 2u) {
                src = str_prod;
                total = sizeof(str_prod);
            } else {
                ep0_in_len = USB_EP0_STALL;
                return;
            }
        } else {
            ep0_in_len = USB_EP0_STALL;
            return;
        }
    } else if ((bmReqType & 0xFCu) == 0x80u && bRequest == 0x00u) {
        total = 2u;
    } else if (bmReqType == 0x80u && bRequest == 0x08u) {
        src = &cur_cfg;
        total = 1u;
    } else if (bmReqType == 0xC0u && bRequest == 0x01u) {
        uint8_t info[4];
        info[0] = 'J';
        info[1] = 'T';
        info[2] = cur_cfg;
        info[3] = rx_pkts;
        uint8_t n = (wLen < sizeof(info)) ? wLen : (uint8_t)sizeof(info);
        ep0_in_len = usb_fs_frame_pkt(ep0_tx_buf, USB_PID_DATA1, info, n);
        return;
    } else if (bmReqType == 0x00u && bRequest == 0x05u) {
        pending_addr = wValLo;
    } else if (bmReqType == 0x00u && bRequest == 0x09u) {
        cur_cfg       = wValLo;
        ep1_out_pid   = USB_PID_DATA0;
        ep1_in_toggle = USB_PID_DATA0;
        ep1_in_len    = 0u;
        ep1_out_ok    = (cur_cfg != 0u) ? 1u : 0u;
    } else {
        ep0_in_len = USB_EP0_STALL;
        return;
    }

    if (wLen < total)
        total = wLen;
    ep0_in_len = usb_fs_frame_pkt(ep0_tx_buf, USB_PID_DATA1, src, total);
}

int main(void) {
#if defined(CLK_INT60)
    clk_use_int_ring(180u, CORE_CDIV, 0u);
#else
    clk_use_ext(CORE_CDIV, 0u);
#endif

#ifndef CHANGELING_ALPHA_LITE
    prot_write(REG_ARB, ARB_CORE0);
    IPC_C0_READY = 0u;
    IPC_C1_READY = 0u;
    IPC_STATE = IPC_IDLE;
    core_start_all();
#endif

    pending_addr  = 0xFFu;
    cur_cfg       = 0u;
    rx_pkts       = 0u;
    ep1_in_toggle = USB_PID_DATA0;
    usb_fs_hw_init();

#if defined(CLK_INT60)
    clk_trim_usb_fs_sof(60000u, 150u, 3u);
#endif

#ifdef CHANGELING_ALPHA_LITE
    jtag_init();
#else
    IPC_C0_READY = 0xA5u;
    while (IPC_C1_READY != 0xA5u) {}
#endif

    for (;;) {
        uint8_t evt = usb_fs_poll();
        if (evt == USB_EVT_EP0_SETUP) {
            handle_setup();
        } else if (evt == USB_EVT_EP0_IN_DONE) {
            if (pending_addr != 0xFFu) {
                usb_addr = pending_addr;
                pending_addr = 0xFFu;
            }
        } else if (evt == USB_EVT_EP1_OUT) {
            uint8_t plen = (usb_dlen >= 3u) ? (uint8_t)(usb_dlen - 3u) : 0u;
            rx_pkts++;
            ep1_out_pid ^= 0x88u;
            ep1_out_ok = 0u;
#ifdef CHANGELING_ALPHA_LITE
            {
                uint8_t rlen = jtag_process_cmd(usb_data + 1, plen, ep1_tx_buf + 1);
                if (rlen > 0u) {
                    ep1_in_ptr = ep1_tx_buf;
                    ep1_in_len = usb_fs_frame_pkt(ep1_tx_buf, ep1_in_toggle, ep1_tx_buf + 1, rlen);
                } else {
                    ep1_out_ok = 1u;
                }
            }
#else
            if (plen > 64u)
                plen = 64u;
            for (uint8_t i = 0u; i < plen; i++)
                IPC_REQ_BUF[i] = usb_data[1u + i];
            IPC_REQ_LEN = plen;
            IPC_STATE = IPC_REQ_READY;
#endif
        } else if (evt == USB_EVT_EP1_IN_DONE) {
            ep1_in_toggle ^= 0x88u;
            ep1_out_ok = 1u;
        }
#ifndef CHANGELING_ALPHA_LITE
        else if (evt == USB_EVT_NAK) {
            if (IPC_STATE == IPC_RESP_READY) {
                uint8_t rlen = IPC_RESP_LEN;
                IPC_STATE = IPC_IDLE;
                if (rlen > 0u) {
                    ep1_in_ptr = ep1_tx_buf;
                    ep1_in_len = usb_fs_frame_pkt(ep1_tx_buf, ep1_in_toggle,
                                                  (const uint8_t *)IPC_RESP_BUF, rlen);
                } else {
                    ep1_out_ok = 1u;
                }
            }
        }
#endif
    }
}
