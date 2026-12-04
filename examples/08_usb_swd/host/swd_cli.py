#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host CLI for Changeling-alpha 08_usb_swd CMSIS-DAP v2 Probe (VID 1209:C008)."""

import argparse
import struct
import sys

try:
    import usb.core
    import usb.util
except ImportError:
    usb = None

VID = 0x1209
PID = 0xC008


class DapProbe:
    def __init__(self, vid=VID, pid=PID):
        if usb is None:
            raise RuntimeError("pyusb is required (pip install pyusb)")
        self.dev = usb.core.find(idVendor=vid, idProduct=pid)
        if self.dev is None:
            raise RuntimeError(f"Probe {vid:04X}:{pid:04X} not found")
        if self.dev.is_kernel_driver_active(0):
            self.dev.detach_kernel_driver(0)
        self.dev.set_configuration()

    def xfer(self, payload: bytes) -> bytes:
        self.dev.write(0x01, payload, timeout=1000)
        return bytes(self.dev.read(0x81, 64, timeout=1000))

    def info(self, info_id: int) -> bytes:
        r = self.xfer(bytes([0x00, info_id]))
        if r[0] != 0x00:
            raise RuntimeError(f"DAP_Info error: {r.hex()}")
        return r[2 : 2 + r[1]]

    def connect_swd(self, freq_hz: int = 1000000):
        r = self.xfer(b"\x02\x01")
        if r[1] != 0x01:
            raise RuntimeError("DAP_Connect(SWD) failed")
        self.xfer(struct.pack("<BI", 0x11, freq_hz))
        self.xfer(b"\x13\x00")
        self.xfer(b"\x04\x02\x08\x00\x00\x00")

    def swj_to_swd(self):
        # 56x1 line reset + 0xE79E + 56x1 line reset + 8x0 idle = 136 bits
        seq = b"\xff" * 7 + b"\x9e\xe7" + b"\xff" * 7 + b"\x00"
        self.xfer(bytes([0x12, 136]) + seq)

    def read_dp(self, reg: int) -> int:
        r = self.xfer(bytes([0x05, 0x00, 0x01, 0x02 | (reg & 0x0C)]))
        if r[1] != 1 or r[2] != 0x01:
            raise RuntimeError(f"SWD DP read failed: {r.hex()}")
        return struct.unpack("<I", r[3:7])[0]

    def write_dp(self, reg: int, val: int):
        r = self.xfer(bytes([0x05, 0x00, 0x01, reg & 0x0C]) + struct.pack("<I", val))
        if r[1] != 1 or r[2] != 0x01:
            raise RuntimeError(f"SWD DP write failed: {r.hex()}")

    def read_mem32(self, addr: int) -> int:
        self.write_dp(0x08, 0x00000000)
        pkt = bytes([0x05, 0x00, 0x04])
        pkt += bytes([0x01]) + struct.pack("<I", 0x23000052)  # AP CSW
        pkt += bytes([0x05]) + struct.pack("<I", addr)        # AP TAR
        pkt += bytes([0x0F, 0x0E])                            # AP DRW read + DP RDBUFF
        r = self.xfer(pkt)
        if r[1] != 4 or r[2] != 0x01:
            raise RuntimeError(f"SWD mem read failed: {r.hex()}")
        return struct.unpack("<I", r[7:11])[0]

    def write_mem32(self, addr: int, val: int):
        self.write_dp(0x08, 0x00000000)
        pkt = bytes([0x05, 0x00, 0x03])
        pkt += bytes([0x01]) + struct.pack("<I", 0x23000052)
        pkt += bytes([0x05]) + struct.pack("<I", addr)
        pkt += bytes([0x0D]) + struct.pack("<I", val)
        r = self.xfer(pkt)
        if r[1] != 3 or r[2] != 0x01:
            raise RuntimeError(f"SWD mem write failed: {r.hex()}")

    def reset_pulse(self):
        self.xfer(b"\x10\x00\x80\x00\x00")
        self.xfer(b"\x10\x80\x80\x00\x00")


def main():
    p = argparse.ArgumentParser(description="Changeling-alpha CMSIS-DAP v2 SWD CLI")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info", help="Query probe identification strings")
    sub.add_parser("idcode", help="Attach via SWD and read DP IDCODE")
    r_p = sub.add_parser("read", help="Read 32-bit target memory word")
    r_p.add_argument("addr", type=lambda s: int(s, 0))
    w_p = sub.add_parser("write", help="Write 32-bit target memory word")
    w_p.add_argument("addr", type=lambda s: int(s, 0))
    w_p.add_argument("val", type=lambda s: int(s, 0))
    sub.add_parser("reset", help="Pulse open-drain nRESET")

    args = p.parse_args()
    probe = DapProbe()
    if args.cmd == "info":
        print("Vendor :", probe.info(0x01).rstrip(b"\x00").decode())
        print("Product:", probe.info(0x02).rstrip(b"\x00").decode())
        print("FW Ver :", probe.info(0x04).rstrip(b"\x00").decode())
    elif args.cmd == "idcode":
        probe.connect_swd()
        probe.swj_to_swd()
        print(f"IDCODE = 0x{probe.read_dp(0x00):08X}")
    elif args.cmd == "read":
        probe.connect_swd()
        probe.swj_to_swd()
        probe.write_dp(0x04, 0x50000000)
        print(f"0x{args.addr:08X} = 0x{probe.read_mem32(args.addr):08X}")
    elif args.cmd == "write":
        probe.connect_swd()
        probe.swj_to_swd()
        probe.write_dp(0x04, 0x50000000)
        probe.write_mem32(args.addr, args.val)
        print(f"Wrote 0x{args.val:08X} to 0x{args.addr:08X}")
    elif args.cmd == "reset":
        probe.reset_pulse()
        print("nRESET pulsed")


if __name__ == "__main__":
    main()
