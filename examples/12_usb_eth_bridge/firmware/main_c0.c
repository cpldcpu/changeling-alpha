/* SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
 * SPDX-License-Identifier: Apache-2.0
 *
 * main_c0.c -- Core 0 firmware for 12_usb_eth_bridge: USB 2.0 Full-Speed CDC-ECM network adapter.
 * Owns Line Cell Pair 0 (USB D+/D- on uio[0]/uio[1]) and CRC unit 0. USB -> Ethernet frames are received
 * straight into TXB (USB_FS_EP1_OUT_PTR) and handed to Core 1; Ethernet -> USB frames are sent from RXB in
 * place and EP0 answers straight from the descriptors: the driver appends the CRC16 while it sends
 * (USB_FS_IN_CRC), so nothing is copied between a token and the answer.
 */

#include <changeling.h>
#include <usb_fs.h>
#include "ipc.h"

#define HX(n)   (((n) & 15u) < 10u ? '0' + ((n) & 15u) : 'A' - 10u + ((n) & 15u))
#define HX2(b)  HX((b) >> 4), 0, HX(b), 0

static const uint8_t dev_desc[18] = {
    18, 0x01, 0x00, 0x02,       /* bLength=18, DEVICE, bcdUSB=2.00 */
    0x02, 0x00, 0x00, 64,       /* Communications device class, bMaxPacketSize0=64 */
    0x09, 0x12, 0x12, 0xC0,     /* VID=0x1209, PID=0xC012 */
    0x00, 0x01, 1, 2, 0, 1      /* bcdDevice=1.00, iMfr=1, iProd=2, 1 config */
};

static const uint8_t cfg_desc[73] = {
    9, 0x02, 73, 0, 2, 1, 0, 0x80, 50,      /* Configuration: 2 interfaces, bus powered 100 mA */
    9, 0x04, 0, 0, 0, 0x02, 0x06, 0x00, 0,  /* Interface 0: CDC Ethernet Networking Control Model, no endpoints */
    5, 0x24, 0x00, 0x10, 0x01,              /* Header functional descriptor, CDC 1.10 */
    5, 0x24, 0x06, 0, 1,                    /* Union: control interface 0, data interface 1 */
    13, 0x24, 0x0F, 3,                      /* Ethernet networking: iMACAddress=3 */
    0, 0, 0, 0,                             /*   no statistics */
    (uint8_t)FRAME_MAX, (uint8_t)(FRAME_MAX >> 8), /* wMaxSegmentSize=1514 (MTU 1500) */
    0, 0, 0,                                /*   no multicast filters, no power filters */
    9, 0x04, 1, 0, 0, 0x0A, 0, 0, 0,        /* Interface 1 alt 0: CDC data, no endpoints (link off) */
    9, 0x04, 1, 1, 2, 0x0A, 0, 0, 0,        /* Interface 1 alt 1: CDC data, 2 endpoints */
    7, 0x05, 0x81, 0x02, 64, 0, 0,          /* EP1 Bulk IN */
    7, 0x05, 0x01, 0x02, 64, 0, 0           /* EP1 Bulk OUT */
};

static const uint8_t str_lang[4] = { 4, 0x03, 0x09, 0x04 };

static const uint8_t str_mfr[22] = {
    22, 0x03, 'C',0, 'h',0, 'a',0, 'n',0, 'g',0, 'e',0, 'l',0, 'i',0, 'n',0, 'g',0
};

static const uint8_t str_prod[26] = {
    26, 0x03, 'U',0, 'S',0, 'B',0, ' ',0, '1',0, '0',0, 'B',0, 'A',0, 'S',0, 'E',0, '-',0, 'T',0
};

static const uint8_t str_mac[26] = {
    26, 0x03, HX2(BRIDGE_MAC0), HX2(BRIDGE_MAC1), HX2(BRIDGE_MAC2),
    HX2(BRIDGE_MAC3), HX2(BRIDGE_MAC4), HX2(BRIDGE_MAC5)
};

static const uint8_t zero2[2] = { 0u, 0u };

