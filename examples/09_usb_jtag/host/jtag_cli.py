#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host CLI for Changeling-alpha 09_usb_jtag DirtyJTAG v2 Probe (VID 1209:C009)."""

import argparse
import struct
import sys

try:
    import usb.core
except ImportError:
    usb = None

VID = 0x1209
PID = 0xC009

SIG_TCK  = 1 << 1
SIG_TDI  = 1 << 2
SIG_TMS  = 1 << 4
SIG_TRST = 1 << 5


def rev8(b: int) -> int:
    return int(f"{b:08b}"[::-1], 2)


class DirtyJtagProbe:
    def __init__(self, vid=VID, pid=PID):
        if usb is None:
            raise RuntimeError("pyusb is required (pip install pyusb)")
        self.dev = usb.core.find(idVendor=vid, idProduct=pid)
        if self.dev is None:
            raise RuntimeError(f"DirtyJTAG probe {vid:04X}:{pid:04X} not found")
        if self.dev.is_kernel_driver_active(0):
            self.dev.detach_kernel_driver(0)
        self.dev.set_configuration()

    def write_cmd(self, payload: bytes):
        self.dev.write(0x01, payload, timeout=1000)

    def read_resp(self, n: int = 64) -> bytes:
        return bytes(self.dev.read(0x81, n, timeout=1000))

    def info(self) -> str:
        self.write_cmd(b"\x00")
        return self.read_resp(16).rstrip(b"\x00\n").decode("ascii", errors="replace")

    def set_freq(self, khz: int):
        self.write_cmd(struct.pack(">BH", 0x01, khz))

    def set_sig(self, mask: int, val: int):
        self.write_cmd(bytes([0x02, mask, val]))

    def clk(self, tms: int, tdi: int, count: int, readout: bool = False) -> int:
        sigs = (SIG_TMS if tms else 0) | (SIG_TDI if tdi else 0)
        cmd = 0x04 | (0x80 if readout else 0x00)
        self.write_cmd(bytes([cmd, sigs, count]))
        if readout:
            return self.read_resp(8)[0]
        return 0

    def tap_reset(self):
        self.clk(tms=1, tdi=0, count=6)
        self.clk(tms=0, tdi=0, count=1)

    def xfer_lsb(self, lsb_bytes: bytes, nbits: int, read: bool = True) -> bytes:
        """DirtyJTAG CMD_XFER uses MSB-first per byte; convert to/from JTAG LSB-first."""
        msb = bytes(rev8(b) for b in lsb_bytes)
        cmd = 0x03 | (0x00 if read else 0x80)
        self.write_cmd(bytes([cmd, nbits]) + msb)
        if not read:
            return b""
        nbytes = (nbits + 7) // 8
        rx = self.read_resp(64)[:nbytes]
        return bytes(rev8(b) for b in rx)

    def read_idcode(self) -> int:
        self.tap_reset()
        # Move RTI -> Shift-DR: TMS = 1, 0, 0
        self.clk(tms=1, tdi=0, count=1)
        self.clk(tms=0, tdi=0, count=2)
        raw = self.xfer_lsb(b"\x00\x00\x00\x00", 32, read=True)
        # Return to Run-Test/Idle: Exit1-DR -> Update-DR -> RTI (1,1,0)
        self.clk(tms=1, tdi=0, count=2)
        self.clk(tms=0, tdi=0, count=1)
        return struct.unpack("<I", raw)[0]


def main():
    p = argparse.ArgumentParser(description="Changeling-alpha DirtyJTAG v2 CLI")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info", help="Query DirtyJTAG version string")
    sub.add_parser("idcode", help="TAP reset + shift out 32-bit IDCODE")
    s_p = sub.add_parser("shift-ir", help="Shift 8-bit IR and return captured TDO")
    s_p.add_argument("val", type=lambda s: int(s, 0))
    args = p.parse_args()

    probe = DirtyJtagProbe()
    if args.cmd == "info":
        print("Info  :", probe.info())
    elif args.cmd == "idcode":
        probe.set_freq(4000)
        print(f"IDCODE = 0x{probe.read_idcode():08X}")
    elif args.cmd == "shift-ir":
        probe.tap_reset()
        probe.clk(tms=1, tdi=0, count=2)
        probe.clk(tms=0, tdi=0, count=2)
        cap = probe.xfer_lsb(bytes([args.val & 0xFF]), 8, read=True)[0]
        probe.clk(tms=1, tdi=0, count=2)
        probe.clk(tms=0, tdi=0, count=1)
        print(f"Captured IR = 0x{cap:02X}")


if __name__ == "__main__":
    main()
