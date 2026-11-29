#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Unit tests for sdk/tools/chload.py."""

import io
import os
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "sdk", "tools"))
import chload


class FakeSerial:
    """In-memory serial endpoint simulating wire-level 1-wire transactions."""

    def __init__(self, echo=True):
        self.echo = echo
        self.rx_buf = bytearray()
        self.tx_log = []
        self.events = []
        self._brk = False
        self.script = bytearray()

    @property
    def break_condition(self):
        return self._brk

    @break_condition.setter
    def break_condition(self, val):
        self._brk = bool(val)
        self.events.append(("break", self._brk))

    def reset_input_buffer(self):
        self.rx_buf.clear()

    def write(self, data):
        self.tx_log.append(bytes(data))
        if self.echo:
            self.rx_buf.extend(data)
        if data == b"\x55":
            return
        cmd = data[0]
        if cmd == 0x9F:
            self.rx_buf.extend(b"\xCA\x01")
        elif cmd == 0x05:
            self.rx_buf.extend(b"\x80\x41\x01\x23")
        elif cmd == 0x03:
            cnt = data[3] + 1
            self.rx_buf.extend(self.script[:cnt])
            del self.script[:cnt]
        elif cmd in (0x08, 0x0C):
            self.rx_buf.extend(b"\x00\x5A")

    def read(self, n):
        out = bytes(self.rx_buf[:n])
        del self.rx_buf[:n]
        return out

    def close(self):
        pass


def test_image_loaders():
    with tempfile.TemporaryDirectory() as td:
        # 16-bit $readmemh hex (little-endian word expansion)
        hx = os.path.join(td, "fw.hex")
        with open(hx, "w") as f:
            f.write("// comment\nE001\nB904\n")
        assert chload.load_image(hx) == bytes([0x01, 0xE0, 0x04, 0xB9])

        # Raw binary (odd length zero-padded)
        bn = os.path.join(td, "fw.bin")
        with open(bn, "wb") as f:
            f.write(b"\x12\x34\x56")
        assert chload.load_image(bn) == b"\x12\x34\x56\x00"

        # Intel HEX
        ih = os.path.join(td, "fw_ihex.hex")
        rec = bytes([4, 0, 0, 0, 0x01, 0xE0, 0x04, 0xB9])
        csum = (-sum(rec)) & 0xFF
        with open(ih, "w") as f:
            f.write(":" + (rec + bytes([csum])).hex().upper() + "\n")
            f.write(":00000001FF\n")
        assert chload.load_image(ih) == bytes([0x01, 0xE0, 0x04, 0xB9])


def test_spi_wire_frames():
    frames = []
    mem = {}

    def xfer(buf):
        frames.append(list(buf))
        op = buf[0]
        if op == 0x9F:
            return [0, 0, 0xCA, 0x01]
        if op == 0x05:
            return [0, 0, 0x80, 0x41, 0x00, 0x10]
        if op == 0x02:
            a = (buf[1] << 8) | buf[2]
            for i, b in enumerate(buf[3:]):
                mem[a + i] = b
            return [0] * len(buf)
        if op == 0x03:
            a = (buf[1] << 8) | buf[2]
            return [0, 0, 0, 0] + [mem.get(a + i, 0) for i in range(len(buf) - 4)]
        if op in (0x08, 0x0C):
            return [0, 0, 0x80, 0x77]
        return [0] * len(buf)

    spi = chload.SpiTransport(xfer_fn=xfer)
    host = chload.ChangelingHost(spi)

    assert spi.cmd_id() == (0xCA, 0x01)
    assert spi.cmd_mbx_xchg(0x41) == (0x80, 0x77)
    assert frames[-1] == [0x0C, 0x41, 0x00, 0x00]

    with tempfile.TemporaryDirectory() as td:
        hx = os.path.join(td, "big.hex")
        # 300 bytes -> exercises >256 byte chunking in both write & readback
        with open(hx, "w") as f:
            for i in range(150):
                f.write(f"{((i * 2 + 1) << 8) | ((i * 2) & 0xFF):04X}\n")
        loaded = host.load(hx, verify=True, run=True, lock_1w=True)
        assert loaded == {"core0": 300}

    assert mem[chload.REG_HOSTCTL] == chload.HOSTCTL_OWDIS
    assert frames[-1] == [0x04, 0x00]