static const uint8_t *ep0_src;
static uint8_t ep0_rem;                 /* bytes of the data stage still to send */
static uint8_t ep0_pid;
static uint8_t ep0_zlp;                 /* 1 = end the data stage with a ZLP after a full last packet */
static uint8_t ep0_more;                /* 1 = the IN packet in flight is not the last one */
static uint8_t pending_addr;
static uint8_t cur_cfg;
static uint8_t data_alt;                /* alternate setting of the data interface: 1 = frames flow */

static uint8_t out_saved;               /* byte under the PID of the next EP1 OUT packet */
static uint16_t tx_fill;                /* bytes of the frame being received from USB */
static uint8_t tx_drop;                 /* the frame is longer than FRAME_MAX: discard it */

static uint8_t in_active;
static uint8_t in_toggle;
static uint8_t in_n;                    /* data bytes of the EP1 IN packet in flight */
static uint16_t in_left;                /* data bytes from that packet on */
static uint8_t *in_ptr;

static void out_point(void) {
    ep1_out_ptr = TXB + 7u + tx_fill;   /* PID lands on the byte before the next data byte */
    out_saved = *ep1_out_ptr;
}

static void wake_c1(void) {
    __asm__ __volatile__("sbi %0, %1" :: "I"(REG_IFRH), "I"(IFRH_SW0 + SW_WAKE));
}

static void bridge_reset(void) {
    ep1_out_pid = USB_PID_DATA0;
    in_toggle   = USB_PID_DATA0;
    ep1_in_len  = 0u;
    tx_fill     = 0u;
    tx_drop     = 0u;
    out_point();
    ep1_out_ok  = (cur_cfg && data_alt && !IPC->tx_ready) ? 1u : 0u;
    if (in_active) {
        in_active = 0u;
        IPC->rx_ready = 0u;             /* drop the frame being sent */
        wake_c1();
    }
}

static void ep0_next(void) {
    uint8_t n = (ep0_rem > 64u) ? 64u : ep0_rem;
    ep0_in_ptr = ep0_src;
    ep0_in_pid = ep0_pid;
    ep0_in_len = (uint8_t)(n + 1u);
    ep0_src += n;
    ep0_rem -= n;
    ep0_pid ^= 0x88u;
    ep0_more = (ep0_rem || (n == 64u && ep0_zlp)) ? 1u : 0u;
}

static void handle_setup(void) {
    uint8_t bmReqType = usb_data[1];
    uint8_t bRequest  = usb_data[2];
    uint8_t wValLo    = usb_data[3];
    uint8_t wValHi    = usb_data[4];
    uint8_t wIdxLo    = usb_data[5];
    uint8_t wLen      = usb_data[8] ? 255u : usb_data[7];
    const uint8_t *src = zero2;
    uint8_t total = 0u;

    if (bmReqType == 0x80u && bRequest == 0x06u) {          /* GET_DESCRIPTOR */
        if (wValHi == 0x01u) {
            src = dev_desc;
            total = sizeof(dev_desc);
        } else if (wValHi == 0x02u) {
            src = cfg_desc;
            total = sizeof(cfg_desc);
        } else if (wValHi == 0x03u && wValLo <= 3u) {
            static const uint8_t *const strs[4] = { str_lang, str_mfr, str_prod, str_mac };
            src = strs[wValLo];
            total = src[0];
        } else {
            ep0_in_len = USB_EP0_STALL;
            return;
        }
    } else if ((bmReqType & 0xFCu) == 0x80u && bRequest == 0x00u) {    /* GET_STATUS */
        total = 2u;
    } else if (bmReqType == 0x80u && bRequest == 0x08u) {   /* GET_CONFIGURATION */
        src = &cur_cfg;
        total = 1u;
    } else if (bmReqType == 0x81u && bRequest == 0x0Au) {   /* GET_INTERFACE */
        if (wIdxLo == 1u)
            src = &data_alt;
        total = 1u;
    } else if (bmReqType == 0x00u && bRequest == 0x05u) {   /* SET_ADDRESS */
        pending_addr = wValLo;
    } else if (bmReqType == 0x00u && bRequest == 0x09u) {   /* SET_CONFIGURATION */
        cur_cfg  = wValLo;
        data_alt = 0u;
        bridge_reset();
    } else if (bmReqType == 0x01u && bRequest == 0x0Bu) {   /* SET_INTERFACE */
        if (wIdxLo == 1u)
            data_alt = wValLo & 1u;
        bridge_reset();
    } else if (bmReqType == 0x02u && bRequest == 0x01u) {   /* CLEAR_FEATURE(ENDPOINT_HALT) */
        if (wIdxLo == 0x81u)
            in_toggle = USB_PID_DATA0;
        else if (wIdxLo == 0x01u)
            ep1_out_pid = USB_PID_DATA0;
    } else if (bmReqType == 0x21u && bRequest == 0x43u) {   /* SET_ETHERNET_PACKET_FILTER */
        IPC->filter = wValLo;
    } else {
        ep0_in_len = USB_EP0_STALL;
        return;
    }

    ep0_zlp = (total < wLen) ? 1u : 0u;
    if (wLen < total)
        total = wLen;
    ep0_src = src;
    ep0_rem = total;
    ep0_pid = USB_PID_DATA1;
    ep0_next();
}

