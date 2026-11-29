#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host CLI for Changeling-alpha 05_usb_fs_bulk (VID 1209:C005)."""

import argparse
import os
import sys
import time
import usb.core
import usb.util

VID = 0x1209
PID = 0xC005
EP_OUT = 0x01
EP_IN = 0x81


def open_dev():
    dev = usb.core.find(idVendor=VID, idProduct=PID)
    if dev is None:
        sys.exit("Changeling FS Bulk device (1209:c005) not found")
    dev.set_configuration()
    return dev


def cmd_info(dev):
    raw = bytes(dev.ctrl_transfer(0xC0, 0x01, 0, 0, 4))
    mfr = usb.util.get_string(dev, dev.iManufacturer) if dev.iManufacturer else ""
    prod = usb.util.get_string(dev, dev.iProduct) if dev.iProduct else ""
    print(f"Manufacturer : {mfr}")
    print(f"Product      : {prod}")
    print(f"Status       : sig={raw[:2]!r}, cfg={raw[2]}, rx_pkts={raw[3]}")


def cmd_echo(dev, text):
    payload = text.encode("utf-8")[:64]
    dev.write(EP_OUT, payload)
    rx = bytes(dev.read(EP_IN, 64, timeout=1000))
    if rx != payload:
        sys.exit(f"Echo mismatch: sent {payload!r}, got {rx!r}")
    print(f"OK ({len(rx)} B): {rx!r}")


def cmd_bench(dev, count):
    t0 = time.monotonic()
    for i in range(count):
        pkt = os.urandom(64)
        dev.write(EP_OUT, pkt)
        rx = bytes(dev.read(EP_IN, 64, timeout=1000))
        if rx != pkt:
            sys.exit(f"Packet {i} mismatch")
    dt = max(time.monotonic() - t0, 1e-6)
    kbps = (count * 64.0 * 2.0) / 1024.0 / dt
    print(f"Verified {count} x 64B loopbacks in {dt:.3f} s ({kbps:.1f} KB/s bidir)")


def main():
    p = argparse.ArgumentParser(description="Changeling USB Full-Speed Bulk CLI")
    p.add_argument("--info", action="store_true", help="Print descriptors and device status")
    p.add_argument("--echo", type=str, help="Send up to 64 bytes and verify Bulk loopback")
    p.add_argument("--bench", type=int, metavar="N", help="Benchmark N x 64B Bulk loopbacks")
    args = p.parse_args()

    dev = open_dev()
    if args.echo is not None:
        cmd_echo(dev, args.echo)
    elif args.bench is not None:
        cmd_bench(dev, args.bench)
    else:
        cmd_info(dev)


if __name__ == "__main__":
    main()
