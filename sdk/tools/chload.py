#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host programmer and debug/mailbox CLI for Changeling-alpha.

Supports both hardware host transports built into rhost.v:
  - 1-wire auto-baud open-drain UART on uio[7] (--mode 1w, requires pyserial)
  - 4-pin SPI Mode 0 on ui_in[2:0] / uo_out[0] (--mode spi, spidev or pyftdi)
  - In-memory mock host for dry-runs and tests (--mode mock)
"""

import argparse
import os
import sys
import time
from typing import Callable, Dict, List, Optional, Sequence, Tuple


CHIP_ID = (0xCA, 0x01)
CHIP_IDS = {(0xCA, 0x01), (0xCA, 0x02)}
CODE0_BASE = 0x4000
CODE1_BASE = 0x4800
CODE_MEM_SIZE = 2048
REG_HOSTCTL = 0x3F5A
HOSTCTL_OWDIS = 0x01
HOSTCTL_SPIDIS = 0x02


def _chunked(data: Sequence[int], size: int = 256):
    for off in range(0, len(data), size):
        yield off, data[off:off + size]


def parse_int(s: str) -> int:
    return int(s, 0)


def load_image(path: str, max_bytes: int = 4096) -> bytes:
    """Load firmware from raw .bin, Intel HEX, or Changeling 16-bit $readmemh .hex."""
    with open(path, "rb") as f:
        raw = f.read()

    if path.lower().endswith(".bin"):
        data = raw
    else:
        text = raw.decode("ascii", errors="strict")
        lines = [ln.split("//", 1)[0].strip() for ln in text.splitlines()]
        lines = [ln for ln in lines if ln]
        if lines and lines[0].startswith(":"):
            data = _parse_intel_hex(lines)
        else:
            buf = bytearray()
            for ln in lines:
                for tok in ln.split():
                    if tok.startswith("@"):
                        continue
                    w = int(tok, 16)
                    buf.append(w & 0xFF)
                    buf.append((w >> 8) & 0xFF)
            data = bytes(buf)

    if len(data) % 2:
        data += b"\x00"
    if len(data) > max_bytes:
        raise ValueError(f"{path}: {len(data)} bytes exceeds {max_bytes} byte limit")
    return data


def _parse_intel_hex(lines: Sequence[str]) -> bytes:
    mem: Dict[int, int] = {}
    upper = 0
    for ln in lines:
        if not ln.startswith(":"):
            continue
        rec = bytes.fromhex(ln[1:])
        if len(rec) < 5 or (sum(rec) & 0xFF) != 0:
            raise ValueError(f"Invalid Intel HEX record: {ln}")
        cnt, addr16, rtype = rec[0], (rec[1] << 8) | rec[2], rec[3]
        payload = rec[4:4 + cnt]
        if rtype == 0x00:
            base = upper + addr16
            for i, b in enumerate(payload):
                mem[base + i] = b
        elif rtype == 0x01:
            break
        elif rtype == 0x02:
            upper = ((payload[0] << 8) | payload[1]) << 4
        elif rtype == 0x04:
            upper = ((payload[0] << 8) | payload[1]) << 16
    if not mem:
        return b""
    lo, hi = min(mem), max(mem)
    return bytes(mem.get(a, 0xFF) for a in range(lo, hi + 1))


class HostTransport:
    """Common command interface over SPI, 1-wire UART, or mock."""

    def sync(self) -> None:
        pass

    def close(self) -> None:
        pass

    def cmd_id(self) -> Tuple[int, int]:
        raise NotImplementedError

    def cmd_status(self) -> Tuple[int, int, int, int]:
        raise NotImplementedError

    def cmd_control(self, val: int) -> None:
        raise NotImplementedError

    def cmd_step(self) -> None:
        raise NotImplementedError

    def cmd_inject(self, word: int) -> None:
        raise NotImplementedError

    def cmd_execute(self, word: int) -> None:
        raise NotImplementedError

    def cmd_write(self, addr: int, data: bytes) -> None:
        raise NotImplementedError

    def cmd_read(self, addr: int, length: int) -> bytes:
        raise NotImplementedError

    def cmd_mbx_write(self, byte: int) -> None:
        raise NotImplementedError

    def cmd_mbx_read(self) -> Tuple[int, int]:
        raise NotImplementedError

    def cmd_mbx_xchg(self, byte: int) -> Tuple[int, int]:
        raise NotImplementedError


class SpiTransport(HostTransport):
    """4-pin SPI Mode 0 transport via spidev, pyftdi, or injected xfer callback."""

    def __init__(
        self,
        backend: str = "spidev",
        spi_dev: Tuple[int, int] = (0, 0),
        spi_hz: int = 1_000_000,
        ftdi_url: Optional[str] = None,
        xfer_fn: Optional[Callable[[List[int]], List[int]]] = None,
    ):
        self._closer = None
        if xfer_fn is not None:
            self._xfer = xfer_fn
        elif backend == "spidev":
            try:
                import spidev  # type: ignore
            except ImportError as exc:
                raise RuntimeError("spidev package is required for --spi-backend spidev") from exc
            spi = spidev.SpiDev()
            spi.open(spi_dev[0], spi_dev[1])
            spi.mode = 0
            spi.max_speed_hz = spi_hz
            spi.bits_per_word = 8
            self._xfer = spi.xfer2
            self._closer = spi.close
        elif backend == "ftdi":
            try:
                from pyftdi.spi import SpiController  # type: ignore
            except ImportError as exc:
                raise RuntimeError("pyftdi package is required for --spi-backend ftdi") from exc
            ctrl = SpiController()
            ctrl.configure(ftdi_url or "ftdi://ftdi:232h/1")
            slave = ctrl.get_port(cs=0, freq=spi_hz, mode=0)
            self._xfer = lambda buf: list(slave.exchange(bytes(buf), duplex=True))
            self._closer = ctrl.terminate
        else:
            raise ValueError(f"Unsupported SPI backend: {backend}")

    def close(self) -> None:
        if self._closer is not None:
            self._closer()
            self._closer = None

    def _x(self, payload: Sequence[int]) -> List[int]:
        return list(self._xfer(list(payload)))

    def cmd_id(self) -> Tuple[int, int]:
        r = self._x([0x9F, 0x00, 0x00, 0x00])
        return r[2], r[3]

    def cmd_status(self) -> Tuple[int, int, int, int]:
        r = self._x([0x05, 0x00, 0x00, 0x00, 0x00, 0x00])
        return r[2], r[3], r[4], r[5]

    def cmd_control(self, val: int) -> None:
        self._x([0x04, val & 0xFF])

    def cmd_step(self) -> None:
        self._x([0x0A])

    def cmd_inject(self, word: int) -> None:
        self._x([0x06, (word >> 8) & 0xFF, word & 0xFF])

    def cmd_execute(self, word: int) -> None:
        self._x([0x09, (word >> 8) & 0xFF, word & 0xFF])

    def cmd_write(self, addr: int, data: bytes) -> None:
        for off, chunk in _chunked(data, 256):
            a = (addr + off) & 0xFFFF
            self._x([0x02, (a >> 8) & 0xFF, a & 0xFF, *chunk])

    def cmd_read(self, addr: int, length: int) -> bytes:
        out = bytearray()
        for off in range(0, length, 256):
            cnt = min(256, length - off)
            a = (addr + off) & 0xFFFF
            r = self._x([0x03, (a >> 8) & 0xFF, a & 0xFF, 0x00, *([0x00] * cnt)])
            out.extend(r[4:4 + cnt])
        return bytes(out)

    def cmd_mbx_write(self, byte: int) -> None:
        self._x([0x07, byte & 0xFF])

    def cmd_mbx_read(self) -> Tuple[int, int]:
        r = self._x([0x08, 0x00, 0x00, 0x00])
        return r[2], r[3]

    def cmd_mbx_xchg(self, byte: int) -> Tuple[int, int]:
        r = self._x([0x0C, byte & 0xFF, 0x00, 0x00])
        return r[2], r[3]


class OneWireTransport(HostTransport):
    """1-wire auto-baud open-drain UART transport on uio[7] via pyserial."""

    def __init__(
        self,
        port: Optional[str] = None,
        baud: int = 115200,
        echo: bool = True,
        break_ms: float = 10.0,
        timeout: float = 0.5,
        ser_obj=None,
        break_mode: str = "line",
    ):
        self.baud = baud
        self.echo = echo
        self.break_ms = break_ms
        self.break_mode = break_mode  # "line": UART break condition, "byte": a 0x00 byte (9 bit times low)
        self._owns_ser = ser_obj is None
        if ser_obj is not None:
            self._ser = ser_obj
        else:
            if not port:
                raise ValueError("--port is required for --mode 1w")
            try:
                import serial  # type: ignore
            except ImportError as exc:
                raise RuntimeError("pyserial package is required for --mode 1w (pip install pyserial)") from exc
            self._ser = serial.Serial(port, baudrate=baud, bytesize=8, parity="N", stopbits=1, timeout=timeout)
        self._synced = False

    def close(self) -> None:
        if self._owns_ser and self._ser is not None:
            self._ser.close()
            self._ser = None

    def _drain(self) -> None:
        reset = getattr(self._ser, "reset_input_buffer", None)
        if reset is not None:
            reset()

    def _tx(self, data: Sequence[int]) -> None:
        raw = bytes(b & 0xFF for b in data)
        self._ser.write(raw)
        if self.echo:
            echoed = self._ser.read(len(raw))
            if len(echoed) != len(raw):
                raise TimeoutError(
                    f"1-wire TX echo truncated ({len(echoed)}/{len(raw)} bytes). "
                    "Check TX-to-RX resistor/pull-up or pass --no-echo."
                )

    def _rx(self, count: int) -> bytes:
        got = self._ser.read(count)
        if len(got) != count:
            raise TimeoutError(f"1-wire RX timeout ({len(got)}/{count} bytes)")
        return bytes(got)

    def sync(self) -> None:
        self._drain()
        brk_s = max(self.break_ms / 1000.0, 15.0 / self.baud)
        bit_s = 1.0 / self.baud
        if self.break_mode == "byte":
            # Some USB-UART bridges (e.g. the BL702 of the Tang Nano 9K) do not drive the line for a break
            # condition. A 0x00 byte holds the line low for 9 bit times, which the chip also treats as a BREAK
            # (>= 256 system clocks low); only works when 9 bit times are long enough for the chip's current baud.
            self._ser.write(b"\x00")
            if self.echo:
                self._ser.read(1)  # wait for the echo: USB-UART latency can exceed 12 bit times at high baud rates
            else:
                time.sleep(max(12.0 * bit_s, 0.01))
        else:
            self._ser.break_condition = True
            time.sleep(brk_s)
            self._ser.break_condition = False
        time.sleep(2.5 * bit_s)
        self._drain()
        self._tx([0x55])
        time.sleep(2.5 * bit_s)
        self._synced = True

    def _ensure_sync(self) -> None:
        if not self._synced:
            self.sync()

    def cmd_id(self) -> Tuple[int, int]:
        self._ensure_sync()
        self._tx([0x9F])
        r = self._rx(2)
        return r[0], r[1]

    def cmd_status(self) -> Tuple[int, int, int, int]:
        self._ensure_sync()
        self._tx([0x05])
        r = self._rx(4)
        return r[0], r[1], r[2], r[3]

    def cmd_control(self, val: int) -> None:
        self._ensure_sync()
        self._tx([0x04, val & 0xFF])

    def cmd_step(self) -> None:
        self._ensure_sync()
        self._tx([0x0A])

    def cmd_inject(self, word: int) -> None:
        self._ensure_sync()
        self._tx([0x06, (word >> 8) & 0xFF, word & 0xFF])

    def cmd_execute(self, word: int) -> None:
        self._ensure_sync()
        self._tx([0x09, (word >> 8) & 0xFF, word & 0xFF])

    def cmd_write(self, addr: int, data: bytes) -> None:
        self._ensure_sync()
        for off, chunk in _chunked(data, 256):
            a = (addr + off) & 0xFFFF
            self._tx([0x02, (a >> 8) & 0xFF, a & 0xFF, len(chunk) - 1, *chunk])

    def cmd_read(self, addr: int, length: int) -> bytes:
        self._ensure_sync()
        out = bytearray()
        for off in range(0, length, 256):
            cnt = min(256, length - off)
            a = (addr + off) & 0xFFFF
            self._tx([0x03, (a >> 8) & 0xFF, a & 0xFF, cnt - 1])
            out.extend(self._rx(cnt))
        return bytes(out)

    def cmd_mbx_write(self, byte: int) -> None:
        self._ensure_sync()
        self._tx([0x07, byte & 0xFF])

    def cmd_mbx_read(self) -> Tuple[int, int]:
        self._ensure_sync()
        self._tx([0x08])
        r = self._rx(2)
        return r[0], r[1]

    def cmd_mbx_xchg(self, byte: int) -> Tuple[int, int]:
        self._ensure_sync()
        self._tx([0x0C, byte & 0xFF])
        r = self._rx(2)
        return r[0], r[1]


class MockTransport(HostTransport):
    """In-memory Changeling rhost model for offline validation and testing."""

    def __init__(self, tx_init: bytes = b"\xA5"):
        self.mem: Dict[int, int] = {REG_HOSTCTL: 0}
        self.c_rst = 1
        self.c_core = 0
        self.c_halt = 0
        self.err = 0
        self.mb_rxf = 0
        self.mb_tx_queue = bytearray(tx_init)
        self.mb_rx = 0
        self.synced = False

    def _acc_ok(self) -> bool:
        return bool(self.c_rst or (self.c_halt == 3))

    def sync(self) -> None:
        self.synced = True

    def cmd_id(self) -> Tuple[int, int]:
        return CHIP_ID

    def cmd_status(self) -> Tuple[int, int, int, int]:
        st0 = ((1 if self._acc_ok() else 0) << 7) | (self.c_halt & 3)
        st1 = ((self.err & 1) << 7) | ((self.c_rst & 1) << 6) | ((self.c_core & 1) << 2) | 1
        self.err = 0
        return st0, st1, 0, 0

    def cmd_control(self, val: int) -> None:
        self.c_rst = (val >> 7) & 1
        self.c_core = (val >> 4) & 1
        self.c_halt = val & 3

    def cmd_step(self) -> None:
        if not (not self.c_rst and ((self.c_halt >> self.c_core) & 1)):
            self.err = 1

    def cmd_inject(self, word: int) -> None:
        self.cmd_step()

    def cmd_execute(self, word: int) -> None:
        self.cmd_step()

    def cmd_write(self, addr: int, data: bytes) -> None:
        if not self._acc_ok():
            self.err = 1
            return
        for off, b in enumerate(data):
            self.mem[(addr + off) & 0xFFFF] = b

    def cmd_read(self, addr: int, length: int) -> bytes:
        if not self._acc_ok():
            self.err = 1
            return bytes(length)
        return bytes(self.mem.get((addr + off) & 0xFFFF, 0) for off in range(length))

    def cmd_mbx_write(self, byte: int) -> None:
        if self.mb_rxf:
            self.err = 1
        else:
            self.mb_rx = byte & 0xFF
            self.mb_rxf = 1
            # Mock echoes byte + 1 back to TX queue for interactive dry runs.
            self.mb_tx_queue.append((self.mb_rx + 1) & 0xFF)
            self.mb_rxf = 0

    def cmd_mbx_read(self) -> Tuple[int, int]:
        txe = 0 if self.mb_tx_queue else 1
        st = ((self.mb_rxf & 1) << 7) | (txe << 6)
        val = self.mb_tx_queue.pop(0) if self.mb_tx_queue else 0
        return st, val

    def cmd_mbx_xchg(self, byte: int) -> Tuple[int, int]:
        st, val = self.cmd_mbx_read()
        self.cmd_mbx_write(byte)
        return st, val


def decode_status(raw: Tuple[int, int, int, int]) -> Dict[str, int]:
    st0, st1, pch, pcl = raw
    return {
        "st0": st0,
        "st1": st1,
        "acc_ok": (st0 >> 7) & 1,
        "inj_busy": (st0 >> 6) & 1,
        "brk": (st0 >> 4) & 3,
        "halted": st0 & 3,
        "err": (st1 >> 7) & 1,
        "rst": (st1 >> 6) & 1,
        "wait": (st1 >> 4) & 3,
        "core": (st1 >> 2) & 1,
        "en": st1 & 3,
        "pc": ((pch & 0x07) << 8) | pcl,
    }


class ChangelingHost:
    """High-level programming and debug operations."""

    def __init__(self, transport: HostTransport):
        self.t = transport

    def verify_id(self) -> Tuple[int, int]:
        cid = self.t.cmd_id()
        if cid not in CHIP_IDS:
            raise RuntimeError(f"Unexpected Chip ID {cid[0]:02X} {cid[1]:02X} (expected CA 01 or CA 02)")
        return cid

    def load(
        self,
        core0_path: str,
        core1_path: Optional[str] = None,
        verify: bool = True,
        run: bool = True,
        lock_1w: bool = False,
        lock_spi: bool = False,
    ) -> Dict[str, int]:
        self.t.sync()
        self.verify_id()
        self.t.cmd_control(0x80)  # hold cores in reset while loading memories

        img0 = load_image(core0_path, max_bytes=4096 if core1_path is None else CODE_MEM_SIZE)
        segments: List[Tuple[str, int, bytes]] = []
        if core1_path is None and len(img0) > CODE_MEM_SIZE:
            segments.append(("core0", CODE0_BASE, img0[:CODE_MEM_SIZE]))
            segments.append(("core1", CODE1_BASE, img0[CODE_MEM_SIZE:]))
        else:
            segments.append(("core0", CODE0_BASE, img0))
            if core1_path is not None:
                segments.append(("core1", CODE1_BASE, load_image(core1_path, max_bytes=CODE_MEM_SIZE)))

        loaded = {}
        for name, base, data in segments:
            if not data:
                continue
            self.t.cmd_write(base, data)
            if verify:
                got = self.t.cmd_read(base, len(data))
                if got != data:
                    for idx, (exp_b, got_b) in enumerate(zip(data, got)):
                        if exp_b != got_b:
                            raise RuntimeError(
                                f"{name} verify mismatch at 0x{base + idx:04X}: "
                                f"expected 0x{exp_b:02X}, got 0x{got_b:02X}"
                            )
            loaded[name] = len(data)

        if lock_1w or lock_spi:
            val = (HOSTCTL_OWDIS if lock_1w else 0) | (HOSTCTL_SPIDIS if lock_spi else 0)
            self.t.cmd_write(REG_HOSTCTL, bytes([val]))

        if run:
            self.t.cmd_control(0x00)
        return loaded

    def console(
        self,
        send: bytes = b"",
        until: Optional[bytes] = None,
        max_bytes: Optional[int] = None,
        duration: Optional[float] = None,
        poll_delay: float = 0.001,
        out_stream=None,
    ) -> bytes:
        """Stream outgoing mailbox bytes while optionally feeding send bytes."""
        self.t.sync()
        out = out_stream if out_stream is not None else sys.stdout.buffer
        collected = bytearray()
        tx_idx = 0
        last_rxf = 0
        deadline = (time.monotonic() + duration) if duration is not None else None

        try:
            while True:
                if deadline is not None and time.monotonic() >= deadline:
                    break
                if tx_idx < len(send) and last_rxf == 0:
                    st, val = self.t.cmd_mbx_xchg(send[tx_idx])
                    last_rxf = (st >> 7) & 1
                    if last_rxf == 0:
                        tx_idx += 1
                    sent_or_rx = True
                else:
                    st, val = self.t.cmd_mbx_read()
                    last_rxf = (st >> 7) & 1
                    sent_or_rx = False

                if (st & 0x40) == 0:
                    collected.append(val)
                    out.write(bytes([val]))
                    out.flush()
                    sent_or_rx = True
                    if until is not None and until in collected:
                        break
                    if max_bytes is not None and len(collected) >= max_bytes:
                        break
                elif until is None and max_bytes is None and deadline is None and not sent_or_rx:
                    time.sleep(poll_delay)
                elif not sent_or_rx:
                    time.sleep(poll_delay)
        except KeyboardInterrupt:
            pass
        return bytes(collected)


def _make_transport(args: argparse.Namespace) -> HostTransport:
    if args.mode == "1w":
        return OneWireTransport(
            port=args.port,
            baud=args.baud,
            echo=not args.no_echo,
            break_ms=args.break_ms,
            timeout=args.timeout,
            break_mode=args.break_mode,
        )
    if args.mode == "spi":
        parts = args.spi_dev.split(",")
        if len(parts) != 2:
            raise ValueError("--spi-dev must be bus,device (e.g. 0,0)")
        return SpiTransport(
            backend=args.spi_backend,
            spi_dev=(int(parts[0]), int(parts[1])),
            spi_hz=args.spi_hz,
            ftdi_url=args.ftdi,
        )
    return MockTransport()


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Changeling-alpha host link programmer (SPI + 1-wire UART)")
    p.add_argument("--mode", choices=("1w", "spi", "mock"), default="1w", help="Host link transport (default: 1w)")
    p.add_argument("--port", default=os.environ.get("CHLOAD_PORT", "/dev/ttyUSB0"), help="Serial port for 1w mode")
    p.add_argument("--baud", type=int, default=115200, help="Baud rate for 1w mode (default: 115200)")
    p.add_argument("--no-echo", action="store_true", help="Do not drain local TX echo in 1w mode")
    p.add_argument("--break-ms", type=float, default=10.0, help="BREAK duration in ms for 1w sync (default: 10)")
    p.add_argument("--break-mode", choices=("line", "byte"), default="line",
                   help="1w sync: UART break condition (default) or a 0x00 byte, for USB-UART bridges that do not send a break")
    p.add_argument("--timeout", type=float, default=0.5, help="Serial RX timeout in s (default: 0.5)")
    p.add_argument("--spi-backend", choices=("spidev", "ftdi"), default="spidev", help="SPI adapter backend")
    p.add_argument("--spi-dev", default="0,0", help="spidev bus,device (default: 0,0)")
    p.add_argument("--spi-hz", type=int, default=1_000_000, help="SPI clock frequency in Hz (default: 1000000)")
    p.add_argument("--ftdi", default=None, help="pyftdi URL (default: ftdi://ftdi:232h/1)")

    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("id", help="Read 0x9F Chip ID")
    sub.add_parser("status", help="Read 0x05 status and PC")

    ld = sub.add_parser("load", help="Program Core 0 (and optional Core 1) image")
    ld.add_argument("core0", help="Core 0 image (.hex or .bin)")
    ld.add_argument("--core1", help="Optional Core 1 image (.hex or .bin)")
    ld.add_argument("--no-verify", action="store_true", help="Skip readback verification")
    ld.add_argument("--no-run", action="store_true", help="Leave cores in reset after loading")
    ld.add_argument("--lock-1w", action="store_true", help="Set HOSTCTL.OWDIS before releasing reset")
    ld.add_argument("--lock-spi", action="store_true", help="Set HOSTCTL.SPIDIS before releasing reset")
    ld.add_argument("--console", action="store_true", help="Open live mailbox printf console after loading")

    rd = sub.add_parser("read", help="Read memory or register bytes")
    rd.add_argument("addr", type=parse_int)
    rd.add_argument("length", type=parse_int)
    rd.add_argument("--out", help="Write raw binary output to file")

    wr = sub.add_parser("write", help="Write memory or register bytes")
    wr.add_argument("addr", type=parse_int)
    wr.add_argument("data", nargs="+", type=parse_int)

    ct = sub.add_parser("ctrl", help="Send raw 0x04 control byte")
    ct.add_argument("val", type=parse_int)
    sub.add_parser("reset", help="Assert core reset (0x04 0x80)")
    sub.add_parser("halt", help="Halt both cores (0x04 0x03)")
    sub.add_parser("run", help="Release core reset and halt (0x04 0x00)")
    sub.add_parser("step", help="Single-step selected core (0x0A)")

    mb = sub.add_parser("mbx", help="Mailbox read (no arg) or 0x0C exchange (with byte)")
    mb.add_argument("byte", nargs="?", type=parse_int, default=None)

    con = sub.add_parser("console", help="Stream live mailbox output (mbx_printf) and optionally send bytes")
    con.add_argument("--send", default=None, help="ASCII string to send to firmware mailbox")
    con.add_argument("--send-hex", default=None, help="Hex bytes (e.g. '41 42') to send to firmware mailbox")
    con.add_argument("--until", default=None, help="Stop after receiving substring")
    con.add_argument("--count", type=int, default=None, help="Stop after receiving N bytes")
    con.add_argument("--duration", type=float, default=None, help="Stop after SEC seconds")

    hc = sub.add_parser("hostctl", help="Read or write HOSTCTL (0x3F5A)")
    hc.add_argument("val", nargs="?", type=parse_int, default=None)
    return p


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = build_parser().parse_args(argv)
    t = _make_transport(args)
    host = ChangelingHost(t)
    try:
        if args.cmd == "id":
            cid = host.verify_id()
            print(f"ID: {cid[0]:02X} {cid[1]:02X}")
        elif args.cmd == "status":
            t.sync()
            s = decode_status(t.cmd_status())
            print(
                f"st0=0x{s['st0']:02X} st1=0x{s['st1']:02X} pc=0x{s['pc']:03X} "
                f"rst={s['rst']} acc={s['acc_ok']} err={s['err']} "
                f"en={s['en']} halt={s['halted']} brk={s['brk']} wait={s['wait']} core={s['core']}"
            )
        elif args.cmd == "load":
            res = host.load(
                args.core0,
                core1_path=args.core1,
                verify=not args.no_verify,
                run=not args.no_run,
                lock_1w=args.lock_1w,
                lock_spi=args.lock_spi,
            )
            summary = ", ".join(f"{k}={v}B" for k, v in res.items())
            print(f"Loaded ({summary}), verified={not args.no_verify}, running={not args.no_run}")
            if args.console:
                host.console()
        elif args.cmd == "read":
            t.sync()
            data = t.cmd_read(args.addr, args.length)
            if args.out:
                with open(args.out, "wb") as f:
                    f.write(data)
                print(f"Wrote {len(data)} bytes to {args.out}")
            else:
                for off, chunk in _chunked(data, 16):
                    hexs = " ".join(f"{b:02X}" for b in chunk)
                    print(f"0x{args.addr + off:04X}: {hexs}")
        elif args.cmd == "write":
            t.sync()
            t.cmd_write(args.addr, bytes(b & 0xFF for b in args.data))
        elif args.cmd == "ctrl":
            t.sync()
            t.cmd_control(args.val)
        elif args.cmd == "reset":
            t.sync()
            t.cmd_control(0x80)
        elif args.cmd == "halt":
            t.sync()
            t.cmd_control(0x03)
        elif args.cmd == "run":
            t.sync()
            t.cmd_control(0x00)
        elif args.cmd == "step":
            t.sync()
            t.cmd_step()
        elif args.cmd == "mbx":
            t.sync()
            if args.byte is None:
                st, val = t.cmd_mbx_read()
                print(f"MBX read: status=0x{st:02X} (RXF={(st >> 7) & 1} TXE={(st >> 6) & 1}) data=0x{val:02X}")
            else:
                st, val = t.cmd_mbx_xchg(args.byte)
                print(f"MBX xchg(0x{args.byte:02X}): status=0x{st:02X} (RXF={(st >> 7) & 1} TXE={(st >> 6) & 1}) rx=0x{val:02X}")
        elif args.cmd == "console":
            tx_bytes = b""
            if args.send is not None:
                tx_bytes += args.send.encode("utf-8")
            if args.send_hex is not None:
                tx_bytes += bytes(int(tok, 16) for tok in args.send_hex.split())
            until = args.until.encode("utf-8") if args.until is not None else None
            host.console(send=tx_bytes, until=until, max_bytes=args.count, duration=args.duration, poll_delay=0.001)
        elif args.cmd == "hostctl":
            t.sync()
            if args.val is not None:
                t.cmd_write(REG_HOSTCTL, bytes([args.val & 0xFF]))
            got = t.cmd_read(REG_HOSTCTL, 1)[0]
            print(f"HOSTCTL=0x{got:02X} (SPIDIS={(got >> 1) & 1} OWDIS={got & 1})")
        return 0
    finally:
        t.close()


if __name__ == "__main__":
    sys.exit(main())