def test_onewire_wire_frames():
    for echo in (True, False):
        ser = FakeSerial(echo=echo)
        t = chload.OneWireTransport(baud=115200, echo=echo, break_ms=0.2, ser_obj=ser)
        assert t.cmd_id() == (0xCA, 0x01)
        assert ("break", True) in ser.events and ("break", False) in ser.events
        assert ser.tx_log[0] == b"\x55"
        assert ser.tx_log[1] == b"\x9F"
        payload = bytes(range(260)) & 0xFF if False else bytes(i & 0xFF for i in range(260))
        ser.script.extend(payload)
        t.cmd_write(0x4000, payload)
        # First chunk: 256 bytes (LEN = 255), second chunk: 4 bytes (LEN = 3)
        assert ser.tx_log[-2][:4] == bytes([0x02, 0x40, 0x00, 255])
        assert ser.tx_log[-1][:4] == bytes([0x02, 0x41, 0x00, 3])
        assert t.cmd_read(0x4000, 260) == payload
        assert t.cmd_mbx_xchg(0x41) == (0x00, 0x5A)


def test_cli_mock():
    chload_py = os.path.join(ROOT, "sdk", "tools", "chload.py")
    with tempfile.TemporaryDirectory() as td:
        hx = os.path.join(td, "app.hex")
        with open(hx, "w") as f:
            f.write("E001\nB904\nCFFF\n")
        for args in (
            ["--mode", "mock", "id"],
            ["--mode", "mock", "load", hx, "--lock-1w"],
            ["--mode", "mock", "hostctl"],
            ["--mode", "mock", "mbx", "0x41"],
        ):
            r = subprocess.run([sys.executable, chload_py, *args], capture_output=True, text=True, check=True)
            assert r.returncode == 0
        # Confirm hostctl printed OWDIS=1
        assert "HOSTCTL=0x01" in subprocess.run(
            [sys.executable, chload_py, "--mode", "mock", "hostctl", "1"],
            capture_output=True, text=True, check=True,
        ).stdout


def test_console_streaming():
    # Verify ChangelingHost.console() handles RXF back-pressure, 0x0C sends, and --until.
    class ConsoleMock(chload.MockTransport):
        def __init__(self):
            super().__init__(tx_init=b"Boot ")
            self.xchg_calls = []

        def cmd_mbx_xchg(self, byte):
            self.xchg_calls.append(byte)
            if len(self.xchg_calls) == 1:
                # Simulate RXF=1 so host backs off via 0x08 without advancing TX index.
                st = 0x80 | (0x00 if self.mb_tx_queue else 0x40)
                val = self.mb_tx_queue.pop(0) if self.mb_tx_queue else 0
                return st, val
            self.mb_rxf = 0
            st, val = self.cmd_mbx_read()
            self.cmd_mbx_write(byte)
            return st, val

    cm = ConsoleMock()
    host = chload.ChangelingHost(cm)
    buf = io.BytesIO()
    got = host.console(send=b"AB", until=b"C", max_bytes=20, poll_delay=0.0, out_stream=buf)
    assert got == b"Boot BC"
    assert buf.getvalue() == b"Boot BC"
    assert cm.xchg_calls == [ord("A"), ord("A"), ord("B")]

    # CLI console invocation via --mode mock
    chload_py = os.path.join(ROOT, "sdk", "tools", "chload.py")
    r = subprocess.run(
        [sys.executable, chload_py, "--mode", "mock", "console", "--send", "A", "--count", "2"],
        capture_output=True, check=True,
    )
    assert r.stdout == b"\xA5B"


if __name__ == "__main__":
    test_image_loaders()
    test_spi_wire_frames()
    test_onewire_wire_frames()
    test_cli_mock()
    test_console_streaming()
    print("CHLOAD TESTS PASS")
