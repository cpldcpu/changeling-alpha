#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Serial monitor & interactive trim CLI for Changeling-alpha example 06_osc_test."""

import argparse
import re
import sys

try:
    import serial
except ImportError:
    serial = None


def parse_and_print(line, ref_khz):
    line = line.strip()
    if not line:
        return
    m = re.match(r"^(?:(LOCK)\s+)?T=(\d+)\s+C=(\d+)$", line)
    if m:
        kind, trim, cnt = m.group(1) or "SWEEP", int(m.group(2)), int(m.group(3))
        n = 8 if kind == "LOCK" else 32
        mhz = (cnt * ref_khz) / (n * 1000.0)
        print(f"[{kind:5s}] trim={trim:3d}  cnt={cnt:5d}  ->  {mhz:6.3f} MHz")
        return
    m = re.match(r"^RELAX=(\d+)$", line)
    if m:
        cnt = int(m.group(1))
        khz = (32.0 * 60000.0) / cnt if cnt else 0.0
        print(f"[RELAX] cnt={cnt:5d}  ->  {khz:6.3f} kHz (@ 60 MHz ext)")
        return
    print(f"[DEV  ] {line}")


def main():
    p = argparse.ArgumentParser(description="Changeling 06_osc_test serial utility")
    p.add_argument("port", help="Serial port (e.g. /dev/ttyUSB0)")
    p.add_argument("--baud", type=int, default=115200, help="Baud rate (default 115200)")
    p.add_argument("--ref-khz", type=float, default=100.0, help="Reference frequency in kHz (default 100.0)")
    p.add_argument("--cmd", type=str, help="Send command characters (+, -, r, l, 0..7) and exit")
    args = p.parse_args()

    if serial is None:
        sys.exit("pyserial is required for live serial port I/O (pip install pyserial)")

    with serial.Serial(args.port, args.baud, timeout=0.5) as ser:
        if args.cmd:
            ser.write(args.cmd.encode("ascii"))
            for _ in range(len(args.cmd) + 2):
                raw = ser.readline()
                if raw:
                    parse_and_print(raw.decode("ascii", errors="replace"), args.ref_khz)
            return
        print(f"Listening on {args.port} at {args.baud} bps (Ctrl-C to quit)...")
        while True:
            raw = ser.readline()
            if raw:
                parse_and_print(raw.decode("ascii", errors="replace"), args.ref_khz)


if __name__ == "__main__":
    main()
