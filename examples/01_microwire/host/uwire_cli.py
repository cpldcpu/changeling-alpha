#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host CLI utility for Changeling-alpha 01_microwire (Little-Wire v1.2 WS2812 protocol).

Requires PyUSB (`pip install pyusb`). Uses USB control transfers only:
  VID = 0x1781, PID = 0x0C9F
  bRequest = 34 : read firmware version byte (expected 0x12)
  bRequest = 54 : WS2812 preload (wValLo=0x20) / write+flush (wValLo=0x30|pin)
"""

import argparse
import sys

try:
    import usb.core
    import usb.util
except ImportError:
    usb = None

UWIRE_VID = 0x1781
UWIRE_PID = 0x0C9F

REQ_VERSION = 34
REQ_WS2812  = 54

FLAG_WRITE = 0x20
FLAG_FLUSH = 0x10


def open_device():
    if usb is None:
        raise RuntimeError("PyUSB is not installed (pip install pyusb)")
    dev = usb.core.find(idVendor=UWIRE_VID, idProduct=UWIRE_PID)
    if dev is None:
        raise RuntimeError(
            f"u-wire / 01_microwire device ({UWIRE_VID:04x}:{UWIRE_PID:04x}) not found"
        )
    return dev


def read_version(dev) -> int:
    data = dev.ctrl_transfer(0xC0, REQ_VERSION, 0, 0, 1)
    return int(data[0])


def ws2812_cmd(dev, r: int, g: int, b: int, pin: int, write: bool, flush: bool) -> None:
    flags = (FLAG_WRITE if write else 0) | (FLAG_FLUSH if flush else 0) | (pin & 0x07)
    w_val = ((g & 0xFF) << 8) | flags
    w_idx = ((b & 0xFF) << 8) | (r & 0xFF)
    dev.ctrl_transfer(0x40, REQ_WS2812, w_val, w_idx, None)


def parse_rgb(spec: str) -> tuple[int, int, int]:
    parts = spec.split(",")
    if len(parts) != 3:
        raise ValueError(f"Expected R,G,B triplet, got {spec!r}")
    r, g, b = (int(p, 0) & 0xFF for p in parts)
    return r, g, b


def main() -> int:
    parser = argparse.ArgumentParser(description="Control Changeling-alpha 01_microwire WS2812 output")
    parser.add_argument("--pin", type=int, default=0, help="Logical WS2812 pin (0 -> uio[2], default: 0)")
    parser.add_argument("--version", action="store_true", help="Query Little-Wire firmware version")
    parser.add_argument("--color", nargs=3, type=lambda s: int(s, 0) & 0xFF, metavar=("R", "G", "B"),
                        help="Set single WS2812 LED immediately")
    parser.add_argument("--strip", nargs="+", type=parse_rgb, metavar="R,G,B",
                        help="Preload and flush an array of WS2812 LEDs")
    args = parser.parse_args()

    if not (args.version or args.color or args.strip):
        parser.print_help()
        return 1

    dev = open_device()
    if args.version:
        ver = read_version(dev)
        print(f"u-wire firmware version: 0x{ver:02x} ({ver >> 4}.{ver & 0x0F})")

    if args.color:
        r, g, b = args.color
        ws2812_cmd(dev, r, g, b, args.pin, write=True, flush=True)

    if args.strip:
        for i, (r, g, b) in enumerate(args.strip):
            is_last = (i == len(args.strip) - 1)
            ws2812_cmd(dev, r, g, b, args.pin, write=True, flush=is_last)

    return 0


if __name__ == "__main__":
    sys.exit(main())