/* Next EP1 IN packet: up to 64 bytes from in_ptr; a frame of a multiple of 64 bytes ends with a ZLP. */
static void in_send(void) {
    in_n = (in_left > 64u) ? 64u : (uint8_t)in_left;
    ep1_in_ptr = in_ptr;
    ep1_in_pid = in_toggle;
    ep1_in_len = (uint8_t)(in_n + 1u);
}

int main(void) {
    clk_use_ext(0u, 0u);                /* 60.000 MHz core and peripheral clock for both cores */
    lc_set_owner(LCOWN_PAIR(1, 1));     /* Pair 0 -> Core 0 (USB), Pair 1 -> Core 1 (10BASE-T) */

    IPC->c1_ready = 0u;
    IPC->tx_ready = 0u;
    IPC->rx_ready = 0u;
    IPC->filter   = PF_DIRECTED | PF_BROADCAST | PF_ALL_MULTI;
    IPC->tx_frames = 0u;
    IPC->rx_frames = 0u;
    IPC->rx_lost   = 0u;

    core_start_all();
    while (IPC->c1_ready != 0xA5u) {}   /* Core 1 writes the preamble into TXB */

    pending_addr = 0xFFu;
    bridge_reset();
    usb_fs_hw_init();

    for (;;) {
        uint8_t evt = usb_fs_poll();
        *ep1_out_ptr = out_saved;       /* undo the PID store of an EP1 OUT packet */

        if (evt == USB_EVT_EP0_SETUP) {
            handle_setup();
        } else if (evt == USB_EVT_EP0_IN_DONE) {
            if (ep0_more) {
                ep0_next();
            } else if (pending_addr != 0xFFu) {
                usb_addr = pending_addr;
                pending_addr = 0xFFu;
            }
        } else if (evt == USB_EVT_EP1_OUT) {
            uint8_t plen = (uint8_t)(usb_dlen - 3u);
            ep1_out_pid ^= 0x88u;
            tx_fill += plen;
            if (tx_fill > FRAME_MAX + 1u)   /* + 1: Linux pads a multiple of 64 with one byte */
                tx_drop = 1u;
            if (plen < 64u) {               /* short packet or ZLP: end of the frame */
                if (!tx_drop && tx_fill) {
                    IPC->tx_len   = tx_fill;
                    IPC->tx_ready = 1u;
                    wake_c1();
                    ep1_out_ok = 0u;        /* NAK until Core 1 has sent it */
                }
                tx_drop = 0u;
                tx_fill = 0u;
            }
            if (tx_drop)
                tx_fill = 0u;
            out_point();
        } else if (evt == USB_EVT_EP1_IN_DONE) {
            in_toggle ^= 0x88u;
            if (in_n == 64u) {
                in_left -= 64u;
                in_ptr += 64u;
                in_send();
            } else {
                in_active = 0u;
                IPC->rx_ready = 0u;         /* RXB free for the next frame */
                wake_c1();
            }
        }

        if (cur_cfg && data_alt) {
            if (!ep1_out_ok && !IPC->tx_ready)
                ep1_out_ok = 1u;
            if (!in_active && IPC->rx_ready) {
                in_active = 1u;
                in_left = IPC->rx_len;
                in_ptr = RXB;
                in_send();
            }
        }
    }
}
