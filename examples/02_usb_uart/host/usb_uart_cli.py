#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host CLI and optional Linux PTY bridge for Changeling-alpha 02_usb_uart (VID 1209:C002).

Supports CDC line-coding queries/updates (`9600`..`1000000` bps), one-shot
send/receive, interactive terminal mode, or creating a pseudo-terminal (`--pty`)
for standard serial tools (`minicom`, `screen`, `pyserial`).
"""

import argparse
import os
import pty
import select
import struct
import sys
import termios
import time

try:
    import usb.core
    import usb.util
except ImportError:
    usb = None

VID = 0x1209
PID = 0xC002
EP_IN  = 0x81
EP_OUT = 0x01

SUPPORTED_BAUDS = (9600, 19200, 38400, 57600, 115200, 250000, 500000, 1000000)


def open_bridge():
    if usb is None:
        raise RuntimeError("PyUSB is not installed (pip install pyusb)")
    dev = usb.core.find(idVendor=VID, idProduct=PID)
    if dev is None:
        raise RuntimeError(f"Changeling USB-UART ({VID:04x}:{PID:04x}) not found")
    dev.set_configuration()
    return dev


def set_line_coding(dev, baud: int) -> None:
    if baud not in SUPPORTED_BAUDS:
        raise ValueError(f"Unsupported baud {baud}; choose from {SUPPORTED_BAUDS}")
    payload = struct.pack("<IBBB", baud, 0, 0, 8)
    dev.ctrl_transfer(0x21, 0x20, 0, 0, payload)


def get_line_coding(dev) -> tuple[int, int, int, int]:
    raw = bytes(dev.ctrl_transfer(0xA1, 0x21, 0, 0, 7))
    return struct.unpack("<IBBB", raw)


def poll_rx(dev, timeout_ms: int = 20) -> bytes:
    try:
        return bytes(dev.read(EP_IN, 8, timeout=timeout_ms))
    except usb.core.USBError as exc:
        if exc.errno in (110, 60) or "timed out" in str(exc).lower():
            return b""
        raise


def write_tx(dev, data: bytes) -> None:
    for off in range(0, len(data), 8):
        dev.write(EP_OUT, data[off : off + 8], timeout=500)


def run_pty(dev) -> None:
    master_fd, slave_fd = pty.openpty()
    tty_name = os.ttyname(slave_fd)
    attrs = termios.tcgetattr(slave_fd)
    attrs[3] &= ~(termios.ECHO | termios.ICANON)
    termios.tcsetattr(slave_fd, termios.TCSANOW, attrs)
    print(f"PTY bridge active at: {tty_name}  (Ctrl-C to exit)", flush=True)
    try:
        while True:
            r, _, _ = select.select([master_fd], [], [], 0.005)
            if master_fd in r:
                chunk = os.read(master_fd, 64)
                if chunk:
                    write_tx(dev, chunk)
            rx = poll_rx(dev, timeout_ms=5)
            if rx:
                os.write(master_fd, rx)
    except KeyboardInterrupt:
        pass
    finally:
        os.close(master_fd)
        os.close(slave_fd)


def main() -> int:
    p = argparse.ArgumentParser(description="Host utility for Changeling-alpha 02_usb_uart")
    p.add_argument("--baud", type=int, choices=SUPPORTED_BAUDS, help="Set UART baud rate (CDC SET_LINE_CODING)")
    p.add_argument("--get-baud", action="store_true", help="Read current CDC line coding")
    p.add_argument("--send", type=str, help="Send UTF-8 string (use '\\n' escapes) over UART TX")
    p.add_argument("--recv", type=float, default=0.0, metavar="SEC", help="Listen for SEC seconds and print RX")
    p.add_argument("--pty", action="store_true", help="Expose a Linux PTY device for serial terminals")
    args = p.parse_args()

    dev = open_bridge()
    if args.baud:
        set_line_coding(dev, args.baud)
    if args.get_baud:
        baud, stop, parity, bits = get_line_coding(dev)
        print(f"Line coding: {baud} {bits}N{stop + 1} (parity={parity})")
    if args.send:
        msg = args.send.encode("utf-8").decode("unicode_escape").encode("latin-1")
        write_tx(dev, msg)
    if args.recv > 0:
        deadline = time.monotonic() + args.recv
        while time.monotonic() < deadline:
            data = poll_rx(dev, timeout_ms=20)
            if data:
                sys.stdout.buffer.write(data)
                sys.stdout.buffer.flush()
    if args.pty:
        run_pty(dev)
    return 0


if __name__ == "__main__":
    sys.exit(main())
